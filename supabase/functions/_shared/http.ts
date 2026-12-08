// Shared by the functions the app calls as the signed-in user.
// Logs never carry a body, a token or anything about David's life.

import { createClient, type User } from "npm:@supabase/supabase-js@2";

export function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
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
