// Timeline: the day replayed, 4am to 4am, as a vertical list of typed
// segments with their times. Unknown gaps (over 90 minutes of waking day with
// no events) are marked plainly. A day picker (yesterday, today) via ?day=.
// Each segment opens: an inline disclosure with its type, span, tier and the
// ledger lines behind it. Server-rendered; <details> needs no script.

import Link from "next/link";
import { Tier } from "@/components/Tier";
import { Empty, Legend, Notice, Screen, Stale, clock, dayText, type NextAction, type TierName } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";
import { markOpened, param, type Params } from "@/lib/opened";

export const dynamic = "force-dynamic";
export const metadata = { title: "Timeline" };

/* ----------------------------------------------------------------- Shapes */
// app.timeline(p_day) in 20261209100000_screens.sql. `events` is not sent
// today; the disclosure renders it when a later migration adds it.

type SegmentEvent = { id: string; kind: string; occurred_at: string; tier: TierName; payload_keys?: string[] };
type Segment = {
  start_at: string;
  end_at: string;
  type: string;
  label: string;
  tier: TierName;
  event_ids: string[];
  events?: SegmentEvent[];
};
type Gap = { start_at: string; end_at: string };
type Timeline = {
  day_key: string;
  day_start: string;
  day_end: string;
  as_at: string;
  segments: Segment[];
  unknown_gaps: Gap[];
  waking?: { start_at: string | null; end_at: string | null };
};

type Item = { kind: "segment"; seg: Segment; at: number } | { kind: "gap"; gap: Gap; at: number };

const typeWord: Record<string, string> = {
  off_phone: "off the charger",
  charger: "on the charger",
  walk: "walk",
  gym: "gym",
  app_session: "app session",
  purchase: "purchase",
  craving: "craving",
  checkin: "check-in",
  note: "note",
  block: "block",
  wake: "wake",
  other: "event",
};

const typeDot: Record<string, string> = {
  off_phone: "bg-muted",
  charger: "bg-line",
  app_session: "bg-warn",
  purchase: "bg-accent",
  craving: "bg-bad",
  walk: "bg-ok",
  gym: "bg-ok",
  block: "bg-ok",
};

/* ------------------------------------------------------------------ Days */

// Today's 4am-to-4am day key in Brisbane (UTC+10, no daylight saving).
function dayKeyNow(now: Date): string {
  return new Date(now.getTime() + 10 * 3600_000 - 4 * 3600_000).toISOString().slice(0, 10);
}

