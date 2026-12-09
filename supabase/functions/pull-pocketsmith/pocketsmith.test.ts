// deno test --allow-net=0.0.0.0 supabase/functions/pull-pocketsmith/pocketsmith.test.ts
// Exercises the pull with a fake PocketSmith and a fake ledger. No key, no network.

import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import {
  accountsSetting,
  parseRejects,
  parseSkipped,
  rejectKey,
  rejectsSetting,
  rowLevel,
  seenThrough,
  SKIP_AFTER_PULLS,
  type Skipped,
  skippedSetting,
  BASE,
  brisbaneDate,
  cursorFrom,
  type Event,
  fitMap,
  isoMinute,
  isoUtc,
  makeClient,
  nextLink,
  occurredAt,
  parseMap,
  PocketSmithError,
  pull,
  resultSetting,
  SETTING_MAX,
  type Summary,
  toEvent,
} from "../_shared/pocketsmith.ts";

const NOW = new Date("2026-12-09T13:00:00Z"); // 11pm Brisbane, 9 December
const ACCT = { id: 7, name: "NAB Visa", balanceDate: null };

Deno.test("nextLink reads rel=next and ignores the rest", () => {
  const h = `<${BASE}/x?page=1>; rel="first", <${BASE}/x?page=3>; rel="next", <${BASE}/x?page=9>; rel="last"`;
  assertEquals(nextLink(h), `${BASE}/x?page=3`);
  assertEquals(nextLink(`<${BASE}/x?page=9>; rel="last"`), null);
  assertEquals(nextLink(null), null);
});

Deno.test("isoUtc carries an explicit offset, the form the API's updated_since example shows", () => {
  assertEquals(isoUtc(NOW), "2026-12-09T13:00:00+00:00");
  assertEquals(isoMinute(NOW), "2026-12-09T13:00Z");
});

Deno.test("brisbaneDate shifts by whole days in Brisbane", () => {
  assertEquals(brisbaneDate(NOW), "2026-12-09");
  assertEquals(brisbaneDate(NOW, 1), "2026-12-10");
  assertEquals(brisbaneDate(new Date("2026-12-09T15:00:00Z")), "2026-12-10"); // 1am next day in Brisbane
});

Deno.test("occurredAt is 4am Brisbane on the bank's date, or now when that is still ahead", () => {
  assertEquals(occurredAt("2026-12-08", NOW), "2026-12-08T04:00:00+10:00");
  // 1am Brisbane on the 10th, row dated the 10th: 4am has not come, so the stamp is now.
  const early = new Date("2026-12-09T15:00:00Z");
  assertEquals(occurredAt("2026-12-10", early), early.toISOString());
  assertEquals(occurredAt("garbage", NOW), NOW.toISOString());
});

Deno.test("toEvent keeps the sign, the pending and transfer flags, the account id and the idem", () => {
  const e = toEvent(
    {
      id: 123, amount: -12.3, payee: "Woolworths", memo: null, date: "2026-12-08", status: "pending",
      is_transfer: false, category: { title: "Groceries" }, updated_at: "2026-12-08T10:00:00Z",
    },
    ACCT,
    NOW,
  );
  assertEquals(e.kind, "txn.synced");
  assertEquals(e.idem, "pocketsmith:123:2026-12-08T10:00:00Z");
  assertEquals(e.occurred_at, "2026-12-08T04:00:00+10:00");
  assertEquals(e.payload, {
    pocketsmith_id: 123, account: "NAB Visa", account_id: 7, amount: -12.3, payee: "Woolworths", date: "2026-12-08",
    pending: true, transfer: false, updated_at: "2026-12-08T10:00:00Z", category: "Groceries",
  });
  const bare = toEvent(
    { id: 1, amount: 50, payee: null, original_payee: "PAYROLL", date: "2026-12-01", status: "posted", is_transfer: true, category: null, updated_at: "u" },
    { id: 8, name: "ubank Save" }, NOW,
  );
  assertEquals(bare.payload.payee, "PAYROLL");
  assertEquals(bare.payload.pending, false);
  assertEquals(bare.payload.transfer, true);
  assert(!("memo" in bare.payload) && !("category" in bare.payload));
});

