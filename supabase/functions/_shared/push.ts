// Web push, shared by push-send (the canary) and rules (the tick). One queued
// nudge.sent row goes to one device and the outcome is written back.
// Logs carry only status codes, never a title or a body.

import type { Sql } from "npm:postgres@3.4.7";
import webpush from "npm:web-push@3.6.7";

export type Target = { endpoint: string; p256dh: string; auth: string };
export type Queued = { id: string; title: string; body: string; url: string; subscription_id: string };
export type Options = { ttl: number; urgency: "very-low" | "low" | "normal" | "high" };

let configured = false;

// Configures VAPID from the environment once. False when the keys are missing.
export function pushConfigured(): boolean {
  if (configured) return true;
  const publicKey = Deno.env.get("VAPID_PUBLIC_KEY");
  const privateKey = Deno.env.get("VAPID_PRIVATE_KEY");
  if (!publicKey || !privateKey) return false;
  webpush.setVapidDetails(Deno.env.get("VAPID_SUBJECT") ?? "https://david-os-five.vercel.app", publicKey, privateKey);
  configured = true;
  return true;
}

// Sends one row to one subscription and records the result. True when delivered.
// A push service answering 404 or 410 means the subscription is gone: revoke it.
export async function sendOne(sql: Sql, row: Queued, target: Target, options: Options): Promise<boolean> {
  try {
    await webpush.sendNotification(
      { endpoint: target.endpoint, keys: { p256dh: target.p256dh, auth: target.auth } },
      JSON.stringify({ id: row.id, title: row.title, body: row.body, url: row.url }),
      { TTL: options.ttl, urgency: options.urgency },
    );
    await sql`update nudge.sent set delivered = true, attempted_at = now() where id = ${row.id}`;
    await sql`update ops.push_subscription set last_ok_at = now() where id = ${row.subscription_id}`;
    return true;
  } catch (err) {
    const status = (err as { statusCode?: number }).statusCode;
    const gone = status === 404 || status === 410;
    console.error(`push failed: status ${status ?? "unknown"}`);
    // Bookkeeping is best effort: a database hiccup must not hide the push outcome.
    try {
      await sql`update nudge.sent set delivered = false, attempted_at = now() where id = ${row.id}`;
      await sql`update ops.push_subscription
                   set failed_at = now(), revoked_at = case when ${gone} then now() else revoked_at end
                 where id = ${row.subscription_id}`;
    } catch (e) {
      console.error(`push bookkeeping failed: sqlstate ${(e as { code?: string }).code ?? "unknown"}`);
    }
    return false;
  }
}
