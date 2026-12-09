"use client";

// The taps on the Clean screen. Each one is a self-reported ledger line
// written through /api/record with an idem key, so a double tap counts once.
// Forms: the craving (?log=1), the slip protocol (?slip=1, with ?date= for a
// past day), "Last one done" (the quit start), the answer to an unanswered
// day, the correction of a slip, and a cash question's one-tap answers.

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { Button, Notice } from "@/components/ui";
import { Tier } from "@/components/Tier";
import { brisbaneLocal, countsFor, dayWords, lastNightDay, slipDate, slipDefault, type SlipWhen } from "@/lib/days";

export type Craving = {
  id: string;
  occurred_at: string;
  need: string;
  intensity: number;
  passed: boolean | null;
  replacement: string | null;
  /** Logged before Day 1: kept, out of the record. */
  pre_quit?: boolean;
};

export type Mark = boolean | null;

type Reply = { accepted?: number; duplicates?: number; rejected?: { reason?: string }[] };

export const needs = ["calm", "escape", "stimulation", "bored", "reward"] as const;
const replacements = ["walk", "music", "shower", "breathing", "book", "gym", "build", "other"];

async function record(kind: string, payload: Record<string, unknown>, idem: string, occurredAt?: string): Promise<string | null> {
  try {
    const res = await fetch("/api/record", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(occurredAt ? { kind, payload, idem, occurred_at: occurredAt } : { kind, payload, idem }),
    });
    if (res.status === 401 || res.redirected) return "Signed out. Reload and sign in again.";
    if (res.status === 400) return "The app's record route refused the shape. Nothing was written.";
    if (!res.ok) return "The ledger did not take it. Try again.";
    const body = (await res.json().catch(() => ({}))) as Reply;
    if (body.rejected && body.rejected.length > 0) return `Rejected: ${body.rejected[0].reason ?? "bad shape"}.`;
    if (body.accepted === 0) return "The ledger already holds this answer. Nothing changed.";
    return null;
  } catch {
    return "No connection. Try again when you are back online.";
  }
}

// Brisbane is UTC+10 all year: a datetime-local value is Brisbane wall time.
// The day logic (the 4am rule, "last night" between midnight and 4am, the
// words for a day) lives in lib/days.ts, with its tests.
function brisbaneNowLocal(): string {
  return brisbaneLocal(Date.now());
}
function localToIso(local: string): string {
  return `${local}:00+10:00`;
}
function capital(s: string): string {
  return s.charAt(0).toUpperCase() + s.slice(1);
}

function clock(iso: string): string {
  return new Date(iso)
    .toLocaleTimeString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", minute: "2-digit" })
    .replace(/\s/g, "")
    .toLowerCase();
}

/* ------------------------------------------------------------ Chip */

function Chip({ on, onClick, children }: { on: boolean; onClick: () => void; children: React.ReactNode }) {
  return (
    <button
      type="button"
      aria-pressed={on}
      onClick={onClick}
      className={`min-h-11 rounded-full border px-4 text-[15px] ${on ? "border-accent bg-accent text-accent-ink" : "border-line bg-background text-ink"}`}
    >
      {children}
    </button>
  );
}

/* ---------------------------------------------------------- Craving */

