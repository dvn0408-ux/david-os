// The app's own writes to the ledger: a craving resolved, a clean mark, a
// craving logged from the screen, a check-in, a note, a bottle of water, a
// slip, a want, a spend judgement, a plan block. Same origin, so the session
// cookie makes it his. The shape is checked here before app.record checks it
// again against the registered JSON schema; the kinds and limits below mirror
// 20261208083100_event_kinds.sql, 20261209220000_clean_model.sql and
// 20261209240000_clean_headline.sql (slip substance nicotine) and
// 20261209230000_day_layer.sql (cash answers normal and not_normal; the earlier
// answers stay valid for open pages). The payload is never logged.
//
// Every payload also carries "client": iphone, mac or other, read from the
// request's user agent (night rule 16). Only lines written from the iPhone
// count as the phone in hand; the server's schemas accept the key on every
// kind the app writes.

import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isUuid } from "@/lib/opened";
import { isCalendarDay, slipDayMatches } from "@/lib/days";

const needs = ["calm", "escape", "stimulation", "bored", "reward"];
const substances = ["weed", "vape", "both"];
const slipSubstances = ["weed", "nicotine", "vape", "other", "unknown"];
const cashAnswers = ["normal", "not_normal", "food", "gift", "ellie", "other"];
const isoTime = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,6})?)?(Z|[+-]\d{2}:\d{2})$/;

type ClientName = "iphone" | "mac" | "other";

// The device that wrote the line, from its user agent. An installed web app
// on the iPhone reports "iPhone"; Safari on the Mac reports "Macintosh".
function clientOf(ua: string | null): ClientName {
  if (!ua) return "other";
  if (/\b(iPhone|iPod)\b/.test(ua)) return "iphone";
  if (/\bMacintosh\b|\bMac OS X\b/.test(ua) && !/\biPad\b/.test(ua)) return "mac";
  return "other";
}
const feelings = ["bored", "stressed", "flat", "lonely", "anxious", "restless", "wired", "calm", "focused", "good"];
const wantOutcomes = ["bought", "skipped"];

type Body = { kind?: unknown; payload?: unknown; idem?: unknown; occurred_at?: unknown };
type Clean = Record<string, unknown>;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

// A real calendar day. Date.parse rolls 2026-02-30 over to 2 March, so it
// cannot judge one; lib/days.ts rebuilds the day and compares (seventh pass).
function isDate(v: unknown): v is string {
  return isCalendarDay(v);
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
      if (!optText(p, out, "via", 40)) return null;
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
      if (!optText(p, out, "via", 40)) return null;
      // The day a slip lands on: alone when its time is not known (a past day
      // answered "Slipped", "Last night"); beside occurred_at for "Just now".
      if (p.date !== undefined) {
        if (!isDate(p.date)) return null;
        out.date = p.date;
      }
      return out;
    }
    case "slip.corrected": {
      if (!isUuid(p.slip_id)) return null;
      const out: Clean = { slip_id: p.slip_id };
      if (!optText(p, out, "reason", 500)) return null;
      return out;
    }
    case "quit.corrected": {
      // Voids the "Last one done" line it names (eighth pass).
      if (!isUuid(p.quit_id)) return null;
      const out: Clean = { quit_id: p.quit_id };
      if (!optText(p, out, "reason", 500)) return null;
      return out;
    }
    case "quit.started": {
      // The last use, a time with its offset, never in the future.
      if (typeof p.last_use_at !== "string" || !isoTime.test(p.last_use_at)) return null;
      const t = Date.parse(p.last_use_at);
      if (Number.isNaN(t) || t > Date.now() + 5 * 60_000) return null;
      return { last_use_at: p.last_use_at };
    }
    case "cash.explained": {
      if (!isUuid(p.txn_event_id) || typeof p.answer !== "string" || !cashAnswers.includes(p.answer)) return null;
      return { txn_event_id: p.txn_event_id, answer: p.answer };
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
  const valid = validate(body.kind, body.payload);
  if (!valid) return bad;
  // A slip sent with its own time ("Just now", "Pick the time") is marked
  // time_known, so a date beside it never makes it a day-only slip; the date
  // must be the 4am day of that time (finding 4).
  if (body.kind === "slip.logged" && occurredAt) {
    if (!slipDayMatches(valid.date as string | undefined, Date.parse(occurredAt))) return bad;
    valid.time_known = true;
  }
  const payload: Clean = { ...valid, client: clientOf(req.headers.get("user-agent")) };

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