Deno.test("accountsSetting fits ops.setting's 500 characters", () => {
  const many = Array.from({ length: 40 }, (_, i) => ({ id: 1000 + i, name: `Account number ${i} with a long name` }));
  const s = accountsSetting(many);
  assert(s.length <= SETTING_MAX);
  assertEquals(JSON.parse(s)[0], 1000);
  assertEquals(accountsSetting([{ id: 7, name: "NAB" }]), '[{"id":7,"name":"NAB"}]');
});

Deno.test("fitMap sorts by id and drops the oldest entries until it fits", () => {
  assertEquals(fitMap({ "20": "2026-12-09T01:00Z", "3": "2026-12-08T01:00Z" }), '{"3":"2026-12-08T01:00Z","20":"2026-12-09T01:00Z"}');
  const many: Record<string, string> = {};
  for (let i = 0; i < 40; i++) many[String(10_000_000 + i)] = `2026-11-${String(1 + (i % 28)).padStart(2, "0")}T00:00Z`;
  const s = fitMap(many);
  assert(s.length <= SETTING_MAX);
  const kept = Object.values(JSON.parse(s) as Record<string, string>);
  assert(kept.length > 0 && kept.length < 40);
  // Everything dropped is older than everything kept.
  const dropped = Object.entries(many).filter(([k]) => !(k in JSON.parse(s))).map(([, v]) => v);
  assert(dropped.every((d) => kept.every((k) => d <= k)));
  assertEquals(fitMap({}), "{}");
});

Deno.test("parseMap reads a map of strings and nothing else", () => {
  assertEquals(parseMap('{"1":"2026-12-09T01:00Z","2":5}'), { "1": "2026-12-09T01:00Z" });
  assertEquals(parseMap(null), {});
  assertEquals(parseMap("not json"), {});
  assertEquals(parseMap("[1,2]"), {});
});

Deno.test("cursorFrom prefers the cursor, falls back to the pull time, else first load", () => {
  assertEquals(cursorFrom("2026-12-09T10:00:00.000Z", "2026-12-09T12:00:00.000Z"), new Date("2026-12-09T10:00:00Z"));
  assertEquals(cursorFrom(null, "2026-12-09T12:00:00.000Z"), new Date("2026-12-09T12:00:00Z"));
  assertEquals(cursorFrom("garbage", "2026-12-09T12:00:00.000Z"), new Date("2026-12-09T12:00:00Z"));
  assertEquals(cursorFrom(null, null), null);
});

Deno.test("resultSetting fits 500 characters by trimming reasons", () => {
  const summary: Summary = {
    accounts: 9, fetched: 12, accepted: 10, duplicates: 1, rejected: 1, mode: "since",
    reasons: Array.from({ length: 30 }, (_, i) => `reason_number_${i}_that_is_rather_long_indeed`),
    cursor: "2026-12-09T13:00:00.000Z", cursor_held: true, skipped: 0,
  };
  const s = resultSetting(summary, NOW);
  assert(s.length <= SETTING_MAX);
  const o = JSON.parse(s);
  assertEquals(o.rejected, 1);
  assertEquals(o.cursor_held, true);
  assertEquals(o.at, NOW.toISOString());
  assert(o.reasons.length < 30);
});

// A fake PocketSmith: records the URLs it was asked for, pages the transactions.
function fakeServer(opts: {
  status?: number;
  perAccount: Record<string, unknown[]>;
  pageSize?: number;
  balanceDates?: Record<string, string>;
}) {
  const urls: string[] = [];
  const fetchImpl = ((input: string | URL | Request) => {
    const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    urls.push(url.href);
    const ok = (body: unknown, headers: Record<string, string> = {}) =>
      Promise.resolve(new Response(JSON.stringify(body), { status: 200, headers: { "content-type": "application/json", ...headers } }));
    if (opts.status) return Promise.resolve(new Response(JSON.stringify({ error: "x" }), { status: opts.status }));
    if (url.pathname === "/v2/me") return ok({ id: 42 });
    if (url.pathname === "/v2/users/42/transaction_accounts") {
      return ok(Object.keys(opts.perAccount).map((id) => ({
        id: Number(id), name: `Acct ${id}`, type: "bank",
        ...(opts.balanceDates?.[id] ? { current_balance_date: opts.balanceDates[id] } : {}),
      })));
    }
    const m = url.pathname.match(/^\/v2\/transaction_accounts\/(\d+)\/transactions$/);
    if (m) {
      const all = opts.perAccount[m[1]] ?? [];
      const size = opts.pageSize ?? 1000;
      const page = Number(url.searchParams.get("page") ?? "1");
      const slice = all.slice((page - 1) * size, page * size);
      const headers: Record<string, string> = {};
      if (page * size < all.length) {
        const next = new URL(url.href);
        next.searchParams.set("page", String(page + 1));
        headers.link = `<${next.href}>; rel="next", <${url.href}>; rel="first"`;
      }
      return ok(slice, headers);
    }
    return Promise.resolve(new Response("{}", { status: 404 }));
  }) as typeof fetch;
  return { fetchImpl, urls };
}

