// PocketSmith: the client, the mapping to txn.synced events, and the pull itself.
// Used by pull-pocketsmith. Everything that touches the network or the database
// comes in as a dependency, so the pull is tested with fakes and no key.
//
// Confirmed against https://developers.pocketsmith.com on 9 December 2026:
//   base URL        https://api.pocketsmith.com/v2
//   header          X-Developer-Key: <developer key>
//   GET /me                                        -> { id, ... }
//   GET /users/{id}/transaction_accounts           -> [{ id, name, type, currency_code, ... }]
//   GET /transaction_accounts/{id}/transactions    -> [Transaction]
//        query: start_date, end_date (YYYY-MM-DD; each required when the other is given),
//               updated_since (ISO 8601 timestamp), type (debit|credit), page
//   pagination      per_page 10..1000 (default 30), headers Per-Page, Total and
//                   Link with rel="first" | "last" | "next" | "prev" (pagination guide)
//   Transaction     id (integer), amount (number, negative for a debit), payee, original_payee,
//                   memo, date (YYYY-MM-DD), status ("pending" | "posted"), is_transfer (boolean),
//                   category ({ id, title, ... } or null), updated_at, transaction_account
//   errors          400, 403, 404 carry { error: string }
// VERIFY on the first real pull: that updated_since accepts a "+00:00" timestamp, and
// that per_page is honoured on the transaction-account endpoint (the guide documents
// it; the endpoint page does not list it).
//
// The developer key lives in a closure here and is never logged, returned or stored.

export const BASE = "https://api.pocketsmith.com/v2";
export const FIRST_LOAD_DAYS = 90;
export const MIN_GAP_MS = 10 * 60 * 1000;
export const BATCH = 200;
export const PER_PAGE = 500;
const MAX_PAGES_PER_ACCOUNT = 100; // 50 000 rows; a loop guard, never a limit in practice
const OVERLAP_MS = 10 * 60 * 1000; // updated_since is pushed back this far; idempotency absorbs the overlap

export type Account = { id: number; name: string };

export type Transaction = {
  id: number;
  amount: number;
  payee: string | null;
  original_payee?: string | null;
  memo?: string | null;
  date: string;
  status: "pending" | "posted" | string;
  is_transfer: boolean;
  category?: { title?: string | null } | null;
  updated_at: string;
};

export type Event = {
  kind: "txn.synced";
  occurred_at: string;
  payload: Record<string, unknown>;
  idem: string;
};

export type IngestResult = {
  error?: string;
  accepted?: number;
  duplicates?: number;
  rejected?: { index: number; kind: string | null; reason: string }[];
};

export type Summary = {
  accounts: number;
  fetched: number;
  accepted: number;
  duplicates: number;
  rejected: number;
  reasons: string[];
  mode: "first_load" | "since";
};

// A PocketSmith answer that was not 2xx. Only the status code travels.
export class PocketSmithError extends Error {
  status: number;
  constructor(status: number) {
    super(`pocketsmith ${status}`);
    this.status = status;
  }
}

export type Client = {
  me(): Promise<{ id: number }>;
  accounts(userId: number): Promise<Account[]>;
  transactions(accountId: number, query: Record<string, string>): Promise<Transaction[]>;
};

// The rel="next" target of an RFC 5988 Link header, or null on the last page.
export function nextLink(header: string | null): string | null {
  if (!header) return null;
  for (const part of header.split(",")) {
    const m = part.match(/<([^>]+)>\s*;(.*)$/);
    if (!m) continue;
    if (/rel\s*=\s*"?next"?/i.test(m[2])) return m[1].trim();
  }
  return null;
}

export function makeClient(key: string, fetchImpl: typeof fetch = fetch): Client {
  async function get(url: string): Promise<{ data: unknown; link: string | null }> {
    const res = await fetchImpl(url, {
      headers: { "X-Developer-Key": key, accept: "application/json" },
    });
    if (!res.ok) {
      await res.body?.cancel();
      throw new PocketSmithError(res.status);
    }
    return { data: await res.json(), link: res.headers.get("link") };
  }

  // Follows Link rel="next" until the last page.
  async function getAll(first: string): Promise<unknown[]> {
    const out: unknown[] = [];
    let url: string | null = first;
    for (let page = 0; url && page < MAX_PAGES_PER_ACCOUNT; page++) {
      const { data, link } = await get(url);
      if (!Array.isArray(data)) throw new PocketSmithError(502);
      out.push(...data);
      url = nextLink(link);
    }
    return out;
  }

  return {
    async me() {
      const { data } = await get(`${BASE}/me`);
      const id = (data as { id?: unknown } | null)?.id;
      if (typeof id !== "number") throw new PocketSmithError(502);
      return { id };
    },
    async accounts(userId: number) {
      const rows = await getAll(`${BASE}/users/${userId}/transaction_accounts?per_page=${PER_PAGE}`);
      return rows
        .filter((r): r is { id: number; name?: unknown } => typeof (r as { id?: unknown })?.id === "number")
        .map((r) => ({ id: r.id, name: typeof r.name === "string" ? r.name : `account ${r.id}` }));
    },
    async transactions(accountId: number, query: Record<string, string>) {
      const q = new URLSearchParams({ ...query, per_page: String(PER_PAGE) });
      const rows = await getAll(`${BASE}/transaction_accounts/${accountId}/transactions?${q}`);
      return rows as Transaction[];
    },
  };
}

