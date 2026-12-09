// deno test supabase/functions/_shared/ops_secret.test.ts
// The door: no setting refuses everything, a wrong or missing header is 401, the
// right header passes, and no log line ever carries a value.

import { assert, assertEquals } from "jsr:@std/assert@1";
import { equal, HEADER, requireOpsSecret } from "./ops_secret.ts";

const SECRET = "s3cr3t-value-that-must-never-be-logged";

function request(header?: string): Request {
  const headers = new Headers();
  if (header !== undefined) headers.set(HEADER, header);
  return new Request("https://example.invalid/functions/v1/rules", { method: "POST", headers });
}

// Captures console output for one call and restores it after.
async function capturing<T>(fn: () => Promise<T>): Promise<{ result: T; lines: string[] }> {
  const lines: string[] = [];
  const original = { error: console.error, warn: console.warn, log: console.log };
  const grab = (...args: unknown[]) => { lines.push(args.map(String).join(" ")); };
  console.error = grab; console.warn = grab; console.log = grab;
  try {
    return { result: await fn(), lines };
  } finally {
    console.error = original.error; console.warn = original.warn; console.log = original.log;
  }
}

Deno.test("no setting refuses everything with 503, even the right-looking header", async () => {
  const { result, lines } = await capturing(() => requireOpsSecret(request(SECRET), () => Promise.resolve(null)));
  assert(result !== null);
  assertEquals(result.status, 503);
  assertEquals(await result.json(), { error: "ops_secret_not_set" });
  assertEquals(lines.length, 1);
  assert(lines[0].includes("ops_secret is not set"));
  assert(!lines.join("\n").includes(SECRET));
});

Deno.test("an empty setting counts as missing", async () => {
  const { result } = await capturing(() => requireOpsSecret(request(SECRET), () => Promise.resolve("  ")));
  assertEquals(result?.status, 503);
});

Deno.test("a missing header is 401 and the log says missing, nothing more", async () => {
  const { result, lines } = await capturing(() => requireOpsSecret(request(), () => Promise.resolve(SECRET)));
  assertEquals(result?.status, 401);
  assertEquals(await result!.json(), { error: "unauthorized" });
  assertEquals(lines, [`refused: ${HEADER} missing`]);
});

Deno.test("a wrong header is 401 and neither value is logged", async () => {
  const { result, lines } = await capturing(() => requireOpsSecret(request("s3cr3t-value-that-must-never-be-logged!"), () => Promise.resolve(SECRET)));
  assertEquals(result?.status, 401);
  assertEquals(lines, [`refused: ${HEADER} wrong`]);
  assert(!lines.join("\n").includes("s3cr3t"));
});

Deno.test("the right header passes without a log line", async () => {
  const { result, lines } = await capturing(() => requireOpsSecret(request(SECRET), () => Promise.resolve(SECRET)));
  assertEquals(result, null);
  assertEquals(lines, []);
});

Deno.test("the setting is read on every call, never cached", async () => {
  let reads = 0;
  const read = () => { reads++; return Promise.resolve(SECRET); };
  await capturing(() => requireOpsSecret(request(SECRET), read));
  await capturing(() => requireOpsSecret(request(SECRET), read));
  assertEquals(reads, 2);
});

Deno.test("equal is exact: a prefix, a different length and the empty string all differ", async () => {
  assert(await equal("abc", "abc"));
  assert(!(await equal("abc", "ab")));
  assert(!(await equal("abc", "abcd")));
  assert(!(await equal("", "a")));
  assert(await equal("", ""));
});