function tx(id: number, extra: Record<string, unknown> = {}) {
  return { id, amount: -id, payee: `P${id}`, date: "2026-12-08", status: "posted", is_transfer: false, category: null, updated_at: "2026-12-08T00:00:00Z", ...extra };
}

Deno.test("pull: first load asks for 90 days, pages every account, batches by 200, records the pull", async () => {
  const rows = Array.from({ length: 450 }, (_, i) => tx(i + 1));
  const { fetchImpl, urls } = fakeServer({ perAccount: { "1": rows, "2": [tx(9001)] }, balanceDates: { "1": "2026-12-09" } });
  const batches: Event[][] = [];
  const settings: Record<string, string> = {};
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    cursor: null,
    delivery: {},
    now: NOW,
    ingest: (events) => {
      batches.push(events);
      return Promise.resolve({ accepted: events.length - 1, duplicates: 1, rejected: [] });
    },
    writeSetting: (k, v) => { settings[k] = v; return Promise.resolve(); },
  });
  assertEquals(summary.mode, "first_load");
  assertEquals(summary.accounts, 2);
  assertEquals(summary.fetched, 451);
  assertEquals(batches.map((b) => b.length), [200, 200, 51]);
  assertEquals(summary.accepted, 448);
  assertEquals(summary.duplicates, 3);
  assertEquals(summary.rejected, 0);
  assertEquals(summary.cursor, NOW.toISOString());
  assertEquals(summary.cursor_held, false);
  const first = urls.find((u) => u.includes("/transaction_accounts/1/transactions"))!;
  const q = new URL(first).searchParams;
  assertEquals(q.get("start_date"), "2026-09-10");
  assertEquals(q.get("end_date"), "2026-12-10");
  assertEquals(q.get("per_page"), "500");
  assertEquals(q.get("updated_since"), null);
  assertEquals(settings.pocketsmith_last_pull, NOW.toISOString());
  assertEquals(settings.pocketsmith_cursor, NOW.toISOString());
  assertEquals(JSON.parse(settings.pocketsmith_accounts), [{ id: 1, name: "Acct 1" }, { id: 2, name: "Acct 2" }]);
  assertEquals(JSON.parse(settings.pocketsmith_delivery), { "1": "2026-12-09T13:00Z", "2": "2026-12-09T13:00Z" });
  assertEquals(JSON.parse(settings.pocketsmith_balance_dates), { "1": "2026-12-09" }); // account 2 gave none
  const result = JSON.parse(settings.pocketsmith_last_result);
  assertEquals([result.mode, result.fetched, result.accepted, result.rejected, result.cursor_held], ["first_load", 451, 448, 0, false]);
  assertEquals(batches[0][0].idem, "pocketsmith:1:2026-12-08T00:00:00Z");
  assertEquals(batches[0][0].payload.account_id, 1);
  for (const k of Object.keys(settings)) assert(/^[a-z_]{1,40}$/.test(k) && settings[k].length <= SETTING_MAX, k);
});

Deno.test("pull: a later run asks for updated_since ten minutes before the cursor and collects reasons", async () => {
  const { fetchImpl, urls } = fakeServer({ perAccount: { "1": [tx(1), tx(2)] } });
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    cursor: new Date("2026-12-09T10:00:00Z"),
    delivery: {},
    now: NOW,
    ingest: () => Promise.resolve({ accepted: 0, duplicates: 1, rejected: [{ index: 1, kind: "txn.synced", reason: "payload_does_not_match_schema" }] }),
    writeSetting: () => Promise.resolve(),
  });
  assertEquals(summary.mode, "since");
  assertEquals(summary.duplicates, 1);
  assertEquals(summary.rejected, 1);
  assertEquals(summary.reasons, ["payload_does_not_match_schema"]);
  const q = new URL(urls.find((u) => u.includes("/transactions"))!).searchParams;
  assertEquals(q.get("updated_since"), "2026-12-09T09:50:00+00:00");
  assertEquals(q.get("start_date"), null);
});