function shiftDay(key: string, days: number): string {
  const d = new Date(`${key}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

function pickDay(raw: string | undefined, today: string): { key: string; which: "yesterday" | "today" | "other" } {
  if (!raw || raw === "today") return { key: today, which: "today" };
  if (raw === "yesterday") return { key: shiftDay(today, -1), which: "yesterday" };
  if (/^\d{4}-\d{2}-\d{2}$/.test(raw) && !Number.isNaN(Date.parse(raw))) {
    const which = raw === today ? "today" : raw === shiftDay(today, -1) ? "yesterday" : "other";
    return { key: raw, which };
  }
  return { key: today, which: "today" };
}

function duration(a: string, b: string): string {
  const m = Math.round((Date.parse(b) - Date.parse(a)) / 60000);
  if (m < 1) return "";
  const h = Math.floor(m / 60);
  const r = m % 60;
  return h ? `${h} h ${r ? `${r} min` : ""}`.trim() : `${m} min`;
}

function isMissing(error: { code?: string; message?: string } | null): boolean {
  return !!error && (error.code === "42883" || error.code === "PGRST202" || /could not find the function|does not exist/i.test(error.message ?? ""));
}

/* ------------------------------------------------------------------ Page */

export default async function TimelinePage({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const supabase = await createClient();
  await markOpened(supabase, param(params, "opened"));

  const now = new Date();
  const today = dayKeyNow(now);
  const day = pickDay(param(params, "day"), today);

  const { data, error } = await supabase.schema("app").rpc("timeline", { p_day: day.key });
  const t = (data ?? null) as Timeline | null;

  const items: Item[] = t
    ? [
        ...t.segments.map((seg): Item => ({ kind: "segment", seg, at: Date.parse(seg.start_at) })),
        ...t.unknown_gaps.map((gap): Item => ({ kind: "gap", gap, at: Date.parse(gap.start_at) })),
      ].sort((a, b) => a.at - b.at)
    : [];

  const gaps = t?.unknown_gaps.length ?? 0;
  const next: NextAction =
    gaps > 0
      ? { label: "Speak a note about the gap", href: "/inbox?new=1" }
      : day.which === "yesterday"
        ? { label: "Back to today", href: "/timeline?day=today" }
        : { label: "Back to Today", href: "/" };

  const dayStart = t?.day_start ?? `${day.key}T04:00:00+10:00`;

  return (
    <Screen
      title="Timeline"
      subtitle={
        <>
          {dayText(dayStart)} · 4am to 4am{t ? <> · as at <Stale asOf={t.as_at} now={now} /></> : null}
        </>
      }
      next={next}
    >
      <DayPicker which={day.which} />

      {error && !isMissing(error) && <Notice kind="bad">The timeline could not be read: {error.message}</Notice>}
      {error && isMissing(error) && (
        <Notice kind="warn">The timeline function is not on the server yet. Nothing can be replayed until the screens migration is applied.</Notice>
      )}
      {!error && !t && <Notice kind="bad">The ledger answered with nothing. Sign out and back in.</Notice>}

      {t && items.length === 0 && (
        <Empty
          what={`Nothing in the ledger for ${day.which === "today" ? "today" : dayText(dayStart)}.`}
          how="Dock the phone tonight and stop the alarm in the morning; the first segments draw themselves. A craving, a tap or a note lands here within seconds."
        />
      )}

      {t && items.length > 0 && (
        <ol className="rows mt-2">
          {items.map((it, i) =>
            it.kind === "gap" ? <GapRow key={`g${i}`} gap={it.gap} /> : <SegmentRow key={`s${i}`} seg={it.seg} />,
          )}
        </ol>
      )}

      {t && (
        <p className="mt-6 text-[14px] leading-snug text-muted">
          {t.segments.length} segment{t.segments.length === 1 ? "" : "s"} · {gaps} unknown gap{gaps === 1 ? "" : "s"}
          {t.waking?.start_at && t.waking?.end_at ? ` · waking day ${clock(t.waking.start_at)} to ${clock(t.waking.end_at)}` : ""}
          . An unknown gap is 90 minutes or more of the waking day with no events.
        </p>
      )}

      <Legend />
    </Screen>
  );
}

/* ------------------------------------------------------------ Day picker */

function DayPicker({ which }: { which: "yesterday" | "today" | "other" }) {
  const tabs: { key: "yesterday" | "today"; label: string }[] = [
    { key: "yesterday", label: "Yesterday" },
    { key: "today", label: "Today" },
  ];
  return (
    <nav aria-label="Day" className="flex gap-2">
      {tabs.map((tab) => {
        const on = which === tab.key;
        return (
          <Link
            key={tab.key}
            href={`/timeline?day=${tab.key}`}
            aria-current={on ? "date" : undefined}
            className={`flex min-h-11 flex-1 items-center justify-center rounded-xl border text-[15px] font-medium no-underline ${
              on ? "border-accent bg-accent text-accent-ink" : "border-line text-ink"
            }`}
          >
            {tab.label}
          </Link>
        );
      })}
    </nav>
  );
}

/* ---------------------------------------------------------------- Rows */

function SegmentRow({ seg }: { seg: Segment }) {
  const point = seg.start_at === seg.end_at;
  const span = point ? clock(seg.start_at) : `${clock(seg.start_at)} to ${clock(seg.end_at)}`;
  const dur = point ? "" : duration(seg.start_at, seg.end_at);
  const dot = typeDot[seg.type];
  return (
    <li className="row">
      <details className="group">
        <summary className="flex min-h-14 cursor-pointer list-none items-center gap-3 py-3 [&::-webkit-details-marker]:hidden">
          <span className="w-[4.5rem] shrink-0 font-mono text-[13px] leading-tight text-muted tabular-nums">
            {clock(seg.start_at)}
            {!point && <span className="block">{clock(seg.end_at)}</span>}
          </span>
          <span aria-hidden className={`h-2 w-2 shrink-0 rounded-full ${dot ?? "border border-ink"}`} />
          <span className="min-w-0 flex-1">
            <span className="block text-[17px] leading-snug text-ink">{seg.label}</span>
            <span className="mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug text-muted">
              <span>
                {typeWord[seg.type] ?? seg.type}
                {dur ? ` · ${dur}` : ""}
              </span>
              <Tier tier={seg.tier} />
            </span>
          </span>
          <span aria-hidden className="shrink-0 text-muted transition-transform group-open:rotate-90">›</span>
        </summary>
        <div className="mb-3 ml-[5.25rem] border-l-2 border-line pl-4 text-[14px] leading-snug text-muted">
          <p>
            <span className="text-ink">{span}</span>
            {dur ? ` · ${dur}` : ""} · {typeWord[seg.type] ?? seg.type}
          </p>
          <EventList seg={seg} />
        </div>
      </details>
    </li>
  );
}

// The ledger lines behind a segment. Today the server sends their ids; when
// it sends the lines themselves (kind, time, tier, payload keys) they are
// listed in full.
function EventList({ seg }: { seg: Segment }) {
  if (seg.events && seg.events.length > 0) {
    return (
      <ul className="mt-2 space-y-1.5">
        {seg.events.map((e) => (
          <li key={e.id} className="flex flex-wrap items-baseline gap-x-2">
            <span className="font-mono text-[13px] text-ink">{e.kind}</span>
            <span className="tabular-nums">{clock(e.occurred_at)}</span>
            <Tier tier={e.tier} />
            {e.payload_keys && e.payload_keys.length > 0 && <span className="font-mono text-[12px]">{e.payload_keys.join(", ")}</span>}
          </li>
        ))}
      </ul>
    );
  }
  const ids = seg.event_ids ?? [];
  if (ids.length === 0) return <p className="mt-1">No ledger lines: this segment is drawn from the clock.</p>;
  return (
    <div className="mt-1">
      <p>
        {ids.length} ledger line{ids.length === 1 ? "" : "s"}
        {seg.type === "off_phone" || seg.type === "charger" ? " (charger connected, then disconnected)" : ""}
        {seg.type === "app_session" ? " (opened, then closed)" : ""}
        {seg.type === "walk" || seg.type === "gym" ? " (left, then arrived)" : ""}.
      </p>
      <ul className="mt-1 space-y-0.5 font-mono text-[12px]">
        {ids.map((id) => (
          <li key={id}>{id}</li>
        ))}
      </ul>
    </div>
  );
}

function GapRow({ gap }: { gap: Gap }) {
  return (
    <li className="row">
      <div className="flex min-h-14 items-center gap-3 py-3">
        <span className="w-[4.5rem] shrink-0 font-mono text-[13px] leading-tight text-warn tabular-nums">
          {clock(gap.start_at)}
          <span className="block">{clock(gap.end_at)}</span>
        </span>
        <span aria-hidden className="h-2 w-2 shrink-0 rounded-full border border-dashed border-warn" />
        <span className="min-w-0 flex-1">
          <span className="block text-[17px] leading-snug text-warn">Unknown · {duration(gap.start_at, gap.end_at)}</span>
          <span className="mt-0.5 flex items-center justify-between gap-3 text-[14px] leading-snug text-muted">
            <span>No events. If you remember, speak a note.</span>
            <Tier tier="unmeasured" />
          </span>
        </span>
        <Link href="/inbox?new=1" className="shrink-0 text-[14px] font-medium text-accent no-underline">
          Note ›
        </Link>
      </div>
    </li>
  );
}
