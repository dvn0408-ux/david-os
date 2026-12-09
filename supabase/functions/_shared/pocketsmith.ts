// PocketSmith: the client, the mapping to txn.synced events, and the pull itself.
// Used by pull-pocketsmith. Everything that touches the network or the database
// comes in as a dependency, so the pull is tested with fakes and no key.
//
// Confirmed against https://developers.pocketsmith.com on 9 December 2026 (the
// reference pages for GET /transaction_accounts/{id}/transactions and
// GET /users/{id}/transaction_accounts, and the pagination guide):
//   base URL        https://api.pocketsmith.com/v2
//   header          X-Developer-Key: <developer key>
//   GET /me                                        -> { id, ... }
//   GET /users/{id}/transaction_accounts           -> [TransactionAccount]
//        TransactionAccount: id (integer), name, number, type, currency_code, current_balance,
//        current_balance_date ("2015-07-03"), starting_balance, starting_balance_date,
//        created_at, updated_at ("2015-07-02T22:14:49Z"), institution
//   GET /transaction_accounts/{id}/transactions    -> [Transaction]
//        query: start_date, end_date ("2016-11-01"; each required when the other is given),
//               updated_since: "Limit to transactions updated since an ISO 8601 timestamp",
//               example "2020-10-14T09:20:33+13:00" (an explicit offset: the form isoUtc sends),
//               type (debit|credit), page
//   pagination      the guide: per_page 10..1000 (default 30) on any paginated resource,
//                   example "transactions?page=3&per_page=500"; reply headers Per-Page,
//                   Total and Link with rel="first" | "last" | "next" | "prev"
//   Transaction     id (integer), amount (number, negative for a debit), payee, memo,
//                   date ("2018-02-27"), status ("pending" | "posted"), is_transfer (boolean),
//                   category (Category or null), updated_at ("2018-02-27T22:42:22Z")
// VERIFY on the real feed: that current_balance_date moves day by day on a quiet
// account whose feed is alive (it is the liveness signal per bank below), and that the
// first since-pull after this change answers 200 with mode "since".
//
// The developer key lives in a closure here and is never logged, returned or stored.
//
// Settings the pull writes (ops.setting, each value at most 500 characters):
//   pocketsmith_accounts       [{id, name}] every transaction account
//   pocketsmith_cursor         the updated_since cursor: the pull time, or the earliest
//                              rejected row's updated_at, so a rejected row is fetched
//                              again until the ledger accepts it
//   pocketsmith_last_pull      when the last successful pull started (screens: as_at)
//   pocketsmith_delivery       {"<account id>": "YYYY-MM-DDTHH:MMZ"} the latest pull at
//                              which that account gave the ledger something new: a row
//                              PocketSmith updated after everything already seen (the later
//                              of the previous cursor and the previous pull) that the ledger
//                              did not reject. Re-fetched rows (the overlap, a held cursor)
//                              never move it. Every row counts on the first load
//   pocketsmith_balance_dates  {"<account id>": "YYYY-MM-DD"} current_balance_date per
//                              account as PocketSmith reports it: a feed that is alive
//                              keeps moving it; a lapsed consent leaves it behind
//   pocketsmith_last_result    the last pull's counts, reasons and cursor, for Feeds
//   pocketsmith_rejects        {"<id>@<updated_at>": [pulls, first_seen, reason]} rows the
//                              ledger keeps rejecting for a reason of the row itself, with
//                              the number of pulls in a row that rejected them
//   pocketsmith_skipped        {"total", "dropped", "rows": [{id, updated_at, reason,
//                              first_seen}]} rows the cursor passed after SKIP_AFTER_PULLS
//                              rejections; see Skipped below

export const BASE = "https://api.pocketsmith.com/v2";
export const FIRST_LOAD_DAYS = 90;
export const MIN_GAP_MS = 10 * 60 * 1000;
export const FORCE_GAP_MS = 2 * 60 * 1000; // with force only a pull still running is refused
export const BATCH = 200;
export const PER_PAGE = 500;
export const SETTING_MAX = 500; // ops.setting.value check
const MAX_PAGES_PER_ACCOUNT = 100; // 50 000 rows; a loop guard, never a limit in practice
const OVERLAP_MS = 10 * 60 * 1000; // updated_since is pushed back this far; idempotency absorbs the overlap
export const SKIP_AFTER_PULLS = 3; // a row rejected on this many pulls in a row stops holding the cursor
export const SKIP_MAX_PER_PULL = 3; // a pull that rejects more rows than this is a fault in the ledger, not in the rows