Deno.test("pull: the cursor waits at the earliest rejected row while the pull time advances", async () => {
  // Three rows in two batches' worth of indexes: the rejected ones are updated at 02:00 and 05:00.
  const rows = [
    tx(1, { updated_at: "2026-12-09T12:00:00Z" }),
    tx(2, { updated_at: "2026-12-09T05:00:00Z" }),
    tx(3, { updated_at: "2026-12-09T02:00:00Z" }),
  ];
  const { fetchImpl } = fakeServer({ perAccount: { "1": rows } });
  const settings: Record<string, string> = {};
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    cursor: new Date("2026-12-09T10:00:00Z"),
    delivery: {},
    now: NOW,
    ingest: () => Promise.resolve({
      accepted: 1, duplicates: 0,
      rejected: [
        { index: 1, kind: "txn.synced", reason: "payload_does_not_match_schema" },
        { index: 2, kind: "txn.synced", reason: "server_error_57014" },
      ],
    }),
    writeSetting: (k, v) => { settings[k] = v; return Promise.resolve(); },
  });
  assertEquals(summary.rejected, 2);
  assertEquals(summary.cursor, "2026-12-09T02:00:00.000Z");
  assertEquals(summary.cursor_held, true);
  assertEquals(settings.pocketsmith_cursor, "2026-12-09T02:00:00.000Z");
  assertEquals(settings.pocketsmith_last_pull, NOW.toISOString()); // the pull itself happened
  const result = JSON.parse(settings.pocketsmith_last_result);
  assertEquals(result.rejected, 2);
  assertEquals(result.cursor_held, true);
  assertEquals(result.reasons, ["payload_does_not_match_schema", "server_error_57014"]);
});

Deno.test("pull: a rejected row in a later batch is found by its index within that batch", async () => {
  const rows = Array.from({ length: 250 }, (_, i) => tx(i + 1, { updated_at: "2026-12-09T12:00:00Z" }));
  rows[230] = tx(231, { updated_at: "2026-12-09T03:00:00Z" }); // batch 2, index 30
  const { fetchImpl } = fakeServer({ perAccount: { "1": rows } });
  let batch = 0;
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    cursor: new Date("2026-12-09T10:00:00Z"),
    delivery: {},
    now: NOW,
    ingest: (events) => {
      batch++;
      return Promise.resolve(batch === 2
        ? { accepted: events.length - 1, duplicates: 0, rejected: [{ index: 30, kind: "txn.synced", reason: "x" }] }
        : { accepted: events.length, duplicates: 0, rejected: [] });
    },
    writeSetting: () => Promise.resolve(),
  });
  assertEquals(summary.cursor, "2026-12-09T03:00:00.000Z");
});

Deno.test("pull: a rejected row whose updated_at cannot be read holds the cursor where it was", async () => {
  const { fetchImpl } = fakeServer({ perAccount: { "1": [tx(1, { updated_at: "" })] } });
  const cursor = new Date("2026-12-09T10:00:00Z");
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    cursor,
    delivery: {},
    now: NOW,
    ingest: () => Promise.resolve({ accepted: 0, duplicates: 0, rejected: [{ index: 0, kind: "txn.synced", reason: "payload_does_not_match_schema" }] }),
    writeSetting: () => Promise.resolve(),
  });
  assertEquals(summary.cursor, cursor.toISOString());
  assertEquals(summary.cursor_held, true);
  // On a first load the same case holds the cursor at the load's start.
  const first = await pull({
    client: makeClient("test-key", fakeServer({ perAccount: { "1": [tx(1, { updated_at: "" })] } }).fetchImpl),
    cursor: null,
    delivery: {},
    now: NOW,
    ingest: () => Promise.resolve({ accepted: 0, duplicates: 0, rejected: [{ index: 0, kind: "txn.synced", reason: "x" }] }),
    writeSetting: () => Promise.resolve(),
  });
  assertEquals(first.cursor, new Date(NOW.getTime() - 90 * 24 * 60 * 60 * 1000).toISOString());
  // A rejection whose index names no row holds the cursor the same way.
  const lost = await pull({
    client: makeClient("test-key", fakeServer({ perAccount: { "1": [tx(1, { updated_at: "2026-12-09T12:00:00Z" })] } }).fetchImpl),
    cursor, delivery: {}, now: NOW,
    ingest: () => Promise.resolve({ accepted: 0, duplicates: 0, rejected: [{ index: 7, kind: "txn.synced", reason: "x" }] }),
    writeSetting: () => Promise.resolve(),
  });
  assertEquals([lost.cursor, lost.rejected], [cursor.toISOString(), 1]);
});

