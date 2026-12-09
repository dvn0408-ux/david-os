// One tap on a reward option on Clean: app.pick_reward writes a
// reward.picked line (the latest per rung wins; a swap supersedes the pick
// before it; the current pick tapped again writes nothing). Same origin, so
// the session cookie makes it his. The body is never logged.

import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

const rungs = ["72h", "day30", "day90"];

// The device that wrote the line, from its user agent, as /api/record reads it.
function clientOf(ua: string | null): "iphone" | "mac" | "other" {
  if (!ua) return "other";
  if (/\b(iPhone|iPod)\b/.test(ua)) return "iphone";
  if (/\bMacintosh\b|\bMac OS X\b/.test(ua) && !/\biPad\b/.test(ua)) return "mac";
  return "other";
}

export async function POST(req: Request) {
  const bad = NextResponse.json({ error: "bad_request" }, { status: 400 });
  const body = (await req.json().catch(() => null)) as { rung?: unknown; option?: unknown } | null;
  if (!body || typeof body.rung !== "string" || !rungs.includes(body.rung)) return bad;
  if (typeof body.option !== "string" || !/^[a-z0-9_]{1,40}$/.test(body.option)) return bad;

  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("pick_reward", {
    p_rung: body.rung,
    p_option: body.option,
    p_client: clientOf(req.headers.get("user-agent")),
  });
  if (error) {
    if (error.code === "42501") return NextResponse.json({ error: "not_signed_in" }, { status: 401 });
    return NextResponse.json({ error: "server_error" }, { status: 500 });
  }
  return NextResponse.json(data);
}
