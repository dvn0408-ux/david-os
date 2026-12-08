// The app's own writes to the ledger: a craving resolved, a clean mark, a
// craving logged from the screen. Same origin, so the session cookie makes it
// his. The shape is checked here before app.record checks it again.
// The payload is never logged.

import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isUuid } from "@/lib/opened";

const needs = ["calm", "escape", "stimulation", "bored", "reward"];
const substances = ["weed", "vape"];

type Body = { kind?: unknown; payload?: unknown; idem?: unknown };

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function isDate(v: unknown): boolean {
  return typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v));
}

// Returns the clean payload, or null when the shape is wrong. Unknown keys are dropped.
function validate(kind: string, p: Record<string, unknown>): Record<string, unknown> | null {
  switch (kind) {
    case "craving.resolved": {
      if (!isUuid(p.craving_id) || typeof p.passed !== "boolean") return null;
      const out: Record<string, unknown> = { craving_id: p.craving_id, passed: p.passed };
      if (p.replacement !== undefined) {
        if (typeof p.replacement !== "string" || p.replacement.length > 100) return null;
        out.replacement = p.replacement;
      }
      if (p.seconds !== undefined) {
        if (typeof p.seconds !== "number" || !Number.isInteger(p.seconds) || p.seconds < 0) return null;
        out.seconds = p.seconds;
      }
      return out;
    }
    case "clean.status": {
      if (typeof p.substance !== "string" || !substances.includes(p.substance) || typeof p.clean !== "boolean") return null;
      const out: Record<string, unknown> = { substance: p.substance, clean: p.clean };
      if (p.date !== undefined) {
        if (!isDate(p.date)) return null;
        out.date = p.date;
      }
      return out;
    }
    case "craving.logged": {
      if (typeof p.need !== "string" || !needs.includes(p.need)) return null;
      if (typeof p.intensity !== "number" || !Number.isInteger(p.intensity) || p.intensity < 1 || p.intensity > 5) return null;
      const out: Record<string, unknown> = { need: p.need, intensity: p.intensity };
      if (p.place !== undefined) {
        if (typeof p.place !== "string" || p.place.length > 100) return null;
        out.place = p.place;
      }
      return out;
    }
    default:
      return null;
  }
}

export async function POST(req: Request) {
  const bad = NextResponse.json({ error: "bad_request" }, { status: 400 });
  const body = (await req.json().catch(() => null)) as Body | null;
  if (!body || typeof body.kind !== "string" || !isRecord(body.payload)) return bad;
  if (body.idem !== undefined && (typeof body.idem !== "string" || body.idem.length === 0 || body.idem.length > 120)) return bad;
  const payload = validate(body.kind, body.payload);
  if (!payload) return bad;

  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("record", {
    p_kind: body.kind,
    p_payload: payload,
    p_idem: (body.idem as string | undefined) ?? null,
  });
  if (error) {
    if (error.code === "42501") return NextResponse.json({ error: "not_signed_in" }, { status: 401 });
    return NextResponse.json({ error: "server_error" }, { status: 500 });
  }
  return NextResponse.json(data);
}
