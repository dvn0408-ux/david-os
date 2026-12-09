// The door for the functions pg_cron calls through pg_net (rules, pull-pocketsmith).
// They are deployed with verify_jwt off, because pg_net sends no sign-in token, so
// the gateway lets every request through: this check is what keeps a stranger out.
//
// The caller sends header x-ops-secret. It must equal ops.setting ops_secret, read
// from the database on every request (the database owns the value and sends it from
// ops.call_function; nobody types it or sees it). No setting: nothing runs, 503 and
// a log line, never an open door. Wrong or missing header: 401.
// Logs never carry either value.

export const HEADER = "x-ops-secret";

function refuse(status: number, error: string): Response {
  return new Response(JSON.stringify({ error }), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

// Constant time: both sides are hashed first, so the comparison takes the same
// time whatever the lengths and wherever the first difference is.
export async function equal(a: string, b: string): Promise<boolean> {
  const enc = new TextEncoder();
  const [ha, hb] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(a)),
    crypto.subtle.digest("SHA-256", enc.encode(b)),
  ]);
  const x = new Uint8Array(ha), y = new Uint8Array(hb);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

// The refusal to send, or null when the caller may proceed.
// readSecret returns ops.setting ops_secret, or null when the row is missing.
export async function requireOpsSecret(
  req: Request,
  readSecret: () => Promise<string | null>,
): Promise<Response | null> {
  const expected = await readSecret();
  if (typeof expected !== "string" || expected.trim().length === 0) {
    console.error("ops_secret is not set in ops.setting: refusing every call until it is");
    return refuse(503, "ops_secret_not_set");
  }
  const given = req.headers.get(HEADER);
  if (given === null || !(await equal(given, expected))) {
    console.warn(`refused: ${HEADER} ${given === null ? "missing" : "wrong"}`);
    return refuse(401, "unauthorized");
  }
  return null;
}