export function CravingCard({ craving, time }: { craving: Craving & { resolved_at: string | null }; time: string }) {
  const router = useRouter();
  const [replacement, setReplacement] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function resolve(passed: boolean) {
    setBusy(true);
    setFault(null);
    const seconds = Math.max(0, Math.floor((Date.now() - new Date(craving.occurred_at).getTime()) / 1000));
    const payload: Record<string, unknown> = { craving_id: craving.id, passed, seconds };
    if (replacement) payload.replacement = replacement;
    const err = await record("craving.resolved", payload, `resolve-${craving.id}`);
    setBusy(false);
    if (err) setFault(err);
    else router.refresh();
  }

  const resolved = craving.passed !== null;

  return (
    <section id="craving" className="mt-6 border-t-2 border-ink pt-3">
      <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">Craving · {time}</p>
      <h2 className="display mt-2 text-[1.5rem] font-semibold leading-tight">
        {craving.need}, {craving.intensity} of 5 <Tier tier="self_reported" />
      </h2>
      {resolved && (
        <p className={`mt-2 text-[17px] ${craving.passed ? "text-ok" : "text-bad"}`}>
          {craving.passed ? "It passed" : "It did not pass"}
          {craving.resolved_at && <span className="text-muted"> · {clock(craving.resolved_at)}</span>}
          {craving.replacement && <span className="text-muted"> · {craving.replacement}</span>}
        </p>
      )}
      {!resolved && (
        <>
          <p className="mt-2 text-[17px]">Did it pass?</p>
          <p className="mt-3 text-[14px] text-muted">What you did instead, if anything:</p>
          <div className="mt-2 flex flex-wrap gap-2">
            {replacements.map((r) => (
              <Chip key={r} on={replacement === r} onClick={() => setReplacement(replacement === r ? null : r)}>
                {r}
              </Chip>
            ))}
          </div>
          <div className="mt-4 grid grid-cols-2 gap-3">
            <Button onClick={() => resolve(true)} disabled={busy}>
              {busy ? "Saving…" : "It passed"}
            </Button>
            <Button kind="secondary" onClick={() => resolve(false)} disabled={busy}>
              It didn&apos;t
            </Button>
          </div>
        </>
      )}
      {fault && <Notice kind="bad">{fault}</Notice>}
    </section>
  );
}

/* ----------------------------------------------------- Craving form */

// ?log=1: the same two answers the Action Button asks, from the screen. The
// server's N6 follow-up fires 10 minutes later as it does for the phone.
export function CravingForm() {
  const router = useRouter();
  const [need, setNeed] = useState<(typeof needs)[number] | null>(null);
  const [intensity, setIntensity] = useState<number | null>(null);
  const [idem] = useState(() => `craving-app-${crypto.randomUUID()}`);
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function save() {
    if (!need || !intensity) return;
    setBusy(true);
    setFault(null);
    const err = await record("craving.logged", { need, intensity }, idem);
    setBusy(false);
    if (err) {
      setFault(err);
      return;
    }
    router.replace("/clean");
    router.refresh();
  }

  return (
    <section className="mt-6 border-t-2 border-ink pt-3">
      <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">Craving now</p>
      <h2 className="display mt-2 text-[1.5rem] font-semibold leading-tight">What do you need?</h2>
      <div className="mt-3 flex flex-wrap gap-2">
        {needs.map((n) => (
          <Chip key={n} on={need === n} onClick={() => setNeed(n)}>
            {n}
          </Chip>
        ))}
      </div>
      <p className="mt-5 text-[17px]">How strong, 1 to 5?</p>
      <div className="mt-2 grid grid-cols-5 gap-2">
        {[1, 2, 3, 4, 5].map((i) => (
          <button
            key={i}
            type="button"
            aria-pressed={intensity === i}
            onClick={() => setIntensity(i)}
            className={`min-h-12 rounded-xl border text-[17px] font-semibold tabular-nums ${
              intensity === i ? "border-accent bg-accent text-accent-ink" : "border-line bg-background text-ink"
            }`}
          >
            {i}
          </button>
        ))}
      </div>
      <p className="mt-3 text-[14px] leading-snug text-muted">
        Logged as self-reported. A 10-minute alert follows and asks whether it passed.
      </p>
      <div className="mt-4 grid grid-cols-[1fr_auto] gap-3">
        <Button onClick={save} disabled={busy || !need || !intensity}>
          {busy ? "Saving…" : "Log the craving"}
        </Button>
        <Button kind="quiet" onClick={() => router.replace("/clean")}>
          Not now
        </Button>
      </div>
      {fault && <Notice kind="bad">{fault}</Notice>}
    </section>
  );
}

/* --------------------------------------------------------- Slip form */

// Any weed in any form and any nicotine in any form is a slip (9 Dec).
const substances = [
  { key: "weed", word: "Weed" },
  { key: "vape", word: "Nicotine" },
] as const;

