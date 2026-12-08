// The shell and the parts every screen is built from. Server components,
// no state: pages pass data in and links out. Law 1: everything opens, so
// Num and Row take an href and render as links. Law 2: the tier is on every
// number and the Legend sits on the screen. Law 8: Screen ends in a next
// action, fixed above the tabs where the thumb is. Law 9: a null value renders
// "unmeasured", never 0.

import Link from "next/link";
import type { ReactNode } from "react";
import { Nav } from "./Nav";
import { Tier, type TierName } from "./Tier";

export type { TierName };

export type NextAction = { label: string; href: string };

/* ---------------------------------------------------------------- Screen */

export function Screen({
  title,
  subtitle,
  children,
  next,
}: {
  title: string;
  subtitle?: ReactNode;
  children: ReactNode;
  /** The one thing to do from here. null only when the screen itself is the action (for example sign-in). */
  next: NextAction | null;
}) {
  return (
    <>
      <main className="screen mx-auto w-full max-w-md px-5 pt-7">
        <header className="mb-6">
          <h1 className="display text-[2rem] leading-none font-semibold">{title}</h1>
          {subtitle ? <p className="mt-2 text-[15px] leading-snug text-muted">{subtitle}</p> : null}
        </header>
        {children}
      </main>
      {next ? <NextBar next={next} /> : null}
      <Nav />
    </>
  );
}

