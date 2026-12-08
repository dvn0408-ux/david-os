// POST /functions/v1/ingest
// The only way events enter the ledger from a device. Brief section 7.
//
// Header: Authorization: Bearer <device key>
// Body:   {"events":[{"kind":"alarm.stopped","occurred_at":"2026-12-15T07:31:04+10:00","payload":{}}]}
//         or one event object, or one event object per line (the phone's queue file)
// Reply:  {"accepted":n,"duplicates":n,"rejected":[...],"ids":[...],"show":null}
//         show: what the phone shows the moment the last event lands (ledger.reply),
//         or null. Only a craving under a minute old has one.
//
// Logs never contain a body, a key or anything about David's life: only status codes.

import postgres from "npm:postgres@3.4.7";

const MAX_BYTES = 256 * 1024;

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, {
  prepare: false, // safe behind a transaction pooler
  max: 2,
  idle_timeout: 20,
});

function reply(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

// The reply channel. A failure here never fails the ingest: the line is in.
async function show(ids: unknown): Promise<unknown> {
  if (!Array.isArray(ids) || ids.length === 0) return null;
  const id = ids[ids.length - 1];
  if (typeof id !== "string") return null;
  try {
    const [row] = await sql<{ show: unknown }[]>`select ledger.reply(${id}::uuid) as show`;
    return row?.show ?? null;
  } catch (err) {
    const code = (err as { code?: string }).code ?? "unknown";
    console.error(`reply failed: sqlstate ${code}`);
    return null;
  }
}

export async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return reply(405, { error: "method_not_allowed" });

  const match = (req.headers.get("authorization") ?? "").match(/^Bearer\s+([A-Za-z0-9_\-]{32,200})$/);
  if (!match) return reply(401, { error: "unauthorized" });

  // Read the whole body before answering, so the sender gets the 413 instead of
  // a dropped connection. The runtime caps the request size well below anything harmful.
  const bytes = await req.arrayBuffer();
  if (bytes.byteLength > MAX_BYTES) return reply(413, { error: "body_over_256_kb" });

  // Three shapes are accepted. The batch: {"events":[...]}. One event on its
  // own: {"kind":...}. The phone's queue file as it is: one event per line,
  // blank lines ignored. Joining lines here keeps logic off the phone, where
  // a failed step stops a shortcut without a word.
  const text = new TextDecoder().decode(bytes).trim();
  let body: unknown;
  try {
    body = JSON.parse(text);
    const o = body as Record<string, unknown> | null;
    if (o && typeof o === "object" && !Array.isArray(o) && !("events" in o) && "kind" in o) body = { events: [o] };
  } catch {
    const lines = text.split(/\r?\n/).map((l) => l.trim()).filter((l) => l.length > 0);
    const events = lines.map((l) => {
      try { return JSON.parse(l) as unknown; } catch { return l; } // the ledger rejects a bad line on its own
    });
    if (events.length === 0 || events.every((e) => typeof e === "string")) return reply(400, { error: "body_is_not_json" });
    body = { events };
  }

  const keyHash = await sha256Hex(match[1]);

  try {
    const [row] = await sql`select ledger.ingest(${keyHash}, ${sql.json(body as never)}::jsonb) as result`;
    const result = row.result as Record<string, unknown>;
    if (result.error === "unauthorized") return reply(401, { error: "unauthorized" });
    if (result.error) return reply(400, result);
    return reply(200, { ...result, show: await show(result.ids) });
  } catch (err) {
    const code = (err as { code?: string }).code ?? "unknown";
    console.error(`ingest failed: sqlstate ${code}`);
    return reply(500, { error: "server_error", retry: true });
  }
}

Deno.serve(handle);
