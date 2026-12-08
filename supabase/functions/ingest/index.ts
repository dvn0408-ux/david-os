// POST /functions/v1/ingest
// The only way events enter the ledger from a device. Brief section 7.
//
// Header: Authorization: Bearer <device key>
// Body:   {"events":[{"kind":"alarm.stopped","occurred_at":"2026-12-15T07:31:04+10:00","payload":{}}]}
// Reply:  {"accepted":n,"duplicates":n,"rejected":[...],"ids":[...],"show":null}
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

export async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return reply(405, { error: "method_not_allowed" });

  const match = (req.headers.get("authorization") ?? "").match(/^Bearer\s+([A-Za-z0-9_\-]{32,200})$/);
  if (!match) return reply(401, { error: "unauthorized" });

  // Read the whole body before answering, so the sender gets the 413 instead of
  // a dropped connection. The runtime caps the request size well below anything harmful.
  const bytes = await req.arrayBuffer();
  if (bytes.byteLength > MAX_BYTES) return reply(413, { error: "body_over_256_kb" });

  let body: unknown;
  try {
    body = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return reply(400, { error: "body_is_not_json" });
  }

  const keyHash = await sha256Hex(match[1]);

  try {
    const [row] = await sql`select ledger.ingest(${keyHash}, ${sql.json(body as never)}::jsonb) as result`;
    const result = row.result as Record<string, unknown>;
    if (result.error === "unauthorized") return reply(401, { error: "unauthorized" });
    if (result.error) return reply(400, result);
    // The reply channel ("show") is computed from slice 1 onwards.
    return reply(200, { ...result, show: null });
  } catch (err) {
    const code = (err as { code?: string }).code ?? "unknown";
    console.error(`ingest failed: sqlstate ${code}`);
    return reply(500, { error: "server_error", retry: true });
  }
}

Deno.serve(handle);
