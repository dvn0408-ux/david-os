"use client";

// The taps on the Clean screen. Each one is a self-reported ledger line
// written through /api/record with an idem key, so a double tap counts once.
// Forms: the craving (?log=1) and the slip protocol (?slip=1).

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { Button, Notice } from "@/components/ui";
import { Tier } from "@/components/Tier";

export type Craving = {
  id: string;
  occurred_at: string;
  need: string;
  intensity: number;
  passed: boolean | null;
  replacement: string | null;
};

export type Mark = boolean | null;

type Reply = { accepted?: number; duplicates?: number; rejected?: { reason?: string }[] };

export const needs = ["calm", "escape", "stimulation", "bored", "reward"] as const;
const replacements = ["walk", "music", "shower", "breathing", "book", "gym", "build", "other"];

async function record(kind: string, payload: Record<string, unknown>, idem: string): Promise<string | null> {
  try {
    const res = await fetch("/api/record", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ kind, payload, idem }),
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

const substances = [
  { key: "weed", word: "Weed" },
  { key: "vape", word: "Vape" },
  { key: "other", word: "Other" },
] as const;

// ?slip=1: the slip protocol. One slip is data. Posts slip.logged, and for
// weed or vape also the day's clean.status false with the same idem the
// marks list uses, so the day reads slipped once however it was told.
export function SlipForm({ dayKey, initialSubstance }: { dayKey: string; initialSubstance?: string }) {
  const router = useRouter();
  const [substance, setSubstance] = useState<"weed" | "vape" | "other" | null>(
    initialSubstance === "weed" || initialSubstance === "vape" || initialSubstance === "other" ? initialSubstance : null,
  );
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
    if (what.trim()) payload.what = what.trim().slice(0, 2000);
    if (need.trim()) payload.need = need.trim().slice(0, 100);
    if (nextTime.trim()) payload.next_time = nextTime.trim().slice(0, 500);
    const err = await record("slip.logged", payload, idem);
    if (err) {
      setBusy(false);
      setFault(err);
      return;
    }
    if (substance !== "other") {
      const err2 = await record("clean.status", { substance, clean: false, date: dayKey }, `slip-${substance}-${dayKey}`);
      // "already holds" is fine: the mark was there. Anything else is said.
      if (err2 && !err2.startsWith("The ledger already holds")) {
        setBusy(false);
        setFault(`The slip is logged, but the day's mark did not change: ${err2}`);
        return;
      }
    }
    setBusy(false);
    router.replace("/clean");
    router.refresh();
  }

  const field = "mt-1 w-full rounded-xl border border-line bg-surface p-3 text-[17px] leading-snug text-ink outline-none focus:border-accent";

  return (
    <section className="mt-6 border-t-2 border-ink pt-3">
      <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">Slip</p>
      <h2 className="display mt-2 text-[1.5rem] font-semibold leading-tight">One slip is data.</h2>
      <p className="mt-1 text-[15px] leading-snug text-muted">Write it down while it is fresh. The day count restarts; the record keeps everything.</p>

      <p className="mt-4 text-[17px]">What</p>
      <div className="mt-2 flex flex-wrap gap-2">
        {substances.map((s) => (
          <Chip key={s.key} on={substance === s.key} onClick={() => setSubstance(s.key)}>
            {s.word}
          </Chip>
        ))}
      </div>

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
        <Button onClick={save} disabled={busy || !substance}>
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

/* ------------------------------------------------------------ Marks */

export function MarkRow({ substance, label, mark, dayKey }: { substance: "weed" | "vape"; label: string; mark: Mark; dayKey: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function clean() {
    setBusy(true);
    setFault(null);
    const err = await record("clean.status", { substance, clean: true, date: dayKey }, `clean-${substance}-${dayKey}`);
    setBusy(false);
    if (err) setFault(err);
    else router.refresh();
  }

  const word = mark === true ? "Clean" : mark === false ? "Slipped" : "Not marked";
  const colour = mark === true ? "text-ok" : mark === false ? "text-bad" : "text-muted";

  return (
    <li className="row flex min-h-14 items-center gap-3 py-3">
      <span aria-hidden className={`h-2 w-2 shrink-0 rounded-full ${mark === true ? "bg-ok" : mark === false ? "bg-bad" : "bg-line"}`} />
      <span className="min-w-0 flex-1">
        <span className="block text-[17px] leading-snug text-ink">{label}</span>
        <span className={`mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug ${colour}`}>
          <span>{word}</span>
          <Tier tier={mark === null ? "unmeasured" : "self_reported"} />
        </span>
        {fault && <span className="mt-1 block text-[14px] text-bad">{fault}</span>}
      </span>
      <span className="flex shrink-0 flex-col items-end gap-1">
        {mark !== true && (
          <button
            type="button"
            onClick={clean}
            disabled={busy}
            className="min-h-11 rounded-xl bg-accent px-4 text-[15px] font-semibold text-accent-ink disabled:opacity-50"
          >
            {busy ? "Saving…" : "Clean today"}
          </button>
        )}
        {mark !== false && (
          <Link href={`/clean?slip=1&substance=${substance}`} className="min-h-8 text-[14px] text-muted underline-offset-4 hover:underline">
            I slipped
          </Link>
        )}
      </span>
    </li>
  );
}