Deno.test("pull: delivery is per bank: rows move it, a quiet bank keeps its last time, a gone bank drops out", async () => {
  const { fetchImpl } = fakeServer({
    perAccount: { "1": [tx(1, { updated_at: "2026-12-09T12:00:00Z" })], "2": [], "3": [] }, // 1's row is new since the cursor
    balanceDates: { "1": "2026-12-09", "2": "2026-12-09", "3": "2026-11-20" },
  });
  const settings: Record<string, string> = {};
  await pull({
    client: makeClient("test-key", fetchImpl),
    cursor: new Date("2026-12-09T10:00:00Z"),
    delivery: { "2": "2026-12-01T00:00Z", "9": "2026-12-05T00:00Z" }, // 9 no longer exists; 3 never delivered
    now: NOW,
    ingest: (events) => Promise.resolve({ accepted: events.length, duplicates: 0, rejected: [] }),
    writeSetting: (k, v) => { settings[k] = v; return Promise.resolve(); },
  });
  assertEquals(JSON.parse(settings.pocketsmith_delivery), { "1": "2026-12-09T13:00Z", "2": "2026-12-01T00:00Z" });
  assertEquals(JSON.parse(settings.pocketsmith_balance_dates), { "1": "2026-12-09", "2": "2026-12-09", "3": "2026-11-20" });
});

Deno.test("pull: a PocketSmith error carries only its status and writes no setting", async () => {
  const { fetchImpl } = fakeServer({ status: 403, perAccount: {} });
  let wrote = false;
  const err = await assertRejects(
    () => pull({
      client: makeClient("test-key", fetchImpl),
      cursor: null, delivery: {}, now: NOW,
      ingest: () => Promise.resolve({ accepted: 0, duplicates: 0, rejected: [] }),
      writeSetting: () => { wrote = true; return Promise.resolve(); },
    }),
    PocketSmithError,
  );
  assertEquals(err.status, 403);
  assert(!err.message.includes("test-key"));
  assertEquals(wrote, false);
});

Deno.test("pull: the ledger refusing the device is an error, not a silent zero, and the cursor stays", async () => {
  const { fetchImpl } = fakeServer({ perAccount: { "1": [tx(1)] } });
  let wrote = false;
  await assertRejects(
    () => pull({
      client: makeClient("test-key", fetchImpl),
      cursor: null, delivery: {}, now: NOW,
      ingest: () => Promise.resolve({ error: "unauthorized" }),
      writeSetting: () => { wrote = true; return Promise.resolve(); },
    }),
    Error,
    "ingest: unauthorized",
  );
  assertEquals(wrote, false);
});

Deno.test("client sends the developer key header and nothing else secret", async () => {
  let seen: Headers | null = null;
  const fetchImpl = ((_: string | URL | Request, init?: RequestInit) => {
    seen = new Headers(init?.headers);
    return Promise.resolve(new Response(JSON.stringify({ id: 42 }), { status: 200 }));
  }) as typeof fetch;
  const me = await makeClient("k-123", fetchImpl).me();
  assertEquals(me.id, 42);
  assertEquals(seen!.get("x-developer-key"), "k-123");
});

Deno.test("client reads current_balance_date only when it is a date", async () => {
  const fetchImpl = ((input: string | URL | Request) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const body = url.endsWith("/me") ? { id: 42 } : [
      { id: 1, name: "A", current_balance_date: "2026-12-09" },
      { id: 2, name: "B", current_balance_date: null },
      { id: 3, name: "C", current_balance_date: "yesterday" },
      { id: "x", name: "not an account" },
    ];
    return Promise.resolve(new Response(JSON.stringify(body), { status: 200 }));
  }) as typeof fetch;
  const accounts = await makeClient("k", fetchImpl).accounts(42);
  assertEquals(accounts, [
    { id: 1, name: "A", balanceDate: "2026-12-09" },
    { id: 2, name: "B", balanceDate: null },
    { id: 3, name: "C", balanceDate: null },
  ]);
});

// ---------------------------------------------------------------------------
// Delivery means new to the ledger; a row the ledger keeps rejecting is skipped
// after three pulls and put on record.