// ?slip=1: the slip protocol. One slip is data. It lands on the day its own
// time falls in (4am to 4am), not the day it is tapped. The default: before
// 4am "Just now" (the night it happened in), 4am to noon "Last night", then
// "Just now"; or a picked time, or a named day (?date=) when the time is not
// known. Between midnight and 4am "Last night" is the night still running
// (today's 4am day), never the night before it. The line under the chips
// names the day in plain words. Only slip.logged is written: a later clean
// tap never erases it.
export function SlipForm({ dayKey, initialSubstance, day }: { dayKey: string; initialSubstance?: string; day?: string }) {
  const router = useRouter();
  const [substance, setSubstance] = useState<"weed" | "vape" | null>(
    initialSubstance === "weed" || initialSubstance === "vape" ? initialSubstance : null,
  );
  const [openedAt] = useState(() => Date.now());
  const [when, setWhen] = useState<SlipWhen>(slipDefault(openedAt, day));
  const [picked, setPicked] = useState(brisbaneNowLocal());
  const [what, setWhat] = useState("");
  const [need, setNeed] = useState<string>("");
  const [nextTime, setNextTime] = useState("");
  const [idem] = useState(() => `slip-app-${crypto.randomUUID()}`);
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function save() {
    if (!substance) return;
    setBusy(true);
    setFault(null);
    const payload: Record<string, unknown> = { substance };
    let at: string | undefined;
    // The day is the one the form showed when it opened, for "Just now" too.
    const date = slipDate(when, dayKey, openedAt, day);
    if (date) payload.date = date;
    if (when === "pick") at = localToIso(picked);
    if (what.trim()) payload.what = what.trim().slice(0, 2000);
    if (need.trim()) payload.need = need.trim().slice(0, 100);
    if (nextTime.trim()) payload.next_time = nextTime.trim().slice(0, 500);
    payload.via = "clean";
    const err = await record("slip.logged", payload, idem, at);
    setBusy(false);
    if (err) {
      setFault(err);
      return;
    }
    router.replace("/clean");
    router.refresh();
  }

  const field = "mt-1 w-full rounded-xl border border-line bg-surface p-3 text-[17px] leading-snug text-ink outline-none focus:border-accent";

  return (
    <section className="mt-6 border-t-2 border-ink pt-3">
      <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">Slip</p>
      <h2 className="display mt-2 text-[1.5rem] font-semibold leading-tight">One slip is data.</h2>
      <p className="mt-1 text-[15px] leading-snug text-muted">
        Write it down while it is fresh. The day count restarts at 1 tomorrow; the longest run, the confirmed days and every craving beaten stay.
      </p>

      <p className="mt-4 text-[17px]">What</p>
      <div className="mt-2 flex flex-wrap gap-2">
        {substances.map((x) => (
          <Chip key={x.key} on={substance === x.key} onClick={() => setSubstance(x.key)}>
            {x.word}
          </Chip>
        ))}
      </div>

      <p className="mt-4 text-[17px]">When</p>
      <div className="mt-2 flex flex-wrap gap-2">
        {day && (
          <Chip on={when === "day"} onClick={() => setWhen("day")}>
            {capital(dayWords(day, dayKey, openedAt))}, time unknown
          </Chip>
        )}
        <Chip on={when === "now"} onClick={() => setWhen("now")}>
          Just now
        </Chip>
        <Chip on={when === "last_night"} onClick={() => setWhen("last_night")}>
          {lastNightDay(dayKey, openedAt) === dayKey ? "Earlier tonight" : "Last night"}
        </Chip>
        <Chip on={when === "pick"} onClick={() => setWhen("pick")}>
          Pick the time
        </Chip>
      </div>
      {when === "pick" && (
        <input
          type="datetime-local"
          value={picked}
          max={brisbaneNowLocal()}
          onChange={(e) => setPicked(e.target.value)}
          className={field}
          aria-label="When it happened, Brisbane time"
        />
      )}
      <p className="mt-2 text-[14px] leading-snug text-muted">{countsFor(when, dayKey, openedAt, day)}</p>

      <label className="mt-4 block text-[17px]">
        What happened
        <textarea value={what} onChange={(e) => setWhat(e.target.value)} rows={3} maxLength={2000} className={field} placeholder="Where you were, who was there, what came first" />
      </label>

      <p className="mt-4 text-[17px]">What you needed</p>
      <div className="mt-2 flex flex-wrap gap-2">
        {needs.map((n) => (
          <Chip key={n} on={need === n} onClick={() => setNeed(need === n ? "" : n)}>
            {n}
          </Chip>
        ))}
      </div>

      <label className="mt-4 block text-[17px]">
        Next time
        <textarea value={nextTime} onChange={(e) => setNextTime(e.target.value)} rows={2} maxLength={500} className={field} placeholder="The one move that would have changed it" />
      </label>

      <div className="mt-4 grid grid-cols-[1fr_auto] gap-3">
        <Button onClick={save} disabled={busy || !substance || (when === "pick" && !picked)}>
          {busy ? "Saving…" : "Log the slip"}
        </Button>
        <Button kind="quiet" onClick={() => router.replace("/clean")}>
          Not now
        </Button>
      </div>
      {fault && <Notice kind="bad">{fault}</Notice>}
    </section>
  );
}

