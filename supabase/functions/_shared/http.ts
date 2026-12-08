// Shared by the functions the app calls as the signed-in user.
// Logs never carry a body, a token or anything about David's life.

import { createClient, type User } from "npm:@supabase/supabase-js@2";

// The app's origin. The browser sends a preflight before any call that carries
// the sign-in token, and refuses the call unless these headers come back.
const APP_ORIGIN = Deno.env.get("APP_ORIGIN") ?? "https://david-os-five.vercel.app";

const cors: Record<string, string> = {
  "access-control-allow-origin": APP_ORIGIN,
  "access-control-allow-methods": "GET, POST, OPTIONS",
  "access-control-allow-headers": "authorization, content-type",
  "access-control-max-age": "86400",
  vary: "Origin",
};

export function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "content-type": "application/json", "cache-control": "no-store" },
  });
}

// Answer the browser's preflight. Null for every other request.
export function preflight(req: Request): Response | null {
  if (req.method !== "OPTIONS") return null;
  return new Response(null, { status: 204, headers: cors });
}

// The signed-in user, checked against the Auth server. Null if not signed in.
export async function requireUser(req: Request): Promise<User | null> {
  const authorization = req.headers.get("authorization");
  if (!authorization || !/^Bearer\s+\S+$/.test(authorization)) return null;
  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const { data, error } = await supabase.auth.getUser();
  if (error || !data.user) return null;
  return data.user;
}