function settingsStore(initial: Record<string, string> = {}) {
  const settings: Record<string, string> = { ...initial };
  return { settings, writeSetting: (k: string, v: string) => { settings[k] = v; return Promise.resolve(); } };
}

Deno.test("seenThrough is the later of the cursor and the last pull", () => {
  const c = new Date("2026-12-09T02:00:00Z");
  assertEquals(seenThrough(c, "2026-12-09T10:00:00.000Z"), new Date("2026-12-09T10:00:00Z"));
  assertEquals(seenThrough(new Date("2026-12-09T11:00:00Z"), "2026-12-09T10:00:00.000Z"), new Date("2026-12-09T11:00:00Z"));
  assertEquals(seenThrough(c, null), c);
  assertEquals(seenThrough(c, "garbage"), c);
  assertEquals(seenThrough(null, null), null);
});

Deno.test("pull: re-fetched rows never stamp delivery: the overlap, a held cursor, and a rejected row", async () => {
  // Previous pull started 10:00; the cursor was held at 02:00 by a rejected row.
  // Account 1: only rows from before 10:00 (fetched again behind the held cursor).
  // Account 2: a row in the 10-minute overlap (09:55).
  // Account 3: a row new since 10:00 that the ledger rejects.
  // Account 4: a row new since 10:00 that the ledger takes.
  const { fetchImpl } = fakeServer({
    perAccount: {
      "1": [tx(1, { updated_at: "2026-12-09T02:00:00Z" }), tx(2, { updated_at: "2026-12-09T06:00:00Z" })],
      "2": [tx(3, { updated_at: "2026-12-09T09:55:00Z" })],
      "3": [tx(4, { updated_at: "2026-12-09T12:00:00Z" })],
      "4": [tx(5, { updated_at: "2026-12-09T12:30:00Z" })],
    },
  });
  const prior = { "1": "2026-12-08T13:00Z", "2": "2026-12-08T13:00Z", "3": "2026-12-08T13:00Z", "4": "2026-12-08T13:00Z" };
  const { settings, writeSetting } = settingsStore();
  await pull({
    client: makeClient("test-key", fetchImpl),
    cursor: new Date("2026-12-09T02:00:00Z"),
    seenThrough: new Date("2026-12-09T10:00:00Z"),
    delivery: prior,
    now: NOW,
    ingest: (events) => Promise.resolve({
      accepted: 1, duplicates: events.length - 3,
      rejected: events.flatMap((e, index) =>
        e.payload.pocketsmith_id === 1 || e.payload.pocketsmith_id === 4
          ? [{ index, kind: "txn.synced", reason: "payload_does_not_match_schema" }] : []),
    }),
    writeSetting,
  });
  assertEquals(JSON.parse(settings.pocketsmith_delivery), { ...prior, "4": "2026-12-09T13:00Z" });
});

Deno.test("pull: known-bad for delivery: without seenThrough a held cursor would stamp every re-fetched bank", async () => {
  // The same re-fetch as above, but the only thing known is the held cursor: rows after
  // it count. This is the bug the last pull time fixes, kept as the fixture that fails.
  const { fetchImpl } = fakeServer({ perAccount: { "1": [tx(2, { updated_at: "2026-12-09T06:00:00Z" })] } });
  const held = settingsStore();
  await pull({
    client: makeClient("test-key", fetchImpl), cursor: new Date("2026-12-09T02:00:00Z"), delivery: {}, now: NOW,
    ingest: () => Promise.resolve({ accepted: 0, duplicates: 1, rejected: [] }), writeSetting: held.writeSetting,
  });
  assertEquals(JSON.parse(held.settings.pocketsmith_delivery), { "1": "2026-12-09T13:00Z" });
  const fixed = settingsStore();
  await pull({
    client: makeClient("test-key", fakeServer({ perAccount: { "1": [tx(2, { updated_at: "2026-12-09T06:00:00Z" })] } }).fetchImpl),
    cursor: new Date("2026-12-09T02:00:00Z"), seenThrough: seenThrough(new Date("2026-12-09T02:00:00Z"), "2026-12-09T10:00:00.000Z"),
    delivery: {}, now: NOW,
    ingest: () => Promise.resolve({ accepted: 0, duplicates: 1, rejected: [] }), writeSetting: fixed.writeSetting,
  });
  assertEquals(JSON.parse(fixed.settings.pocketsmith_delivery), {});
});

