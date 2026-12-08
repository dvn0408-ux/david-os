// The service worker calls this when David taps an alert. Same origin, so the
// session cookie comes along and the tap is recorded as him. Law: every nudge
// records served, opened and acted on.

import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function POST(req: Request) {
  const body = (await req.json().catch(() => null)) as { id?: string } | null;
  const id = body?.id;
  if (!id || !/^[0-9a-f-]{36}$/i.test(id)) return NextResponse.json({ error: "bad_id" }, { status: 400 });
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("mark_opened", { p_id: id });
  if (error) return NextResponse.json({ error: "server_error" }, { status: 500 });
  return NextResponse.json({ opened: data === true });
}