export type Account = { id: number; name: string; balanceDate: string | null };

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
  rejected?: { index: number; kind: string | null; reason: string }[]; // index is 0-based within the batch
};

export type Summary = {
  accounts: number;
  fetched: number;
  accepted: number;
  duplicates: number;
  rejected: number;
  reasons: string[];
  mode: "first_load" | "since";
  cursor: string; // the updated_since cursor the next pull will use
  cursor_held: boolean; // true when a rejected row kept it from advancing to the pull time
  skipped: number; // rows this pull let the cursor pass after SKIP_AFTER_PULLS rejections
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

const DATE = /^\d{4}-\d{2}-\d{2}$/;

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
        .filter((r): r is { id: number; name?: unknown; current_balance_date?: unknown } => typeof (r as { id?: unknown })?.id === "number")
        .map((r) => ({
          id: r.id,
          name: typeof r.name === "string" ? r.name : `account ${r.id}`,
          balanceDate: typeof r.current_balance_date === "string" && DATE.test(r.current_balance_date) ? r.current_balance_date : null,
        }));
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

// "YYYY-MM-DDTHH:MMZ": the minute, so a map over many accounts fits one setting.
export function isoMinute(d: Date): string {
  return d.toISOString().slice(0, 16) + "Z";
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
  if (!DATE.test(date)) return now.toISOString();
  const start = `${date}T04:00:00+10:00`;
  return new Date(start).getTime() > now.getTime() ? now.toISOString() : start;
}

// account_id is PocketSmith's id for the transaction account: it survives a rename,
// so a derivation per bank can group by it. account stays the name, as before.
export function toEvent(t: Transaction, account: Pick<Account, "id" | "name">, now: Date): Event {
  const payload: Record<string, unknown> = {
    pocketsmith_id: t.id,
    account: account.name,
    account_id: account.id,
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
export function accountsSetting(accounts: Pick<Account, "id" | "name">[]): string {
  const full = JSON.stringify(accounts.map((a) => ({ id: a.id, name: a.name.slice(0, 40) })));
  if (full.length <= SETTING_MAX) return full;
  return JSON.stringify(accounts.map((a) => a.id)).slice(0, SETTING_MAX);
}

// A map of account id to a date or time string as one setting. Keys are sorted by
// id. When it does not fit, the entries with the oldest values go first, so what
// remains is the freshest, and a bank that dropped out is noticed by its absence.
export function fitMap(map: Record<string, string>): string {
  const entries = Object.entries(map).sort(([a], [b]) => Number(a) - Number(b));
  let s = JSON.stringify(Object.fromEntries(entries));
  while (s.length > SETTING_MAX && entries.length > 0) {
    let oldest = 0;
    for (let i = 1; i < entries.length; i++) if (entries[i][1] < entries[oldest][1]) oldest = i;
    entries.splice(oldest, 1);
    s = JSON.stringify(Object.fromEntries(entries));
  }
  return s;
}

// The map a setting holds, or {} when the setting is missing or not a map of strings.
export function parseMap(value: string | null | undefined): Record<string, string> {
  if (!value) return {};
  try {
    const o = JSON.parse(value) as unknown;
    if (!o || typeof o !== "object" || Array.isArray(o)) return {};
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(o)) if (typeof v === "string") out[k] = v;
    return out;
  } catch {
    return {};
  }
}

// The cursor for updated_since: pocketsmith_cursor, else (a database from before the
// cursor existed) pocketsmith_last_pull, else null, which means the first load.
export function cursorFrom(cursorSetting: string | null | undefined, lastPullSetting: string | null | undefined): Date | null {
  for (const v of [cursorSetting, lastPullSetting]) {
    if (typeof v === "string" && !Number.isNaN(Date.parse(v))) return new Date(v);
  }
  return null;
}

// The last pull's outcome as one setting, for Feeds. Reasons are trimmed to fit.
export function resultSetting(summary: Summary, startedAt: Date): string {
  const base = {
    at: startedAt.toISOString(),
    mode: summary.mode,
    accounts: summary.accounts,
    fetched: summary.fetched,
    accepted: summary.accepted,
    duplicates: summary.duplicates,
    rejected: summary.rejected,
    cursor: summary.cursor,
    cursor_held: summary.cursor_held,
    skipped: summary.skipped,
  };
  let reasons = summary.reasons;
  let s = JSON.stringify({ ...base, reasons });
  while (s.length > SETTING_MAX && reasons.length > 0) {
    reasons = reasons.slice(0, -1);
    s = JSON.stringify({ ...base, reasons });
  }
  return s;
}

// Everything earlier pulls have already seen: the later of the cursor and the last
// pull's start. A row PocketSmith updated after it is new; one updated before it was
// fetched before (the 10-minute overlap, or the rows behind a held cursor).
export function seenThrough(cursor: Date | null, lastPullSetting: string | null | undefined): Date | null {
  const last = typeof lastPullSetting === "string" && !Number.isNaN(Date.parse(lastPullSetting)) ? Date.parse(lastPullSetting) : null;
  if (cursor === null) return last === null ? null : new Date(last);
  return new Date(last === null ? cursor.getTime() : Math.max(cursor.getTime(), last));
}

// A reason that belongs to the row itself, so rejecting it again will not change.
// Not counted towards a skip: a transient database error (connection, transaction
// rollback, resources, cancelled or timed out, lock not available, system error), and
// a reason about the kind or the device, which rejects every row alike.
const KIND_LEVEL = new Set(["unknown_kind", "source_not_allowed_for_kind", "tier_required_for_kind", "tier_conflicts_with_registry"]);
export function rowLevel(reason: string): boolean {
  if (KIND_LEVEL.has(reason)) return false;
  const m = reason.match(/^server_error_([0-9A-Z]{5})$/);
  if (m) return !/^(08|40|53|55P03|57|58)/.test(m[1]);
  return !reason.startsWith("server_error");
}

// Rows the ledger keeps rejecting: "<pocketsmith id>@<updated_at>" -> pulls in a row
// that rejected it, the first of those pulls (minute), the latest reason.
export type RejectEntry = { n: number; first_seen: string; reason: string };
export type Rejects = Record<string, RejectEntry>;

export function rejectKey(id: unknown, updatedAt: unknown): string {
  return `${String(id ?? "")}@${typeof updatedAt === "string" ? updatedAt : ""}`;
}

export function parseRejects(value: string | null | undefined): Rejects {
  if (!value) return {};
  try {
    const o = JSON.parse(value) as unknown;
    if (!o || typeof o !== "object" || Array.isArray(o)) return {};
    const out: Rejects = {};
    for (const [k, v] of Object.entries(o)) {
      if (Array.isArray(v) && typeof v[0] === "number" && v[0] >= 1 && typeof v[1] === "string" && typeof v[2] === "string") {
        out[k] = { n: Math.floor(v[0]), first_seen: v[1], reason: v[2] };
      }
    }
    return out;
  } catch {
    return {};
  }
}

// When it does not fit, the rows updated latest go first: the earliest ones hold the
// cursor, and a row that drops out only starts counting again, it is never skipped sooner.
export function rejectsSetting(rejects: Rejects): string {
  const updated = (k: string) => k.slice(k.indexOf("@") + 1);
  const entries = Object.entries(rejects).sort(([a], [b]) => (updated(a) < updated(b) ? -1 : updated(a) > updated(b) ? 1 : a < b ? -1 : 1));
  const enc = () => JSON.stringify(Object.fromEntries(entries.map(([k, v]) => [k.slice(0, 80), [v.n, v.first_seen, v.reason.slice(0, 60)]])));
  let s = enc();
  while (s.length > SETTING_MAX && entries.length > 0) {
    entries.pop();
    s = enc();
  }
  return s;
}

// Rows the cursor passed. total: every row ever skipped. rows: the ones still to be
// shown, oldest skip first; a row leaves when a later pull brings it into the ledger.
// dropped: rows pushed off the front of the list to fit 500 characters (they stay in
// ops.ingest_error, item and reason, for 90 days). Never lost silently: total and
// dropped only grow.
export type SkippedRow = { id: number; updated_at: string; reason: string; first_seen: string };
export type Skipped = { total: number; dropped: number; rows: SkippedRow[] };

export function parseSkipped(value: string | null | undefined): Skipped {
  const empty: Skipped = { total: 0, dropped: 0, rows: [] };
  if (!value) return empty;
  try {
    const o = JSON.parse(value) as { total?: unknown; dropped?: unknown; rows?: unknown };
    if (!o || typeof o !== "object") return empty;
    const rows = (Array.isArray(o.rows) ? o.rows : []).filter((r): r is SkippedRow =>
      !!r && typeof r === "object" && typeof r.id === "number" && typeof r.updated_at === "string" &&
      typeof r.reason === "string" && typeof r.first_seen === "string"
    ).map((r) => ({ id: r.id, updated_at: r.updated_at, reason: r.reason, first_seen: r.first_seen }));
    const total = typeof o.total === "number" ? Math.max(o.total, rows.length) : rows.length;
    const dropped = typeof o.dropped === "number" ? o.dropped : 0;
    return { total, dropped, rows };
  } catch {
    // An unreadable value is kept as a count, never reset to nothing.
    return { total: 1, dropped: 1, rows: [] };
  }
}

// Trims the oldest skips off the front until it fits; each one trimmed adds to dropped.
export function skippedSetting(skipped: Skipped): { value: string; skipped: Skipped } {
  const rows = skipped.rows.map((r) => ({ ...r, updated_at: r.updated_at.slice(0, 40), reason: r.reason.slice(0, 60) }));
  let dropped = skipped.dropped;
  let s = JSON.stringify({ total: skipped.total, dropped, rows });
  while (s.length > SETTING_MAX && rows.length > 0) {
    rows.shift();
    dropped++;
    s = JSON.stringify({ total: skipped.total, dropped, rows });
  }
  return { value: s, skipped: { total: skipped.total, dropped, rows } };
}

export type Deps = {
  client: Client;
  cursor: Date | null; // see cursorFrom; null is the first load
  seenThrough?: Date | null; // see seenThrough; defaults to the cursor
  delivery: Record<string, string>; // ops.setting pocketsmith_delivery as last written
  rejects?: Rejects; // ops.setting pocketsmith_rejects as last written
  skipped?: Skipped; // ops.setting pocketsmith_skipped as last written
  now: Date;
  ingest(events: Event[]): Promise<IngestResult>;
  writeSetting(key: string, value: string): Promise<void>;
};

// The pull. Reads every account, turns every transaction into a txn.synced event,
// hands them to ledger.ingest in batches, then records the pull. Throws
// PocketSmithError on any API answer that is not 2xx; the caller maps it to 502.
export async function pull(deps: Deps): Promise<Summary> {
  const { client, cursor, now } = deps;
  const startedAt = now; // recorded as the pull time, so updates during the pull are seen next time
  const seen = deps.seenThrough === undefined ? cursor : deps.seenThrough;
  const prevRejects = deps.rejects ?? {};
  const prevSkipped = deps.skipped ?? { total: 0, dropped: 0, rows: [] };

  const query: Record<string, string> = cursor
    ? { updated_since: isoUtc(new Date(cursor.getTime() - OVERLAP_MS)) }
    : { start_date: brisbaneDate(now, -FIRST_LOAD_DAYS), end_date: brisbaneDate(now, 1) };

  const { id: userId } = await client.me();
  const accounts = await client.accounts(userId);

  const events: Event[] = [];
  const balanceDates: Record<string, string> = {};
  for (const account of accounts) {
    const rows = await client.transactions(account.id, query);
    for (const t of rows) events.push(toEvent(t, account, now));
    if (account.balanceDate) balanceDates[String(account.id)] = account.balanceDate;
  }

  let accepted = 0, duplicates = 0;
  const reasons = new Set<string>();
  const rejectedAt = new Map<number, string>(); // index into events -> reason
  let unplaced = 0; // rejections whose index names no row: the cursor cannot tell what to wait for
  for (let i = 0; i < events.length; i += BATCH) {
    const batch = events.slice(i, i + BATCH);
    const result = await deps.ingest(batch);
    if (result.error) throw new Error(`ingest: ${result.error}`);
    accepted += result.accepted ?? 0;
    duplicates += result.duplicates ?? 0;
    for (const r of result.rejected ?? []) {
      reasons.add(r.reason);
      if (Number.isInteger(r.index) && r.index >= 0 && r.index < batch.length) rejectedAt.set(i + r.index, r.reason);
      else unplaced++;
    }
  }

  // Per bank: the pull at which it last gave the ledger something new (carried forward
  // when it gave nothing new today; an account that is gone drops out), and the date of
  // the balance it holds now. Re-fetched and rejected rows are not delivery.
  const fresh = new Set<string>();
  const inLedger = new Set<number>(); // pocketsmith ids the ledger now holds
  events.forEach((e, i) => {
    if (rejectedAt.has(i)) return;
    if (typeof e.payload.pocketsmith_id === "number") inLedger.add(e.payload.pocketsmith_id);
    const at = Date.parse(String(e.payload.updated_at ?? ""));
    if (seen === null || (!Number.isNaN(at) && at > seen.getTime())) fresh.add(String(e.payload.account_id));
  });
  const delivery: Record<string, string> = {};
  for (const account of accounts) {
    const id = String(account.id);
    if (fresh.has(id)) delivery[id] = isoMinute(startedAt);
    else if (deps.delivery[id]) delivery[id] = deps.delivery[id];
  }

  // Rows rejected for a reason of their own are counted pull by pull. On the
  // SKIP_AFTER_PULLS-th pull in a row the cursor passes the row and it goes on the
  // skipped list for Feeds. A pull that rejects more than SKIP_MAX_PER_PULL such rows
  // counts nothing: that is the ledger at fault, and the cursor holds for every row.
  const alreadySkipped = new Set(prevSkipped.rows.map((r) => rejectKey(r.id, r.updated_at)));
  const rejectedRows = [...rejectedAt.entries()].map(([i, reason]) => ({
    key: rejectKey(events[i].payload.pocketsmith_id, events[i].payload.updated_at),
    id: events[i].payload.pocketsmith_id,
    updatedAt: events[i].payload.updated_at,
    reason,
  }));
  const countable = rejectedRows.filter((r) => rowLevel(r.reason) && !alreadySkipped.has(r.key));
  const counting = new Set(countable.length <= SKIP_MAX_PER_PULL ? countable.map((r) => r.key) : []);
  const minute = isoMinute(startedAt);
  const rejects: Rejects = {};
  const skipNow: SkippedRow[] = [];
  const passed = new Set<string>(alreadySkipped); // keys that no longer hold the cursor
  for (const r of rejectedRows) {
    if (passed.has(r.key) || rejects[r.key]) continue;
    const prev = prevRejects[r.key];
    if (!counting.has(r.key)) {
      if (prev) rejects[r.key] = prev; // not counted this pull, not forgotten either
      continue;
    }
    const entry = { n: (prev?.n ?? 0) + 1, first_seen: prev?.first_seen ?? minute, reason: r.reason };
    if (entry.n >= SKIP_AFTER_PULLS) {
      skipNow.push({ id: typeof r.id === "number" ? r.id : -1, updated_at: typeof r.updatedAt === "string" ? r.updatedAt : "", reason: r.reason, first_seen: entry.first_seen });
      passed.add(r.key);
    } else {
      rejects[r.key] = entry;
    }
  }

  // The cursor never passes a rejected row it has not skipped. It waits at that row's
  // updated_at until the ledger accepts the row (a schema fix, or a database that is
  // back) or the row is skipped; the rows fetched again meanwhile are duplicates by idem
  // and cost nothing. A held row whose updated_at cannot be read holds the cursor where
  // it was (the first load's start when there was none), so nothing can be skipped unseen.
  let earliestHeld: number | null = null;
  let unreadableHeld = unplaced > 0;
  for (const r of rejectedRows) {
    if (passed.has(r.key)) continue;
    const at = Date.parse(String(r.updatedAt ?? ""));
    if (Number.isNaN(at)) unreadableHeld = true;
    else if (earliestHeld === null || at < earliestHeld) earliestHeld = at;
  }
  const floor = cursor ?? new Date(startedAt.getTime() - FIRST_LOAD_DAYS * 24 * 60 * 60 * 1000);
  let next = startedAt;
  if (unreadableHeld) next = floor;
  else if (earliestHeld !== null) next = new Date(Math.min(earliestHeld, startedAt.getTime()));

  // The skipped list: new skips appended; a listed row leaves once the ledger holds it.
  const keptRows = prevSkipped.rows.filter((r) => !inLedger.has(r.id));
  const skippedChanged = skipNow.length > 0 || keptRows.length !== prevSkipped.rows.length;
  const skipped = skippedSetting({ total: prevSkipped.total + skipNow.length, dropped: prevSkipped.dropped, rows: [...keptRows, ...skipNow] });

  const summary: Summary = {
    accounts: accounts.length,
    fetched: events.length,
    accepted,
    duplicates,
    rejected: rejectedAt.size + unplaced,
    reasons: [...reasons].sort(),
    mode: cursor ? "since" : "first_load",
    cursor: next.toISOString(),
    cursor_held: next.getTime() < startedAt.getTime(),
    skipped: skipNow.length,
  };

  await deps.writeSetting("pocketsmith_accounts", accountsSetting(accounts));
  await deps.writeSetting("pocketsmith_delivery", fitMap(delivery));
  if (Object.keys(balanceDates).length > 0) await deps.writeSetting("pocketsmith_balance_dates", fitMap(balanceDates));
  if (Object.keys(rejects).length > 0 || Object.keys(prevRejects).length > 0) {
    await deps.writeSetting("pocketsmith_rejects", rejectsSetting(rejects));
  }
  // Written before the cursor, so a skip is on record before the cursor passes the row.
  if (skippedChanged) await deps.writeSetting("pocketsmith_skipped", skipped.value);
  await deps.writeSetting("pocketsmith_cursor", summary.cursor);
  await deps.writeSetting("pocketsmith_last_pull", startedAt.toISOString());
  await deps.writeSetting("pocketsmith_last_result", resultSetting(summary, startedAt));

  return summary;
}
