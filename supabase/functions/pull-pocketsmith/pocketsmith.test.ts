// deno test --allow-net=0.0.0.0 supabase/functions/pull-pocketsmith/pocketsmith.test.ts
// Exercises the pull with a fake PocketSmith and a fake ledger. No key, no network.

import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import {
  accountsSetting,
  BASE,
  brisbaneDate,
  type Event,
  isoUtc,
  makeClient,
  nextLink,
  occurredAt,
  PocketSmithError,
  pull,
  toEvent,
} from "../_shared/pocketsmith.ts";

const NOW = new Date("2026-12-09T13:00:00Z"); // 11pm Brisbane, 9 December

Deno.test("nextLink reads rel=next and ignores the rest", () => {
  const h = `<${BASE}/x?page=1>; rel="first", <${BASE}/x?page=3>; rel="next", <${BASE}/x?page=9>; rel="last"`;
  assertEquals(nextLink(h), `${BASE}/x?page=3`);
  assertEquals(nextLink(`<${BASE}/x?page=9>; rel="last"`), null);
  assertEquals(nextLink(null), null);
});

Deno.test("isoUtc carries an explicit offset the ledger accepts", () => {
  assertEquals(isoUtc(NOW), "2026-12-09T13:00:00+00:00");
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

Deno.test("toEvent keeps the sign, the pending and transfer flags, and the idem", () => {
  const e = toEvent(
    {
      id: 123, amount: -12.3, payee: "Woolworths", memo: null, date: "2026-12-08", status: "pending",
      is_transfer: false, category: { title: "Groceries" }, updated_at: "2026-12-08T10:00:00Z",
    },
    "NAB Visa",
    NOW,
  );
  assertEquals(e.kind, "txn.synced");
  assertEquals(e.idem, "pocketsmith:123:2026-12-08T10:00:00Z");
  assertEquals(e.occurred_at, "2026-12-08T04:00:00+10:00");
  assertEquals(e.payload, {
    pocketsmith_id: 123, account: "NAB Visa", amount: -12.3, payee: "Woolworths", date: "2026-12-08",
    pending: true, transfer: false, updated_at: "2026-12-08T10:00:00Z", category: "Groceries",
  });
  const bare = toEvent(
    { id: 1, amount: 50, payee: null, original_payee: "PAYROLL", date: "2026-12-01", status: "posted", is_transfer: true, category: null, updated_at: "u" },
    "ubank Save", NOW,
  );
  assertEquals(bare.payload.payee, "PAYROLL");
  assertEquals(bare.payload.pending, false);
  assertEquals(bare.payload.transfer, true);
  assert(!("memo" in bare.payload) && !("category" in bare.payload));
});

Deno.test("accountsSetting fits ops.setting's 500 characters", () => {
  const many = Array.from({ length: 40 }, (_, i) => ({ id: 1000 + i, name: `Account number ${i} with a long name` }));
  const s = accountsSetting(many);
  assert(s.length <= 500);
  assertEquals(JSON.parse(s)[0], 1000);
  assertEquals(accountsSetting([{ id: 7, name: "NAB" }]), '[{"id":7,"name":"NAB"}]');
});

// A fake PocketSmith: records the URLs it was asked for, pages the transactions.
function fakeServer(opts: { status?: number; perAccount: Record<string, unknown[]>; pageSize?: number }) {
  const urls: string[] = [];
  const fetchImpl = ((input: string | URL | Request) => {
    const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    urls.push(url.href);
    const ok = (body: unknown, headers: Record<string, string> = {}) =>
      Promise.resolve(new Response(JSON.stringify(body), { status: 200, headers: { "content-type": "application/json", ...headers } }));
    if (opts.status) return Promise.resolve(new Response(JSON.stringify({ error: "x" }), { status: opts.status }));
    if (url.pathname === "/v2/me") return ok({ id: 42 });
    if (url.pathname === "/v2/users/42/transaction_accounts") {
      return ok(Object.keys(opts.perAccount).map((id) => ({ id: Number(id), name: `Acct ${id}`, type: "bank" })));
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
  const { fetchImpl, urls } = fakeServer({ perAccount: { "1": rows, "2": [tx(9001)] }, pageSize: 200 });
  const batches: Event[][] = [];
  const settings: Record<string, string> = {};
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    lastPull: null,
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
  const first = urls.find((u) => u.includes("/transaction_accounts/1/transactions"))!;
  const q = new URL(first).searchParams;
  assertEquals(q.get("start_date"), "2026-09-10");
  assertEquals(q.get("end_date"), "2026-12-10");
  assertEquals(q.get("per_page"), "500");
  assertEquals(q.get("updated_since"), null);
  assertEquals(urls.filter((u) => u.includes("/transaction_accounts/1/transactions")).length, 3); // three pages
  assertEquals(settings.pocketsmith_last_pull, NOW.toISOString());
  assertEquals(JSON.parse(settings.pocketsmith_accounts), [{ id: 1, name: "Acct 1" }, { id: 2, name: "Acct 2" }]);
  assertEquals(batches[0][0].idem, "pocketsmith:1:2026-12-08T00:00:00Z");
});

Deno.test("pull: a later run asks for updated_since ten minutes before the last pull and collects reasons", async () => {
  const { fetchImpl, urls } = fakeServer({ perAccount: { "1": [tx(1), tx(2)] } });
  const summary = await pull({
    client: makeClient("test-key", fetchImpl),
    lastPull: new Date("2026-12-09T10:00:00Z"),
    now: NOW,
    ingest: (events) => Promise.resolve({ accepted: 0, duplicates: 1, rejected: [{ index: 1, kind: "txn.synced", reason: "payload_does_not_match_schema" }] }),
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

Deno.test("pull: a PocketSmith error carries only its status and writes no setting", async () => {
  const { fetchImpl } = fakeServer({ status: 403, perAccount: {} });
  let wrote = false;
  const err = await assertRejects(
    () => pull({
      client: makeClient("test-key", fetchImpl),
      lastPull: null, now: NOW,
      ingest: () => Promise.resolve({ accepted: 0, duplicates: 0, rejected: [] }),
      writeSetting: () => { wrote = true; return Promise.resolve(); },
    }),
    PocketSmithError,
  );
  assertEquals(err.status, 403);
  assert(!err.message.includes("test-key"));
  assertEquals(wrote, false);
});

Deno.test("pull: the ledger refusing the device is an error, not a silent zero", async () => {
  const { fetchImpl } = fakeServer({ perAccount: { "1": [tx(1)] } });
  await assertRejects(
    () => pull({
      client: makeClient("test-key", fetchImpl),
      lastPull: null, now: NOW,
      ingest: () => Promise.resolve({ error: "unauthorized" }),
      writeSetting: () => Promise.resolve(),
    }),
    Error,
    "ingest: unauthorized",
  );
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
