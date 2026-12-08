"use client";

// The taps on the Clean screen. Each one is a self-reported ledger line
// written through /api/record with an idem key, so a double tap counts once.

import { useState } from "react";
import { useRouter } from "next/navigation";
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

const replacements = ["walk", "music", "shower", "breathing", "book", "gym", "build", "other"];

async function record(kind: string, payload: Record<string, unknown>, idem: string): Promise<string | null> {
  try {
    const res = await fetch("/api/record", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ kind, payload, idem }),
    });
    if (res.status === 401 || res.redirected) return "Signed out. Reload and sign in again.";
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
    .replace(/\s/g, "");
}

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
    <section className="mt-6 rounded-xl border border-line bg-surface p-4">
      <h2 className="font-medium">
        Craving at {time} · {craving.need} · {craving.intensity} of 5
        <Tier tier="self_reported" />
      </h2>
      {resolved && (
        <p className={`mt-2 ${craving.passed ? "text-ok" : "text-bad"}`}>
          {craving.passed ? "It passed" : "It did not pass"}
          {craving.resolved_at && <span className="text-muted"> · {clock(craving.resolved_at)}</span>}
          {craving.replacement && <span className="text-muted"> · {craving.replacement}</span>}
        </p>
      )}
      {!resolved && (
        <>
          <p className="mt-2 text-lg">Did it pass?</p>
          <p className="mt-3 text-sm text-muted">What you did instead, if anything:</p>
          <div className="mt-2 flex flex-wrap gap-2">
            {replacements.map((r) => {
              const on = replacement === r;
              return (
                <button
                  key={r}
                  type="button"
                  aria-pressed={on}
                  onClick={() => setReplacement(on ? null : r)}
                  className={`min-h-11 rounded-full border px-4 text-sm ${on ? "border-accent bg-accent text-accent-ink" : "border-line bg-white text-ink"}`}
                >
                  {r}
                </button>
              );
            })}
          </div>
          <div className="mt-4 grid grid-cols-2 gap-3">
            <button
              type="button"
              onClick={() => resolve(true)}
              disabled={busy}
              className="min-h-12 rounded-lg bg-accent px-4 py-3 font-medium text-accent-ink disabled:opacity-50"
            >
              {busy ? "Saving…" : "It passed"}
            </button>
            <button
              type="button"
              onClick={() => resolve(false)}
              disabled={busy}
              className="min-h-12 rounded-lg border border-line bg-white px-4 py-3 font-medium text-ink disabled:opacity-50"
            >
              It didn&apos;t
            </button>
          </div>
        </>
      )}
      {fault && <p className="mt-3 text-sm text-bad">{fault}</p>}
    </section>
  );
}

export function MarkRow({ substance, label, mark, dayKey }: { substance: "weed" | "vape"; label: string; mark: Mark; dayKey: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function post(clean: boolean) {
    setBusy(true);
    setFault(null);
    const idem = clean ? `clean-${substance}-${dayKey}` : `slip-${substance}-${dayKey}`;
    const err = await record("clean.status", { substance, clean, date: dayKey }, idem);
    setBusy(false);
    if (err) setFault(err);
    else router.refresh();
  }

  function slipped() {
    if (window.confirm(`Record a slip for ${substance} today?`)) post(false);
  }

  const word = mark === true ? "Clean" : mark === false ? "Slipped" : "Not marked";
  const colour = mark === true ? "text-ok" : mark === false ? "text-bad" : "text-muted";

  return (
    <li className="rounded-xl border border-line bg-surface p-4">
      <div className="flex items-center justify-between gap-3">
        <div>
          <div className="font-medium">{label}</div>
          <div className={`mt-0.5 text-sm ${colour}`}>
            {word}
            <Tier tier={mark === null ? "unmeasured" : "self_reported"} />
          </div>
        </div>
        {mark !== true && (
          <button
            type="button"
            onClick={() => post(true)}
            disabled={busy}
            className="min-h-11 rounded-lg bg-accent px-4 py-2.5 text-sm font-medium text-accent-ink disabled:opacity-50"
          >
            {busy ? "Saving…" : "Clean today"}
          </button>
        )}
      </div>
      {mark !== false && (
        <button type="button" onClick={slipped} disabled={busy} className="mt-2 min-h-11 text-sm text-muted underline-offset-2 hover:underline disabled:opacity-50">
          I slipped
        </button>
      )}
      {fault && <p className="mt-2 text-sm text-bad">{fault}</p>}
    </li>
  );
}