// "YYYY-MM-DDTHH:MM:SS+00:00": ISO 8601 with an explicit offset, as the API's example shows.
export function isoUtc(d: Date): string {
  return d.toISOString().replace(/\.\d{3}Z$/, "+00:00");
}

// The calendar date in Brisbane, shifted by whole days.
export function brisbaneDate(now: Date, deltaDays = 0): string {
  const shifted = new Date(now.getTime() + (10 * 60 + deltaDays * 24 * 60) * 60 * 1000);
  return shifted.toISOString().slice(0, 10);
}

// A feed row carries a date, not a time. The event is stamped at 4am Brisbane on
// that date, the first moment of that ledger day, so day_key equals the bank's date.
// A bank may date a row today before 4am has come: then the stamp would be in the
// future and the ledger would flag it, so the stamp becomes now and the row falls
// into the ledger day still running. The payload keeps the bank's date either way.
export function occurredAt(date: string, now: Date): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return now.toISOString();
  const start = `${date}T04:00:00+10:00`;
  return new Date(start).getTime() > now.getTime() ? now.toISOString() : start;
}

export function toEvent(t: Transaction, account: string, now: Date): Event {
  const payload: Record<string, unknown> = {
    pocketsmith_id: t.id,
    account,
    amount: t.amount,
    payee: t.payee ?? t.original_payee ?? "",
    date: t.date,
    pending: t.status === "pending",
    transfer: t.is_transfer === true,
    updated_at: t.updated_at,
  };
  if (typeof t.memo === "string" && t.memo.length > 0) payload.memo = t.memo;
  const category = t.category?.title;
  if (typeof category === "string" && category.length > 0) payload.category = category;
  return {
    kind: "txn.synced",
    occurred_at: occurredAt(t.date, now),
    payload,
    idem: `pocketsmith:${t.id}:${t.updated_at}`.slice(0, 200),
  };
}

// ops.setting.value holds at most 500 characters. Names first; ids alone if they do not fit.
export function accountsSetting(accounts: Account[]): string {
  const full = JSON.stringify(accounts.map((a) => ({ id: a.id, name: a.name.slice(0, 40) })));
  if (full.length <= 500) return full;
  return JSON.stringify(accounts.map((a) => a.id)).slice(0, 500);
}

export type Deps = {
  client: Client;
  lastPull: Date | null; // ops.setting pocketsmith_last_pull
  now: Date;
  ingest(events: Event[]): Promise<IngestResult>;
  writeSetting(key: string, value: string): Promise<void>;
};

// The pull. Reads every account, turns every transaction into a txn.synced event,
// hands them to ledger.ingest in batches, then records the pull. Throws
// PocketSmithError on any API answer that is not 2xx; the caller maps it to 502.
export async function pull(deps: Deps): Promise<Summary> {
  const { client, lastPull, now } = deps;
  const startedAt = now; // recorded as the pull time, so updates during the pull are seen next time

  const query: Record<string, string> = lastPull
    ? { updated_since: isoUtc(new Date(lastPull.getTime() - OVERLAP_MS)) }
    : { start_date: brisbaneDate(now, -FIRST_LOAD_DAYS), end_date: brisbaneDate(now, 1) };

  const { id: userId } = await client.me();
  const accounts = await client.accounts(userId);

  const events: Event[] = [];
  for (const account of accounts) {
    const rows = await client.transactions(account.id, query);
    for (const t of rows) events.push(toEvent(t, account.name, now));
  }

  let accepted = 0, duplicates = 0, rejected = 0;
  const reasons = new Set<string>();
  for (let i = 0; i < events.length; i += BATCH) {
    const result = await deps.ingest(events.slice(i, i + BATCH));
    if (result.error) throw new Error(`ingest: ${result.error}`);
    accepted += result.accepted ?? 0;
    duplicates += result.duplicates ?? 0;
    rejected += result.rejected?.length ?? 0;
    for (const r of result.rejected ?? []) reasons.add(r.reason);
  }

  await deps.writeSetting("pocketsmith_accounts", accountsSetting(accounts));
  await deps.writeSetting("pocketsmith_last_pull", startedAt.toISOString());

  return {
    accounts: accounts.length,
    fetched: events.length,
    accepted,
    duplicates,
    rejected,
    reasons: [...reasons].sort(),
    mode: lastPull ? "since" : "first_load",
  };
}