/* ---------------------------------------------------- Slip correction */

export type SlipLine = { id: string; kind: string; at: string; day: string; substance: string | null };

// A slip is undone only by a line that names it (slip.corrected). Two taps:
// "That was wrong", then "Yes, undo it".
export function SlipRow({ slip, dayKey }: { slip: SlipLine; dayKey: string }) {
  const router = useRouter();
  const [now] = useState(() => Date.now());
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function undo() {
    setBusy(true);
    setFault(null);
    const err = await record("slip.corrected", { slip_id: slip.id, reason: "That was wrong" }, `correct-${slip.id}`);
    setBusy(false);
    if (err) setFault(err);
    else router.refresh();
  }

  // A later "Last one done" names a use day: shown with the slips, changed by a new last use or voided
  // with "That was wrong" under the quit line (#quit).
  const lastUse = slip.kind === "quit.started";
  const what = lastUse ? "Last use" : slip.substance === "weed" ? "Weed" : slip.substance === "vape" ? "Nicotine" : "Slip";
  return (
    <li className="row flex min-h-14 items-center gap-3 py-3">
      <span aria-hidden className="h-2 w-2 shrink-0 rounded-full bg-bad" />
      <span className="min-w-0 flex-1">
        <span className="block text-[17px] leading-snug text-ink">
          {what} · {capital(dayWords(slip.day, dayKey, now))}
        </span>
        <span className="mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug text-muted">
          <span>logged {clock(slip.at)}</span>
          <Tier tier="self_reported" />
        </span>
        {fault && <span className="mt-1 block text-[14px] text-bad">{fault}</span>}
      </span>
      {lastUse ? (
        <a href="#quit" className="min-h-11 shrink-0 py-2.5 text-[14px] text-muted underline-offset-4 hover:underline">
          Change the last use
        </a>
      ) : confirming ? (
        <span className="flex shrink-0 flex-col items-end gap-1">
          <button type="button" onClick={undo} disabled={busy} className="min-h-11 rounded-xl border border-ink px-4 text-[15px] font-semibold text-ink disabled:opacity-50">
            {busy ? "Saving…" : "Yes, undo it"}
          </button>
          <button type="button" onClick={() => setConfirming(false)} className="min-h-8 text-[14px] text-muted">
            Keep it
          </button>
        </span>
      ) : (
        <button type="button" onClick={() => setConfirming(true)} className="min-h-11 shrink-0 text-[14px] text-muted underline-offset-4 hover:underline">
          That was wrong
        </button>
      )}
    </li>
  );
}

/* --------------------------------------------------- Unanswered days */