/** The next action. Fixed above the tabs; `inline` renders it in flow for mockups. */
export function NextBar({ next, inline = false }: { next: NextAction; inline?: boolean }) {
  return (
    <div className={inline ? "py-2" : "next-bar fixed inset-x-0 z-20 pointer-events-none"}>
      <div className={inline ? "" : "mx-auto max-w-md px-5"}>
        <Link
          href={next.href}
          className="pointer-events-auto flex min-h-14 items-center justify-between rounded-2xl bg-accent px-5 text-[17px] font-semibold text-accent-ink shadow-[0_8px_24px_-12px_rgb(0_0_0/0.45)] active:opacity-90"
        >
          <span>{next.label}</span>
          <span aria-hidden className="text-xl leading-none">→</span>
        </Link>
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------- Num */

const numSize = {
  xl: "display text-[3.75rem] leading-[0.95] tracking-[-0.03em]",
  lg: "display text-[2.25rem] leading-none tracking-[-0.02em]",
  md: "text-[1.375rem] leading-none tracking-[-0.01em]",
} as const;

const unitSize = { xl: "text-xl", lg: "text-base", md: "text-sm" } as const;

export function Num({
  value,
  unit,
  tier,
  href,
  size = "lg",
  label,
}: {
  /** null means the ledger holds nothing for this: renders "unmeasured", never 0. */
  value: string | number | null;
  unit?: string;
  tier: TierName;
  href: string;
  size?: keyof typeof numSize;
  /** A quiet caption above the number. */
  label?: string;
}) {
  const empty = value === null || value === undefined || value === "";
  const shownTier: TierName = empty ? "unmeasured" : tier;
  return (
    <Link href={href} className="group block min-h-11 py-1 no-underline">
      {label ? <span className="block text-[13px] leading-tight text-muted">{label}</span> : null}
      <span className="flex flex-wrap items-baseline gap-x-2">
        {empty ? (
          <span className="text-[1.375rem] leading-none font-medium text-muted">unmeasured</span>
        ) : (
          <>
            <span className={`${numSize[size]} font-semibold tabular-nums text-ink group-active:text-accent`}>{value}</span>
            {unit ? <span className={`${unitSize[size]} text-muted`}>{unit}</span> : null}
          </>
        )}
        <Tier tier={shownTier} />
      </span>
    </Link>
  );
}

/* ------------------------------------------------------------------- Row */

export type RowState = "ok" | "warn" | "bad" | "muted";

const dot: Record<RowState, string> = {
  ok: "bg-ok",
  warn: "bg-warn",
  bad: "bg-bad",
  muted: "bg-line",
};

export function Row({
  title,
  meta,
  tier,
  href,
  state,
  trailing,
}: {
  title: ReactNode;
  meta?: ReactNode;
  tier?: TierName;
  href: string;
  state?: RowState;
  /** A value on the right edge, for example a time or a count. */
  trailing?: ReactNode;
}) {
  return (
    <Link href={href} className="row -mx-1 flex min-h-14 items-center gap-3 rounded-lg px-1 py-3 no-underline active:bg-surface">
      {state ? <span aria-hidden className={`h-2 w-2 shrink-0 rounded-full ${dot[state]}`} /> : null}
      <span className="min-w-0 flex-1">
        <span className="flex items-baseline justify-between gap-3">
          <span className="min-w-0 text-[17px] leading-snug text-ink">{title}</span>
          {trailing ? <span className="shrink-0 text-[15px] leading-snug tabular-nums text-muted">{trailing}</span> : null}
        </span>
        {meta || tier ? (
          <span className="mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug text-muted">
            <span className="min-w-0">{meta}</span>
            {tier ? <Tier tier={tier} /> : null}
          </span>
        ) : null}
      </span>
      <span aria-hidden className="shrink-0 text-muted">›</span>
    </Link>
  );
}

/** Rows sit on hairlines, never in cards. */
export function Rows({ children, className = "" }: { children: ReactNode; className?: string }) {
  return <div className={`rows ${className}`}>{children}</div>;
}

/* --------------------------------------------------------------- Section */

export function Section({
  title,
  aside,
  children,
  className = "",
}: {
  title: ReactNode;
  /** A small thing on the right of the heading: a Stale badge, a count, a link. */
  aside?: ReactNode;
  children: ReactNode;
  className?: string;
}) {
  return (
    <section className={`mt-8 ${className}`}>
      <div className="mb-2 flex items-baseline justify-between gap-3 border-b border-line pb-2">
        <h2 className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">{title}</h2>
        {aside ? <div className="text-[13px] text-muted">{aside}</div> : null}
      </div>
      {children}
    </section>
  );
}

/* ---------------------------------------------------------------- Legend */

const legend: { tier: TierName; word: string }[] = [
  { tier: "measured", word: "measured" },
  { tier: "derived", word: "derived" },
  { tier: "self_reported", word: "self-reported" },
  { tier: "estimated", word: "estimated" },
  { tier: "unmeasured", word: "unmeasured" },
];

export function Legend() {
  return (
    <p className="mt-10 flex flex-wrap items-center gap-x-3 gap-y-1 text-[12px] leading-snug text-muted">
      <span>Marks:</span>
      {legend.map((l) => (
        <span key={l.tier} className="inline-flex items-center gap-1">
          <Tier tier={l.tier} glyphOnly />
          {l.word}
        </span>
      ))}
    </p>
  );
}

/* ----------------------------------------------------------------- Empty */

export function Empty({ what, how }: { what: string; how: string }) {
  return (
    <div className="my-3 border-l-2 border-line py-1 pl-4">
      <p className="text-[17px] text-ink">{what}</p>
      <p className="mt-1 text-[15px] leading-snug text-muted">{how}</p>
    </div>
  );
}

/* ----------------------------------------------------------------- Stale */

/** Age in words. Exported so pages can agree with the badge. */
export function ageText(asOf: string | Date, now: Date = new Date()): string {
  const t = typeof asOf === "string" ? new Date(asOf) : asOf;
  const s = Math.max(0, Math.round((now.getTime() - t.getTime()) / 1000));
  if (s < 60) return "just now";
  const m = Math.round(s / 60);
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 48) return `${h} h ago`;
  return `${Math.round(h / 24)} days ago`;
}

export function Stale({
  asOf,
  /** Older than this many minutes is shown as warn. Default 180. */
  warnAfterMinutes = 180,
  now,
}: {
  asOf: string | Date | null;
  warnAfterMinutes?: number;
  now?: Date;
}) {
  if (!asOf) {
    return <span className="badge badge-muted">never</span>;
  }
  const t = typeof asOf === "string" ? new Date(asOf) : asOf;
  const ref = now ?? new Date();
  const minutes = (ref.getTime() - t.getTime()) / 60000;
  const cls = minutes > warnAfterMinutes ? "badge-warn" : "badge-muted";
  return (
    <time dateTime={t.toISOString()} className={`badge ${cls}`}>
      {ageText(t, ref)}
    </time>
  );
}

/* --------------------------------------------------------------- Notice */

/** One line the screen must say: an error from the ledger, a thing to do now. */
export function Notice({ kind = "bad", children }: { kind?: "bad" | "warn" | "ok"; children: ReactNode }) {
  const cls = { bad: "border-bad text-bad", warn: "border-warn text-warn", ok: "border-ok text-ok" }[kind];
  return <p className={`my-3 border-l-2 py-1 pl-4 text-[15px] leading-snug ${cls}`}>{children}</p>;
}

/* ---------------------------------------------------------------- Button */

/** A full-width action for forms and sheets. Primary sits in the lower half. */
export function Button({
  children,
  kind = "primary",
  type = "button",
  disabled,
  onClick,
  formAction,
}: {
  children: ReactNode;
  kind?: "primary" | "secondary" | "quiet";
  type?: "button" | "submit";
  disabled?: boolean;
  onClick?: () => void;
  formAction?: string;
}) {
  const cls = {
    primary: "bg-accent text-accent-ink",
    secondary: "border border-ink text-ink",
    quiet: "text-muted underline-offset-4 hover:underline",
  }[kind];
  return (
    <button
      type={type}
      disabled={disabled}
      onClick={onClick}
      formAction={formAction}
      className={`flex min-h-12 w-full items-center justify-center rounded-xl px-4 text-[17px] font-semibold disabled:opacity-50 active:opacity-90 ${cls}`}
    >
      {children}
    </button>
  );
}

/* ----------------------------------------------------------------- Time */

/** A Brisbane clock time, "7:31am". */
export function clock(iso: string | Date): string {
  const d = typeof iso === "string" ? new Date(iso) : iso;
  return d
    .toLocaleTimeString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", minute: "2-digit" })
    .replace(/\s/g, "")
    .toLowerCase();
}

/** A Brisbane day, "Wed 9 Dec". */
export function dayText(iso: string | Date): string {
  const d = typeof iso === "string" ? new Date(iso) : iso;
  return d.toLocaleDateString("en-AU", { timeZone: "Australia/Brisbane", weekday: "short", day: "numeric", month: "short" });
}
