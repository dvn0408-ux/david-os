// GET  /functions/v1/push-subscribe   -> the public push key for this system
// POST /functions/v1/push-subscribe   -> store this device's push subscription
// Both need the signed-in user's token.

import postgres from "npm:postgres@3.4.7";
import { json, preflight, requireUser } from "../_shared/http.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  const user = await requireUser(req);
  if (!user) return json(401, { error: "unauthorized" });

  if (req.method === "GET") {
    const publicKey = Deno.env.get("VAPID_PUBLIC_KEY");
    if (!publicKey) return json(503, { error: "push_not_configured" });
    return json(200, { publicKey });
  }
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  const body = await req.json().catch(() => null) as
    | { subscription?: { endpoint?: string; keys?: { p256dh?: string; auth?: string } }; ua?: string; installed?: boolean }
    | null;
  const sub = body?.subscription;
  if (!sub?.endpoint || !sub.keys?.p256dh || !sub.keys?.auth) return json(400, { error: "bad_subscription" });
  if (!/^https:\/\//.test(sub.endpoint) || sub.endpoint.length > 2000) return json(400, { error: "bad_endpoint" });

  try {
    await sql`
      insert into ops.push_subscription (user_id, endpoint, p256dh, auth, ua, installed)
      values (${user.id}, ${sub.endpoint}, ${sub.keys.p256dh}, ${sub.keys.auth},
              ${String(body?.ua ?? "").slice(0, 300)}, ${body?.installed ?? null})
      on conflict (endpoint) do update
        set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth,
            ua = excluded.ua, installed = excluded.installed, revoked_at = null, failed_at = null`;
    return json(200, { ok: true });
  } catch (err) {
    console.error(`push-subscribe failed: sqlstate ${(err as { code?: string }).code ?? "unknown"}`);
    return json(500, { error: "server_error" });
  }
});
