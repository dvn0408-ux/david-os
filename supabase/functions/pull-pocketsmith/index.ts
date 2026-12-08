// POST /functions/v1/pull-pocketsmith  {"force": true}?
// Pulls David's bank feed from PocketSmith into the ledger as txn.synced events
// through ledger.ingest, as the device `pocketsmith`. pg_cron calls it every
// three hours through pg_net (ops.call_function); deployed with --no-verify-jwt.
// Idempotent: every event carries idem pocketsmith:<id>:<updated_at>, so a
// repeated pull adds nothing. Brief section 9.
//
// Env: POCKETSMITH_DEVELOPER_KEY (set with scripts/set-secret.sh), SUPABASE_DB_URL (provided).
// Replies: 200 {accounts, fetched, accepted, duplicates, rejected, reasons, mode}
//          405 not POST; 429 pulled under 10 minutes ago and no force;
//          502 {error:"pocketsmith", status} on any PocketSmith answer that is not 2xx;
//          503 key or device missing; 500 database error.
// Logs carry only counts and status codes: never a key, a payee or an amount.

import postgres from "npm:postgres@3.4.7";
import { type Event, type IngestResult, makeClient, MIN_GAP_MS, PocketSmithError, pull } from "../_shared/pocketsmith.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });

function reply(status: number, body: unknown, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store", ...extra },
  });
}

Deno.serve(async (req) => {
  // Server to server: no browser ever calls this, so no CORS. OPTIONS is answered, harmlessly.
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: { allow: "POST, OPTIONS" } });
  if (req.method !== "POST") return reply(405, { error: "method_not_allowed" }, { allow: "POST, OPTIONS" });

  const key = Deno.env.get("POCKETSMITH_DEVELOPER_KEY");
  if (!key) return reply(503, { error: "pocketsmith_key_not_configured" });

  const body = (await req.json().catch(() => ({}))) as { force?: unknown } | null;
  const force = body?.force === true;
  const now = new Date();

  try {
    const [device] = await sql<{ key_hash: string }[]>`
      select key_hash from ops.device where name = 'pocketsmith' and revoked_at is null`;
    if (!device) return reply(503, { error: "pocketsmith_device_missing" });

    const [last] = await sql<{ value: string }[]>`
      select value from ops.setting where key = 'pocketsmith_last_pull'`;
    const lastPull = last && !Number.isNaN(Date.parse(last.value)) ? new Date(last.value) : null;

    if (lastPull && !force && now.getTime() - lastPull.getTime() < MIN_GAP_MS) {
      const wait = Math.ceil((MIN_GAP_MS - (now.getTime() - lastPull.getTime())) / 1000);
      return reply(429, { error: "pulled_recently", retry_after_seconds: wait }, { "retry-after": String(wait) });
    }

    const summary = await pull({
      client: makeClient(key),
      lastPull,
      now,
      async ingest(events: Event[]): Promise<IngestResult> {
        const [row] = await sql<{ result: IngestResult }[]>`
          select ledger.ingest(${device.key_hash}, ${sql.json({ events } as never)}::jsonb) as result`;
        return row.result;
      },
      async writeSetting(k: string, v: string): Promise<void> {
        await sql`insert into ops.setting (key, value) values (${k}, ${v})
                  on conflict (key) do update set value = excluded.value, updated_at = now()`;
      },
    });

    console.log(`pull-pocketsmith ${summary.mode}: accounts ${summary.accounts} fetched ${summary.fetched} accepted ${summary.accepted} duplicates ${summary.duplicates} rejected ${summary.rejected}`);
    return reply(200, summary);
  } catch (err) {
    if (err instanceof PocketSmithError) {
      console.error(`pocketsmith answered ${err.status}`);
      return reply(502, { error: "pocketsmith", status: err.status });
    }
    const code = (err as { code?: string }).code ?? "unknown";
    console.error(`pull-pocketsmith failed: sqlstate ${code}`);
    return reply(500, { error: "server_error" });
  }
});