// Runs pulls 3 hours apart against the same fake, threading the settings the way index.ts reads them.
async function pullsInARow(count: number, opts: {
  rows: unknown[];
  reject: (e: Event) => string | null;
  start?: Record<string, string>;
}) {
  const store = settingsStore(opts.start ?? { pocketsmith_last_pull: "2026-12-09T10:00:00.000Z", pocketsmith_cursor: "2026-12-09T10:00:00.000Z" });
  const summaries: Summary[] = [];
  const cursors: string[] = [];
  for (let k = 0; k < count; k++) {
    const now = new Date(NOW.getTime() + k * 3 * 60 * 60 * 1000);
    const { fetchImpl } = fakeServer({ perAccount: { "1": opts.rows } });
    const cursor = cursorFrom(store.settings.pocketsmith_cursor, store.settings.pocketsmith_last_pull);
    summaries.push(await pull({
      client: makeClient("test-key", fetchImpl),
      cursor,
      seenThrough: seenThrough(cursor, store.settings.pocketsmith_last_pull),
      delivery: parseMap(store.settings.pocketsmith_delivery),
      rejects: parseRejects(store.settings.pocketsmith_rejects),
      skipped: parseSkipped(store.settings.pocketsmith_skipped),
      now,
      ingest: (events) => {
        const rejected = events.flatMap((e, index) => {
          const reason = opts.reject(e);
          return reason ? [{ index, kind: "txn.synced", reason }] : [];
        });
        return Promise.resolve({ accepted: 0, duplicates: events.length - rejected.length, rejected });
      },
      writeSetting: store.writeSetting,
    }));
    cursors.push(store.settings.pocketsmith_cursor);
  }
  return { summaries, cursors, settings: store.settings };
}

Deno.test("pull: a row rejected on three pulls in a row is skipped, put on record, and the cursor passes it", async () => {
  const rows = [tx(77, { updated_at: "2026-12-09T09:58:00Z" }), tx(78, { updated_at: "2026-12-09T12:00:00Z" })];
  const { summaries, cursors, settings } = await pullsInARow(4, {
    rows,
    reject: (e) => (e.payload.pocketsmith_id === 77 ? "payload_does_not_match_schema" : null),
  });
  // Pulls 1 and 2 hold the cursor at the row; pull 3 skips it and the cursor moves to the pull time.
  assertEquals(cursors.slice(0, 2), ["2026-12-09T09:58:00.000Z", "2026-12-09T09:58:00.000Z"]);
  assertEquals(summaries.map((s) => s.cursor_held), [true, true, false, false]);
  assertEquals(summaries.map((s) => s.skipped), [0, 0, 1, 0]);
  assertEquals(cursors[2], new Date(NOW.getTime() + 6 * 3600_000).toISOString());
  const skipped = JSON.parse(settings.pocketsmith_skipped) as Skipped;
  assertEquals(skipped, {
    total: 1, dropped: 0,
    rows: [{ id: 77, updated_at: "2026-12-09T09:58:00Z", reason: "payload_does_not_match_schema", first_seen: "2026-12-09T13:00Z" }],
  });
  assertEquals(parseRejects(settings.pocketsmith_rejects), {}); // counted out once skipped
  assertEquals(JSON.parse(settings.pocketsmith_last_result).skipped, 0); // pull 4's own count
  for (const k of Object.keys(settings)) assert(/^[a-z_]{1,40}$/.test(k) && settings[k].length <= SETTING_MAX, k);
});

Deno.test("pull: known-bad for the skip: a transient error, a kind-level reason or a mass rejection never skips", async () => {
  const rows = [tx(77, { updated_at: "2026-12-09T09:58:00Z" })];
  for (const reason of ["server_error_57014", "server_error_08006", "server_error_40001", "unknown_kind", "source_not_allowed_for_kind"]) {
    const { summaries, settings } = await pullsInARow(5, { rows, reject: () => reason });
    assertEquals(summaries.map((s) => s.skipped), [0, 0, 0, 0, 0], reason);
    assert(summaries.every((s) => s.cursor_held), reason);
    assertEquals(settings.pocketsmith_skipped, undefined, reason);
  }
  // Four rows rejected at once is the ledger at fault: the cursor holds for all of them.
  const four = [1, 2, 3, 4].map((i) => tx(i, { updated_at: `2026-12-09T09:5${i}:00Z` }));
  const mass = await pullsInARow(5, { rows: four, reject: () => "payload_does_not_match_schema" });
  assertEquals(mass.summaries.map((s) => s.skipped), [0, 0, 0, 0, 0]);
  assertEquals(mass.cursors[4], "2026-12-09T09:51:00.000Z");
  // A deterministic database error belongs to the row and does count.
  assert(rowLevel("server_error_22P02") && rowLevel("payload_does_not_match_schema"));
  assert(!rowLevel("server_error_57014") && !rowLevel("tier_conflicts_with_registry"));
});

