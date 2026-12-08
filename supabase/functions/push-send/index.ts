// POST /functions/v1/push-send  {"canary": true}
// Sends one alert to every registered device of the signed-in user and records
// each in nudge.sent. Rules send through the same helper (brief section 11).

import postgres from "npm:postgres@3.4.7";
import { json, preflight, requireUser } from "../_shared/http.ts";
import { pushConfigured, sendOne } from "../_shared/push.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });

type Sub = { id: string; endpoint: string; p256dh: string; auth: string };

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const user = await requireUser(req);
  if (!user) return json(401, { error: "unauthorized" });
  if (!pushConfigured()) return json(503, { error: "push_not_configured" });

  const body = await req.json().catch(() => ({})) as { canary?: boolean };
  if (!body.canary) return json(400, { error: "only_canary_for_now" });

  const message = {
    rule_key: "canary",
    title: "David OS is connected",
    body: "This alert came through the real path. Tap it to open Today.",
    url: "/setup",
  };

  const subs = await sql<Sub[]>`
    select id, endpoint, p256dh, auth from ops.push_subscription
     where user_id = ${user.id} and revoked_at is null order by created_at`;

  let sent = 0, failed = 0;
  for (const s of subs) {
    const [row] = await sql<{ id: string }[]>`
      insert into nudge.sent (rule_key, title, body, url, subscription_id)
      values (${message.rule_key}, ${message.title}, ${message.body}, ${message.url}, ${s.id}) returning id`;
    const ok = await sendOne(
      sql,
      { id: row.id, title: message.title, body: message.body, url: message.url, subscription_id: s.id },
      s,
      { ttl: 600, urgency: "high" },
    );
    if (ok) sent++; else failed++;
  }
  return json(200, { sent, failed });
});
