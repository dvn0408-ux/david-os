// The app's own writes to the ledger: a craving resolved, a clean mark, a
// craving logged from the screen, a check-in, a note, a bottle of water, a
// slip, a want, a spend judgement, a plan block. Same origin, so the session
// cookie makes it his. The shape is checked here before app.record checks it
// again against the registered JSON schema; the kinds and limits below mirror
// 20261208083100_event_kinds.sql. The payload is never logged.

import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isUuid } from "@/lib/opened";

const needs = ["calm", "escape", "stimulation", "bored", "reward"];
const substances = ["weed", "vape"];
const slipSubstances = ["weed", "vape", "other"];
const feelings = ["bored", "stressed", "flat", "lonely", "anxious", "restless", "wired", "calm", "focused", "good"];
const wantOutcomes = ["bought", "skipped"];

type Body = { kind?: unknown; payload?: unknown; idem?: unknown; occurred_at?: unknown };
type Clean = Record<string, unknown>;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function isDate(v: unknown): v is string {
  return typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v));
}

function isText(v: unknown, max: number, min = 0): v is string {
  return typeof v === "string" && v.length >= min && v.length <= max;
}

function isInt(v: unknown, min: number, max: number): v is number {
  return typeof v === "number" && Number.isInteger(v) && v >= min && v <= max;
}

function isNum(v: unknown, min: number, max: number): v is number {
  return typeof v === "number" && Number.isFinite(v) && v >= min && v <= max;
}

// Copies an optional text key when present and within its limit; false when present and wrong.
function optText(p: Clean, out: Clean, key: string, max: number): boolean {
  if (p[key] === undefined) return true;
  if (!isText(p[key], max)) return false;
  out[key] = p[key];
  return true;
}

// Returns the clean payload, or null when the shape is wrong. Unknown keys are dropped.
function validate(kind: string, p: Clean): Clean | null {
  switch (kind) {
    case "craving.resolved": {
      if (!isUuid(p.craving_id) || typeof p.passed !== "boolean") return null;
      const out: Clean = { craving_id: p.craving_id, passed: p.passed };
      if (!optText(p, out, "replacement", 100)) return null;
      if (p.seconds !== undefined) {
        if (!isInt(p.seconds, 0, Number.MAX_SAFE_INTEGER)) return null;
        out.seconds = p.seconds;
      }
      return out;
    }
    case "clean.status": {
      if (typeof p.substance !== "string" || !substances.includes(p.substance) || typeof p.clean !== "boolean") return null;
      const out: Clean = { substance: p.substance, clean: p.clean };
      if (p.date !== undefined) {
        if (!isDate(p.date)) return null;
        out.date = p.date;
      }
      return out;
    }
    case "craving.logged": {
      if (typeof p.need !== "string" || !needs.includes(p.need)) return null;
      if (!isInt(p.intensity, 1, 5)) return null;
      const out: Clean = { need: p.need, intensity: p.intensity };
      if (!optText(p, out, "place", 60)) return null;
      return out;
    }
    case "slip.logged": {
      if (typeof p.substance !== "string" || !slipSubstances.includes(p.substance)) return null;
      const out: Clean = { substance: p.substance };
      if (!optText(p, out, "what", 2000)) return null;
      if (!optText(p, out, "need", 100)) return null;
      if (!optText(p, out, "next_time", 500)) return null;
      return out;
    }
    case "checkin.morning": {
      if (!isInt(p.energy, 1, 5)) return null;
      const out: Clean = { energy: p.energy };
      if (p.feeling !== undefined) {
        if (typeof p.feeling !== "string" || !feelings.includes(p.feeling)) return null;
        out.feeling = p.feeling;
      }
      if (!optText(p, out, "text", 10000)) return null;
      return out;
    }
    case "checkin.evening": {
      const out: Clean = {};
      if (!optText(p, out, "text", 10000)) return null;
      if (p.gratitude !== undefined) {
        if (!Array.isArray(p.gratitude) || p.gratitude.length > 10 || !p.gratitude.every((g) => isText(g, 500))) return null;
        out.gratitude = p.gratitude;
      }
      return out;
    }
    case "note.captured": {
      if (!isText(p.text, 10000, 1)) return null;
      const out: Clean = { text: p.text };
      if (!optText(p, out, "via", 40)) return null;
      return out;
    }
    case "water.logged": {
      const out: Clean = {};
      if (p.bottles !== undefined) {
        if (!isInt(p.bottles, 1, 5)) return null;
        out.bottles = p.bottles;
      }
      return out;
    }
    case "want.logged": {
      if (!isText(p.item, 200, 1)) return null;
      const out: Clean = { item: p.item };
      if (p.amount !== undefined) {
        if (!isNum(p.amount, 0, Number.MAX_SAFE_INTEGER)) return null;
        out.amount = p.amount;
      }
      return out;
    }
    case "want.resolved": {
      if (!isUuid(p.want_id) || typeof p.outcome !== "string" || !wantOutcomes.includes(p.outcome)) return null;
      return { want_id: p.want_id, outcome: p.outcome };
    }
    case "spend.judgement": {
      if (!isText(p.txn_id, 100, 1) || typeof p.worth_it !== "boolean") return null;
      return { txn_id: p.txn_id, worth_it: p.worth_it };
    }
    case "plan.block_done":
    case "plan.block_skipped": {
      if (!isText(p.block_id, 100, 1)) return null;
      const out: Clean = { block_id: p.block_id };
      if (!optText(p, out, "reason", 500)) return null;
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
  // An optional true time, for a mark that names an earlier moment. Never in the future by more than a minute.
  let occurredAt: string | null = null;
  if (body.occurred_at !== undefined) {
    if (typeof body.occurred_at !== "string") return bad;
    const t = Date.parse(body.occurred_at);
    if (Number.isNaN(t) || t > Date.now() + 60_000) return bad;
    occurredAt = new Date(t).toISOString();
  }
  const payload = validate(body.kind, body.payload);
  if (!payload) return bad;

  const supabase = await createClient();
  const args: Record<string, unknown> = {
    p_kind: body.kind,
    p_payload: payload,
    p_idem: (body.idem as string | undefined) ?? null,
  };
  if (occurredAt) args.p_occurred_at = occurredAt;
  const { data, error } = await supabase.schema("app").rpc("record", args);
  if (error) {
    if (error.code === "42501") return NextResponse.json({ error: "not_signed_in" }, { status: 401 });
    return NextResponse.json({ error: "server_error" }, { status: 500 });
  }
  return NextResponse.json(data);
}