Deno.test("pull: a rejection that stops before the third pull starts the count again", async () => {
  let call = 0;
  const rows = [tx(77, { updated_at: "2026-12-09T09:58:00Z" })];
  const { summaries } = await pullsInARow(5, {
    rows,
    // Pulls 1, 2 reject; pull 3 accepts (one row, so call counts pulls); 4 and 5 reject again.
    reject: () => (++call === 3 ? null : "payload_does_not_match_schema"),
  });
  assertEquals(summaries.map((s) => s.skipped), [0, 0, 0, 0, 0]);
});

Deno.test("pull: a skipped row leaves the list once a later pull brings it into the ledger, and the total stays", async () => {
  const start = {
    pocketsmith_last_pull: "2026-12-09T10:00:00.000Z", pocketsmith_cursor: "2026-12-09T10:00:00.000Z",
    pocketsmith_skipped: JSON.stringify({ total: 2, dropped: 0, rows: [
      { id: 77, updated_at: "2026-12-01T00:00:00Z", reason: "payload_does_not_match_schema", first_seen: "2026-12-01T03:00Z" },
      { id: 90, updated_at: "2026-12-02T00:00:00Z", reason: "occurred_at_implausible", first_seen: "2026-12-02T03:00Z" },
    ] }),
  };
  // PocketSmith edits row 77, the new version is accepted.
  const { settings } = await pullsInARow(1, { rows: [tx(77, { updated_at: "2026-12-09T12:00:00Z" })], reject: () => null, start });
  const skipped = JSON.parse(settings.pocketsmith_skipped) as Skipped;
  assertEquals(skipped.total, 2);
  assertEquals(skipped.rows.map((r) => r.id), [90]);
});

Deno.test("skippedSetting never loses a row silently: what does not fit is counted in dropped", () => {
  const rows = Array.from({ length: 12 }, (_, i) => ({
    id: 100_000_000 + i, updated_at: "2026-12-09T02:00:00Z", reason: "payload_does_not_match_schema", first_seen: "2026-12-09T13:00Z",
  }));
  const { value, skipped } = skippedSetting({ total: 12, dropped: 0, rows });
  assert(value.length <= SETTING_MAX);
  const o = JSON.parse(value) as Skipped;
  assertEquals(o.total, 12);
  assertEquals(o.dropped + o.rows.length, 12);
  assert(o.dropped > 0);
  assertEquals(o.rows[o.rows.length - 1].id, 100_000_011); // the newest stay
  assertEquals(skipped, o);
  assertEquals(parseSkipped(value), o);
  assertEquals(parseSkipped(null), { total: 0, dropped: 0, rows: [] });
  assertEquals(parseSkipped("not json"), { total: 1, dropped: 1, rows: [] }); // kept as a count, never reset
});

Deno.test("rejectsSetting keeps the rows that hold the cursor when it must trim, and parses back", () => {
  const rejects: Record<string, { n: number; first_seen: string; reason: string }> = {};
  for (let i = 0; i < 10; i++) {
    rejects[rejectKey(100_000_000 + i, `2026-12-0${i}T02:00:00Z`)] = { n: 2, first_seen: "2026-12-09T13:00Z", reason: "payload_does_not_match_schema" };
  }
  const s = rejectsSetting(rejects);
  assert(s.length <= SETTING_MAX);
  const back = parseRejects(s);
  const kept = Object.keys(back);
  assert(kept.length > 0 && kept.length < 10);
  assert(kept.includes(rejectKey(100_000_000, "2026-12-00T02:00:00Z"))); // earliest updated_at kept
  assertEquals(back[kept[0]], { n: 2, first_seen: "2026-12-09T13:00Z", reason: "payload_does_not_match_schema" });
  assertEquals(parseRejects('{"x@y":["2","a","b"],"z@w":[1,"a","b"]}'), { "z@w": { n: 1, first_seen: "a", reason: "b" } });
  assertEquals(SKIP_AFTER_PULLS, 3);
});
