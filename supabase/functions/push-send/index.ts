// POST /functions/v1/push-send  {"canary": true}
// Sends one alert to every registered device of the signed-in user and records
// each in nudge.sent. Rules call the same path from slice 1 (brief section 11).

import postgres from "npm:postgres@3.4.7";
import webpush from "npm:web-push@3.6.7";
import { json, preflight, requireUser } from "../_shared/http.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });

type Sub = { id: string; endpoint: string; p256dh: string; auth: string };

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const user = await requireUser(req);
  if (!user) return json(401, { error: "unauthorized" });

  const publicKey = Deno.env.get("VAPID_PUBLIC_KEY");
  const privateKey = Deno.env.get("VAPID_PRIVATE_KEY");
  if (!publicKey || !privateKey) return json(503, { error: "push_not_configured" });
  webpush.setVapidDetails(Deno.env.get("VAPID_SUBJECT") ?? "https://david-os-five.vercel.app", publicKey, privateKey);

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
    try {
      await webpush.sendNotification(
        { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        JSON.stringify({ id: row.id, title: message.title, body: message.body, url: message.url }),
        { TTL: 600, urgency: "high" },
      );
      await sql`update nudge.sent set delivered = true where id = ${row.id}`;
      await sql`update ops.push_subscription set last_ok_at = now() where id = ${s.id}`;
      sent++;
    } catch (err) {
      failed++;
      const status = (err as { statusCode?: number }).statusCode;
      const gone = status === 404 || status === 410;
      await sql`update nudge.sent set delivered = false where id = ${row.id}`;
      await sql`update ops.push_subscription
                   set failed_at = now(), revoked_at = case when ${gone} then now() else revoked_at end
                 where id = ${s.id}`;
      console.error(`push failed: status ${status ?? "unknown"}`);
    }
  }
  return json(200, { sent, failed });
});
