// POST /functions/v1/rules  {"source":"cron"}
// Header: x-ops-secret: <ops.setting ops_secret>  (ops.call_function sends it)
//
// Runs nudge.tick() and sends what it queued. pg_cron calls it every minute
// through pg_net; it is deployed with --no-verify-jwt because pg_net sends no
// sign-in token, so the door is the x-ops-secret check: no setting, 503 and
// nothing runs; wrong or missing header, 401. Brief section 11.
//
// Logs carry only counts and status codes.

import postgres from "npm:postgres@3.4.7";
import { requireOpsSecret } from "../_shared/ops_secret.ts";
import { pushConfigured, sendOne, type Options } from "../_shared/push.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });

type Claimed = {
  id: string;
  rule_key: string;
  title: string;
  body: string;
  url: string;
  subscription_id: string;
  endpoint: string | null;
  p256dh: string | null;
  auth: string | null;
  revoked_at: string | null;
};

function reply(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

async function readSetting(key: string): Promise<string | null> {
  const [row] = await sql<{ value: string }[]>`select value from ops.setting where key = ${key}`;
  return row?.value ?? null;
}

// A craving follow-up is worthless after ten minutes; the dock alert after twenty.
function options(ruleKey: string): Options {
  if (ruleKey === "N6") return { ttl: 600, urgency: "high" };
  if (ruleKey === "N1") return { ttl: 1200, urgency: "high" };
  return { ttl: 600, urgency: "normal" };
}

Deno.serve(async (req) => {
  try {
    const refused = await requireOpsSecret(req, () => readSetting("ops_secret"));
    if (refused) return refused;
    if (req.method !== "POST") return reply(405, { error: "method_not_allowed" });

    const [{ t }] = await sql<{ t: unknown }[]>`select nudge.tick() as t`;
    if (!pushConfigured()) return reply(503, { error: "push_not_configured", tick: t });

    // Claim and read in one statement, so two overlapping ticks never send one row twice.
    const rows = await sql<Claimed[]>`
      with claimed as (
        update nudge.sent set attempted_at = now()
         where attempted_at is null and subscription_id is not null
           and sent_at > now() - interval '20 minutes'
        returning id, rule_key, title, body, url, subscription_id
      )
      select c.id, c.rule_key, c.title, c.body, c.url, c.subscription_id,
             s.endpoint, s.p256dh, s.auth, s.revoked_at
        from claimed c
        left join ops.push_subscription s on s.id = c.subscription_id`;

    let sent = 0, failed = 0;
    for (const r of rows) {
      if (r.endpoint === null || r.p256dh === null || r.auth === null || r.revoked_at !== null) {
        await sql`update nudge.sent set delivered = false where id = ${r.id}`;
        failed++;
        continue;
      }
      // One bad row never abandons the rest of the batch.
      let ok = false;
      try {
        ok = await sendOne(sql, r, { endpoint: r.endpoint, p256dh: r.p256dh, auth: r.auth }, options(r.rule_key));
      } catch (err) {
        console.error(`send failed: sqlstate ${(err as { code?: string }).code ?? "unknown"}`);
      }
      if (ok) sent++; else failed++;
    }
    return reply(200, { tick: t, sent, failed });
  } catch (err) {
    const code = (err as { code?: string }).code ?? "unknown";
    console.error(`rules failed: sqlstate ${code}`);
    return reply(500, { error: "server_error" });
  }
});