// A day that ended with no answer. One tap: Clean (one line for weed and
// nicotine, written after the day ended, so it confirms it) or Slipped (the
// slip form for that day). Unanswered holds the count; it never resets it.
export function AskRow({ day, dayKey }: { day: string; dayKey: string }) {
  const router = useRouter();
  const [now] = useState(() => Date.now());
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function clean() {
    setBusy(true);
    setFault(null);
    const err = await record("clean.status", { substance: "both", clean: true, date: day, via: "clean" }, `confirm-${day}`);
    setBusy(false);
    if (err) setFault(err);
    else router.refresh();
  }

  return (
    <li className="row flex min-h-14 items-center gap-3 py-3">
      <span aria-hidden className="h-2 w-2 shrink-0 rounded-full bg-warn" />
      <span className="min-w-0 flex-1">
        <span className="block text-[17px] leading-snug text-ink">{capital(dayWords(day, dayKey, now))}: clean?</span>
        <span className="mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug text-muted">
          <span>Not answered: holds the count</span>
          <Tier tier="unmeasured" />
        </span>
        {fault && <span className="mt-1 block text-[14px] text-bad">{fault}</span>}
      </span>
      <span className="flex shrink-0 items-center gap-2">
        <button type="button" onClick={clean} disabled={busy} className="min-h-11 rounded-xl bg-accent px-4 text-[15px] font-semibold text-accent-ink disabled:opacity-50">
          {busy ? "Saving…" : "Clean"}
        </button>
        <Link href={`/clean?slip=1&date=${day}`} className="min-h-11 rounded-xl border border-line px-3 py-2.5 text-[15px] text-ink no-underline">
          Slipped
        </Link>
      </span>
    </li>
  );
}

/* ------------------------------------------------------- Quit start */

