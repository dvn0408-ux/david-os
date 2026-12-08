"use client";

// The parts of Today that take a tap: the quick actions in the lower half and
// the two sheets they open. Craving and Note are plain links to their screens.
// Check-in and Water open a sheet from the URL (?checkin=1, ?water=1), so the
// Now card and a push can open the same sheet. Every write goes through
// /api/record with an idem key, so a double tap counts once.

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, Notice } from "@/components/ui";
import { Tier } from "@/components/Tier";

export type SheetName = "checkin" | "water";

type Reply = { accepted?: number; duplicates?: number; rejected?: { reason?: string }[] };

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

/* --------------------------------------------------------- Quick actions */

const actions: { title: string; href: string; hint: string }[] = [
  { title: "Craving", href: "/clean?log=1", hint: "Log one now" },
  { title: "Note", href: "/inbox?new=1", hint: "Speak or type" },
  { title: "Check-in", href: "/?checkin=1", hint: "Morning or evening" },
  { title: "Water", href: "/?water=1", hint: "One bottle" },
];

export function QuickActions({ bottles }: { bottles: number | null }) {
  return (
    <div className="mt-5 grid grid-cols-4 gap-2">
      {actions.map((a) => (
        <Link
          key={a.title}
          href={a.href}
          className="flex min-h-16 flex-col items-center justify-center gap-0.5 rounded-xl border border-line px-1 text-center no-underline active:bg-surface"
        >
          <span className="text-[14px] font-medium text-ink">{a.title}</span>
          <span className="text-[11px] leading-tight text-muted">
            {a.title === "Water" && bottles !== null ? `${bottles} today` : a.hint}
          </span>
        </Link>
      ))}
    </div>
  );
}

/* ---------------------------------------------------------------- Sheets */

export function Sheets({
  open,
  dayKey,
  hour,
  bottles,
  morningDone,
}: {
  open: SheetName | null;
  /** Today's 4am-to-4am day key, for the idem keys. */
  dayKey: string;
  /** The Brisbane hour, 0 to 23, when the page rendered. Picks morning or evening. */
  hour: number;
  bottles: number | null;
  morningDone: boolean;
}) {
  const router = useRouter();
  if (!open) return null;
  const close = () => router.replace("/");
  return (
    <div className="fixed inset-0 z-40 flex items-end justify-center" role="dialog" aria-modal="true">
      <button type="button" aria-label="Close" onClick={close} className="absolute inset-0 bg-ink/40" />
      <div className="relative w-full max-w-md rounded-t-2xl bg-background px-5 pb-[calc(env(safe-area-inset-bottom)+1.25rem)] pt-4 shadow-[0_-12px_40px_-20px_rgb(0_0_0/0.5)]">
        <span aria-hidden className="mx-auto mb-3 block h-1 w-10 rounded-full bg-line" />
        {open === "checkin" ? (
          <CheckinSheet dayKey={dayKey} hour={hour} morningDone={morningDone} onDone={close} />
        ) : (
          <WaterSheet dayKey={dayKey} bottles={bottles} onDone={close} />
        )}
      </div>
    </div>
  );
}

/* ---------------------------------------------------------------- Check-in */

// By the clock: 4am to 2pm is the morning check-in (energy sets the day mode);
// after that it is the evening one. He can switch if the clock has it wrong.
function slotFor(hour: number): "morning" | "evening" {
  return hour >= 4 && hour < 14 ? "morning" : "evening";
}

