// The quit-day gate (runbook 6.5): Sunday 13 December, 6pm, re-checked
// Monday 14 December. Four rows scored from the ledger by app.gate_status,
// never by David's say-so. DID_NOT_RUN is grey, never green. The next action
// is the first missing row.

import { Legend, Notice, Row, Rows, Screen, Section, clock, dayText } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata = { title: "Gate" };

type Proof = { proven: boolean; at: string | null; evidence?: string | null; acted?: boolean | null };
type Gate = {
  craving: Proof;
  follow_up: Proof;
  clean_tap: Proof;
  dock_alert: Proof;
  verdict: "PASS" | "FAIL" | "DID_NOT_RUN" | string;
  checked_at: string | null;
};

const rows: { key: keyof Omit<Gate, "verdict" | "checked_at">; title: string; waiting: string; how: string; next: { label: string; href: string } }[] = [
  {
    key: "craving",
    title: "The Action Button logs a craving",
    waiting: "No craving.logged from the phone since 9 December.",
    how: "Lock the phone, hold the Action Button, pick a need and a strength. Runbook 4.3, the craving test.",
    next: { label: "Run the craving test", href: "/setup#craving" },
  },
  {
    key: "follow_up",
    title: "The 10-minute alert arrives and is answered",
    waiting: "No N6 alert has been acted on.",
    how: "Ten minutes after a craving the alert lands. Tap it, then It passed or It didn't.",
    next: { label: "Answer the 10-minute alert", href: "/clean" },
  },
  {
    key: "clean_tap",
    title: "The clean tap works",
    waiting: "No clean.status from the app.",
    how: "Open Clean and tap Clean today for weed and for vape.",
    next: { label: "Mark today on Clean", href: "/clean" },
  },
  {
    key: "dock_alert",
    title: "The 10:15pm dock alert was delivered",
    waiting: "No N1 alert has been delivered.",
    how: "Leave the phone off the charger at 10:15pm. The alert arrives; docking within 15 minutes counts as acted on.",
    next: { label: "Leave the phone off the dock at 10:15pm", href: "/setup#dock" },
  },
];

export default async function GatePage() {
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("gate_status");
  const g = (data ?? null) as Gate | null;
  const missing = !!error && (error.code === "PGRST202" || error.code === "42883");
  const verdict = g?.verdict ?? "DID_NOT_RUN";
  const firstMissing = rows.find((r) => !g?.[r.key]?.proven);
  const proven = rows.filter((r) => g?.[r.key]?.proven).length;

  const next = firstMissing
    ? firstMissing.next
    : { label: "Gate passed. Devices leave the house Monday evening", href: "/" };

  return (
    <Screen
      title="Gate"
      subtitle={
        <>
          Sunday 13 December, 6pm. Re-check Monday 14 December, 6pm. {proven} of 4 proven
          {g?.checked_at ? ` · checked ${dayText(g.checked_at)} ${clock(g.checked_at)}` : ""}.
        </>
      }
      next={next}
    >
      {error && !missing && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {missing && <Notice kind="warn">The gate is not on the server yet. Nothing below is proven.</Notice>}

      <section className="mt-6 border-t-2 border-ink pt-3">
        <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">Verdict</p>
        <p
          className={`display mt-2 text-[2.25rem] font-semibold leading-none ${
            verdict === "PASS" ? "text-ok" : verdict === "FAIL" ? "text-bad" : "text-muted"
          }`}
        >
          {verdict === "DID_NOT_RUN" ? "Did not run" : verdict}
        </p>
        <p className="mt-2 text-[15px] leading-snug text-muted">
          {verdict === "PASS" && "All four proven from the ledger. The quit date stands and the fallback is on the phone."}
          {verdict === "FAIL" && "Some rows are proven, some are not. The quit date does not move; the missing rows are tonight's work."}
          {verdict === "DID_NOT_RUN" && "No evidence yet. Grey is not green: the gate has not been exercised."}
        </p>
      </section>

      <Section title="The four proofs">
        <Rows>
          {rows.map((r) => {
            const p = g?.[r.key];
            const ok = !!p?.proven;
            const metaParts = ok
              ? [p?.at ? `${dayText(p.at)} ${clock(p.at)}` : null, p?.evidence ?? null, r.key === "dock_alert" ? (p?.acted ? "acted on" : "delivered, not acted on") : null]
              : [p?.evidence ?? r.waiting, r.how];
            return (
              <Row
                key={r.key}
                title={r.title}
                meta={metaParts.filter(Boolean).join(" · ")}
                tier={ok ? "measured" : "unmeasured"}
                state={ok ? "ok" : g ? "bad" : "muted"}
                trailing={ok ? "proven" : g ? "missing" : "no run"}
                href={r.next.href}
              />
            );
          })}
        </Rows>
      </Section>

      <Section title="Fallback">
        <p className="text-[15px] leading-snug text-muted">
          Decided 8 December: DOS Craving does its whole job with no network. Menu, why line, replacements and the timer run on the phone; the log queues until it is online. A dead server costs only the 10-minute alert, which the Clock timer covers.
        </p>
      </Section>

      <Legend />
    </Screen>
  );
}