// A "Last one done" line that was wrong (a test, a start he did not keep) is
// voided by quit.corrected, two taps: "That was wrong", then "Yes, void it".
// Used under the current line and under the line the history starts from
// when that is an earlier one (ninth pass): voiding is the only way a line
// stops counting.
export function QuitVoid({ eventId }: { eventId: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function voidIt() {
    setBusy(true);
    setFault(null);
    const err = await record("quit.corrected", { quit_id: eventId, reason: "That was wrong" }, `quit-void-${eventId}`);
    setBusy(false);
    if (err) setFault(err);
    else {
      setConfirming(false);
      router.refresh();
    }
  }

  return (
    <>
      {confirming ? (
        <span className="mt-2 flex flex-wrap items-center gap-3">
          <button type="button" onClick={voidIt} disabled={busy} className="min-h-11 rounded-xl border border-ink px-4 text-[15px] font-semibold text-ink disabled:opacity-50">
            {busy ? "Saving…" : "Yes, void it"}
          </button>
          <button type="button" onClick={() => setConfirming(false)} className="min-h-11 text-[14px] text-muted">
            Keep it
          </button>
        </span>
      ) : (
        <button type="button" onClick={() => setConfirming(true)} className="mt-2 min-h-11 text-[14px] text-muted underline-offset-4 hover:underline">
          That was wrong
        </button>
      )}
      {fault && <Notice kind="bad">{fault}</Notice>}
    </>
  );
}

// "Last one done": the quit start, one tap. The time defaults to now and can
// be moved back. Day 1 is the first 4am-to-4am day after it. A later tap
// restates the start. A tap that was wrong is voided (QuitVoid); the line
// before it, if any, decides again (eighth pass).
export function QuitStart({ started, eventId }: { started: boolean; eventId?: string | null }) {
  const router = useRouter();
  const [open, setOpen] = useState(!started);
  const [at, setAt] = useState(brisbaneNowLocal());
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  const correction = started && eventId ? <QuitVoid eventId={eventId} /> : null;

  async function save() {
    setBusy(true);
    setFault(null);
    const err = await record("quit.started", { last_use_at: localToIso(at) }, `quit-${at}`);
    setBusy(false);
    if (err) setFault(err);
    else {
      if (started) setOpen(false);
      router.refresh();
    }
  }

  if (!open) {
    return (
      <div className="flex flex-wrap items-start gap-x-5">
        <button type="button" onClick={() => setOpen(true)} className="mt-2 min-h-11 text-[14px] text-muted underline-offset-4 hover:underline">
          Change the last use
        </button>
        {correction}
        {fault && <Notice kind="bad">{fault}</Notice>}
      </div>
    );
  }
  return (
    <div className="mt-4 border-l-2 border-accent pl-4">
      <p className="text-[17px] leading-snug">{started ? "When was the last use?" : "Pen still in use. When the last one is done, tap here."}</p>
      <input
        type="datetime-local"
        value={at}
        max={brisbaneNowLocal()}
        onChange={(e) => setAt(e.target.value)}
        className="mt-2 w-full rounded-xl border border-line bg-surface p-3 text-[17px] text-ink outline-none focus:border-accent"
        aria-label="The last use, Brisbane time"
      />
      <div className="mt-3">
        <Button onClick={save} disabled={busy || !at}>
          {busy ? "Saving…" : "Last one done"}
        </Button>
      </div>
      <p className="mt-2 text-[14px] leading-snug text-muted">Day 1 starts at the next 4am. Self-reported.</p>
      {correction}
      {fault && <Notice kind="bad">{fault}</Notice>}
    </div>
  );
}

/* ---------------------------------------------------- Cash question */

export type Answer = { label: string; kind: string; payload: Record<string, unknown> };
export type Question = { id: string; about_event_id: string; title: string; body: string; answers: Answer[]; asked_at: string };

// "Cash $50 at 2:10pm: what for?" One tap. "The pen" also logs the slip on the
// day of the cash (the server writes both lines).
export function CashQuestion({ q }: { q: Question }) {
  const router = useRouter();
  const [busy, setBusy] = useState<string | null>(null);
  const [fault, setFault] = useState<string | null>(null);

  async function answer(a: Answer) {
    setBusy(a.label);
    setFault(null);
    const err = await record(a.kind, a.payload, `cash-${q.about_event_id}`);
    setBusy(null);
    if (err) setFault(err);
    else router.refresh();
  }

  return (
    <div className="py-3">
      <p className="flex items-baseline justify-between gap-3 text-[17px] leading-snug text-ink">
        <span>{q.body}</span>
        <Tier tier="measured" />
      </p>
      <div className="mt-2 flex flex-wrap gap-2">
        {q.answers.map((a) => (
          <button
            key={a.label}
            type="button"
            onClick={() => answer(a)}
            disabled={busy !== null}
            className={`min-h-11 rounded-full border px-4 text-[15px] disabled:opacity-50 ${
              a.payload.answer === "pen" ? "border-bad text-bad" : "border-line bg-background text-ink"
            }`}
          >
            {busy === a.label ? "Saving…" : a.label}
          </button>
        ))}
      </div>
      {fault && <Notice kind="bad">{fault}</Notice>}
    </div>
  );
}

/* ------------------------------------------------------------ Marks */

// Tonight's marks are "clean so far": the morning answer confirms the day.
// On a day with a slip the clean tap is gone: it could never erase the slip.
export function MarkRow({ substance, label, mark, dayKey, slipped }: { substance: "weed" | "vape"; label: string; mark: Mark; dayKey: string; slipped: boolean }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function clean() {
    setBusy(true);
    setFault(null);
    const err = await record("clean.status", { substance, clean: true, date: dayKey, via: "clean" }, `clean-${substance}-${dayKey}`);
    setBusy(false);
    if (err) setFault(err);
    else router.refresh();
  }

  const word = slipped ? "Slip logged today" : mark === true ? "Clean so far" : mark === false ? "Slipped" : "Not marked";
  const colour = slipped || mark === false ? "text-bad" : mark === true ? "text-ok" : "text-muted";

  return (
    <li className="row flex min-h-14 items-center gap-3 py-3">
      <span aria-hidden className={`h-2 w-2 shrink-0 rounded-full ${slipped || mark === false ? "bg-bad" : mark === true ? "bg-ok" : "bg-line"}`} />
      <span className="min-w-0 flex-1">
        <span className="block text-[17px] leading-snug text-ink">{label}</span>
        <span className={`mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug ${colour}`}>
          <span>{word}</span>
          <Tier tier={mark === null && !slipped ? "unmeasured" : "self_reported"} />
        </span>
        {fault && <span className="mt-1 block text-[14px] text-bad">{fault}</span>}
      </span>
      <span className="flex shrink-0 flex-col items-end gap-1">
        {mark !== true && !slipped && (
          <button
            type="button"
            onClick={clean}
            disabled={busy}
            className="min-h-11 rounded-xl bg-accent px-4 text-[15px] font-semibold text-accent-ink disabled:opacity-50"
          >
            {busy ? "Saving…" : "Clean so far"}
          </button>
        )}
        {!slipped && mark !== false && (
          <Link href={`/clean?slip=1&substance=${substance}`} className="min-h-8 text-[14px] text-muted underline-offset-4 hover:underline">
            I slipped
          </Link>
        )}
      </span>
    </li>
  );
}