function CheckinSheet({
  dayKey,
  hour,
  morningDone,
  onDone,
}: {
  dayKey: string;
  hour: number;
  morningDone: boolean;
  onDone: () => void;
}) {
  const router = useRouter();
  const [slot, setSlot] = useState<"morning" | "evening">(() => {
    const s = slotFor(hour);
    return s === "morning" && morningDone ? "evening" : s;
  });
  const [energy, setEnergy] = useState<number | null>(null);
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function send() {
    setBusy(true);
    setFault(null);
    const trimmed = text.trim();
    let err: string | null;
    if (slot === "morning") {
      if (energy === null) {
        setBusy(false);
        setFault("Pick an energy from 1 to 5 first.");
        return;
      }
      const payload: Record<string, unknown> = { energy };
      if (trimmed) payload.text = trimmed;
      err = await record("checkin.morning", payload, `checkin-morning-${dayKey}`);
    } else {
      const payload: Record<string, unknown> = {};
      if (trimmed) payload.text = trimmed;
      err = await record("checkin.evening", payload, `checkin-evening-${dayKey}`);
    }
    setBusy(false);
    if (err) {
      setFault(err);
      return;
    }
    onDone();
    router.refresh();
  }

  const other = slot === "morning" ? "evening" : "morning";

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        void send();
      }}
    >
      <h2 className="display text-[1.5rem] font-semibold leading-tight">
        {slot === "morning" ? "Morning check-in" : "Evening check-in"} <Tier tier="self_reported" />
      </h2>
      <p className="mt-1 text-[15px] text-muted">
        {slot === "morning" ? "Energy 1 to 5 sets the day's mode. Then today's top 3, if you like." : "Thirty seconds of talk about the day. The clean marks are on Clean."}
      </p>

      {slot === "morning" && (
        <div className="mt-4 grid grid-cols-5 gap-2" role="radiogroup" aria-label="Energy">
          {[1, 2, 3, 4, 5].map((n) => {
            const on = energy === n;
            return (
              <button
                key={n}
                type="button"
                role="radio"
                aria-checked={on}
                onClick={() => setEnergy(n)}
                className={`display min-h-14 rounded-xl border text-[1.5rem] font-semibold tabular-nums ${
                  on ? "border-accent bg-accent text-accent-ink" : "border-line text-ink"
                }`}
              >
                {n}
              </button>
            );
          })}
        </div>
      )}
      {slot === "morning" && (
        <p className="mt-1 flex justify-between text-[12px] text-muted">
          <span>1 to 2 survival</span>
          <span>3 normal</span>
          <span>4 to 5 peak</span>
        </p>
      )}

      <label className="mt-4 block">
        <span className="text-[13px] text-muted">{slot === "morning" ? "Top 3 for today (optional)" : "How the day went (optional)"}</span>
        <textarea
          value={text}
          onChange={(e) => setText(e.target.value)}
          rows={3}
          maxLength={10000}
          className="mt-1 w-full rounded-xl border border-line bg-surface px-3 py-2 text-[17px] text-ink"
        />
      </label>

      {fault && <Notice kind="bad">{fault}</Notice>}

      <div className="mt-4 space-y-2">
        <Button type="submit" disabled={busy || (slot === "morning" && energy === null)}>
          {busy ? "Saving…" : slot === "morning" ? "Set the day" : "Record the evening"}
        </Button>
        <Button kind="quiet" onClick={() => setSlot(other)}>
          Make it the {other} one instead
        </Button>
      </div>
    </form>
  );
}

/* ------------------------------------------------------------------ Water */

function WaterSheet({ dayKey, bottles, onDone }: { dayKey: string; bottles: number | null; onDone: () => void }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function send() {
    setBusy(true);
    setFault(null);
    // The idem names the bottle's ordinal for the day, so two taps before the
    // screen refreshes count once.
    const n = (bottles ?? 0) + 1;
    const err = await record("water.logged", { bottles: 1 }, `water-${dayKey}-${n}`);
    setBusy(false);
    if (err) {
      setFault(err);
      return;
    }
    onDone();
    router.refresh();
  }

  return (
    <div>
      <h2 className="display text-[1.5rem] font-semibold leading-tight">
        Water <Tier tier="self_reported" />
      </h2>
      <p className="mt-1 text-[15px] text-muted">
        {bottles === null ? "No bottles logged today." : `${bottles} bottle${bottles === 1 ? "" : "s"} today. Two is the day's quota.`}
      </p>
      {fault && <Notice kind="bad">{fault}</Notice>}
      <div className="mt-6 space-y-2">
        <Button onClick={() => void send()} disabled={busy}>
          {busy ? "Saving…" : "One bottle"}
        </Button>
        <Button kind="quiet" onClick={onDone}>
          Not now
        </Button>
      </div>
    </div>
  );
}
