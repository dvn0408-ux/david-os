// POST /functions/v1/pull-pocketsmith  {"force": true}?
// Header: x-ops-secret: <ops.setting ops_secret>  (ops.call_function sends it)
//
// Pulls David's bank feed from PocketSmith into the ledger as txn.synced events
// through ledger.ingest, as the device `pocketsmith`. pg_cron calls it every
// three hours through pg_net (ops.call_function); deployed with --no-verify-jwt
// because pg_net sends no sign-in token, so the door is the x-ops-secret check:
// no setting, 503 and nothing runs; wrong or missing header, 401. force sits
// behind the same door. Idempotent: every event carries idem
// pocketsmith:<id>:<updated_at>, so a repeated pull adds nothing. Brief section 9.
//
// The 10-minute gap is a lock row, ops.setting pocketsmith_pull_started, taken in
// one statement before anything is fetched, so overlapping calls cannot all pull.
// With force the lock only refuses a pull started under two minutes ago.
//
// Env: POCKETSMITH_DEVELOPER_KEY (set with scripts/set-secret.sh), SUPABASE_DB_URL (provided).
// Replies: 200 {accounts, fetched, accepted, duplicates, rejected, reasons, mode, cursor, cursor_held, skipped}
//          401 bad or missing x-ops-secret; 405 not POST; 429 a pull started under 10 minutes ago;
//          502 {error:"pocketsmith", status} on any PocketSmith answer that is not 2xx;
//          503 secret setting, key or device missing; 500 database error.
// Settings written: see _shared/pocketsmith.ts, plus pocketsmith_pull_started (the lock)
// and pocketsmith_last_error {at, status | error} (removed again by a pull that succeeds).
// Logs carry only counts and status codes: never a key, a secret, a payee or an amount.

import postgres from "npm:postgres@3.4.7";
import { requireOpsSecret } from "../_shared/ops_secret.ts";
import {
  cursorFrom,
  type Event,
  type IngestResult,
  makeClient,
  parseMap,
  parseRejects,
  parseSkipped,
  PocketSmithError,
  pull,
  seenThrough,
} from "../_shared/pocketsmith.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });

function reply(status: number, body: unknown, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store", ...extra },
  });
}

async function readSetting(key: string): Promise<string | null> {
  const [row] = await sql<{ value: string }[]>`select value from ops.setting where key = ${key}`;
  return row?.value ?? null;
}

async function writeSetting(key: string, value: string): Promise<void> {
  await sql`insert into ops.setting (key, value) values (${key}, ${value})
            on conflict (key) do update set value = excluded.value, updated_at = now()`;
}

// Best effort: a database that is down must not hide the status code we are about to return.
async function noteError(detail: Record<string, unknown>): Promise<void> {
  try {
    await writeSetting("pocketsmith_last_error", JSON.stringify({ at: new Date().toISOString(), ...detail }));
  } catch (err) {
    console.error(`pocketsmith_last_error not written: sqlstate ${(err as { code?: string }).code ?? "unknown"}`);
  }
}

Deno.serve(async (req) => {
  // Server to server: no browser ever calls this, so no CORS. OPTIONS is answered, harmlessly.
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: { allow: "POST, OPTIONS" } });

  try {
    const refused = await requireOpsSecret(req, () => readSetting("ops_secret"));
    if (refused) return refused;
    if (req.method !== "POST") return reply(405, { error: "method_not_allowed" }, { allow: "POST, OPTIONS" });

    const key = Deno.env.get("POCKETSMITH_DEVELOPER_KEY");
    if (!key) return reply(503, { error: "pocketsmith_key_not_configured" });

    const body = (await req.json().catch(() => ({}))) as { force?: unknown } | null;
    const force = body?.force === true;
    const now = new Date();

    const [device] = await sql<{ key_hash: string }[]>`
      select key_hash from ops.device where name = 'pocketsmith' and revoked_at is null`;
    if (!device) return reply(503, { error: "pocketsmith_device_missing" });

    // The lock. The row's updated_at is when the last pull started; the update only
    // happens when that is old enough, and the returned row is the permission to pull.
    const gap = force ? sql`interval '2 minutes'` : sql`interval '10 minutes'`;
    const taken = await sql<{ key: string }[]>`
      insert into ops.setting (key, value) values ('pocketsmith_pull_started', ${now.toISOString()})
      on conflict (key) do update set value = excluded.value, updated_at = now()
      where ops.setting.updated_at < now() - ${gap}
      returning key`;
    if (taken.length === 0) {
      const [lock] = await sql<{ age: number }[]>`
        select extract(epoch from now() - updated_at)::int as age from ops.setting where key = 'pocketsmith_pull_started'`;
      const gapSeconds = force ? 120 : 600;
      const wait = Math.max(1, gapSeconds - (lock?.age ?? 0));
      return reply(429, { error: "pulled_recently", retry_after_seconds: wait }, { "retry-after": String(wait) });
    }

    const lastPull = await readSetting("pocketsmith_last_pull");
    const cursor = cursorFrom(await readSetting("pocketsmith_cursor"), lastPull);

    const summary = await pull({
      client: makeClient(key),
      cursor,
      seenThrough: seenThrough(cursor, lastPull),
      delivery: parseMap(await readSetting("pocketsmith_delivery")),
      rejects: parseRejects(await readSetting("pocketsmith_rejects")),
      skipped: parseSkipped(await readSetting("pocketsmith_skipped")),
      now,
      async ingest(events: Event[]): Promise<IngestResult> {
        const [row] = await sql<{ result: IngestResult }[]>`
          select ledger.ingest(${device.key_hash}, ${sql.json({ events } as never)}::jsonb) as result`;
        return row.result;
      },
      writeSetting,
    });
    await sql`delete from ops.setting where key = 'pocketsmith_last_error'`;

    console.log(
      `pull-pocketsmith ${summary.mode}: accounts ${summary.accounts} fetched ${summary.fetched} accepted ${summary.accepted} duplicates ${summary.duplicates} rejected ${summary.rejected} skipped ${summary.skipped}${summary.cursor_held ? " cursor held" : ""}`,
    );
    return reply(200, summary);
  } catch (err) {
    if (err instanceof PocketSmithError) {
      console.error(`pocketsmith answered ${err.status}`);
      await noteError({ status: err.status });
      return reply(502, { error: "pocketsmith", status: err.status });
    }
    const code = (err as { code?: string }).code ?? "unknown";
    console.error(`pull-pocketsmith failed: sqlstate ${code}`);
    await noteError({ error: "server_error", sqlstate: code });
    return reply(500, { error: "server_error" });
  }
});
