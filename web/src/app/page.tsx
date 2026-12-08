// Today: what should I do right now, in three seconds. In order: the Now card,
// the three non-negotiables (clean, morning anchor, movement), the day mode,
// the live timeline strip, apps against the cap, spending against pace, and
// the quick actions in the lower half. Every number opens its ledger lines and
// carries its tier; a null is the word unmeasured, never 0. Server-rendered,
// so there is no loading state; the Stale badge in the header is the age of
// the last thing the ledger heard.

import Link from "next/link";
import { Tier } from "@/components/Tier";
import { Empty, Legend, Notice, Num, Row, Rows, Screen, Section, Stale, clock, dayText, type NextAction, type TierName } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";
import { markOpened, param, type Params } from "@/lib/opened";
import { QuickActions, Sheets, type SheetName } from "./TodayClient";

export const dynamic = "force-dynamic";

/* ----------------------------------------------------------------- Shapes */
// app.today_summary (20261209100000_screens.sql). The new keys are optional
// so the page still renders, as unmeasured, against the older function.

type Night = {
  docked_at: string | null;
  pickups: number | null;
  off_phone_minutes: number | null;
  wake_at: string | null;
  wake_confirmed: boolean | null;
  tier: TierName;
};
type Morning = {
  checkin_at: string | null;
  checkin_id: string | null;
  energy: number | null;
  mode: "peak" | "normal" | "survival";
  mode_tier: TierName;
  defaulted: boolean;
  forced_survival: boolean;
};
type Apps = {
  instagram_minutes: number | null;
  tiktok_minutes: number | null;
  total_minutes: number | null;
  cap_minutes: number;
  opens_since_8pm: number;
  sessions: number;
  flagged_sessions: number;
  tier: TierName;
};
type Steps = { steps: number | null; as_at: string | null; event_id: string | null; tier: TierName };
type Water = { bottles: number | null; tier: TierName };
type CleanToday = { weed: boolean | null; vape: boolean | null; tier: TierName };
type Block = {
  id: string;
  title: string;
  kind: "work" | "learning" | "gym" | "walk" | "winddown" | "other";
  start_local: string;
  end_local: string;
  state: "done" | "skipped" | "now" | "upcoming" | "missed";
  event_id: string | null;
  tier: TierName;
};
type NowCard = { kind: string; title: string; body: string; url: string; block_id?: string };

type Summary = {
  day_key: string;
  events_today: number;
  last_event_at: string | null;
  last_kind: string | null;
  days_on_system: number;
  open_craving: { id: string; occurred_at: string; need: string } | null;
  cravings_today: number;
  as_at?: string;
  night?: Night;
  morning?: Morning;
  apps?: Apps;
  steps?: Steps;
  water?: Water;
  clean_today?: CleanToday;
  blocks?: Block[];
  now_card?: NowCard;
};

// app.clean_summary: only the keys this screen reads.
type CleanSummary = { days_to_quit: number; days_clean: number; today: { weed: boolean | null; vape: boolean | null } };

// app.money_summary (DB2). Read for one line; absent until its migration lands.
type MoneySummary = {
  today: { spent: number | null; unconfirmed: number | null; tier: TierName };
  month: { spent: number | null; unconfirmed: number | null; pace_pct: number | null; days_left: number | null };
  latest?: { id: string }[];
  feeds?: { source: string; as_at: string | null }[];
};

// app.timeline: enough for the strip.
type Segment = { start_at: string; end_at: string; type: string; label: string; tier: TierName; event_ids: string[] };
type Timeline = {
  day_key: string;
  day_start: string;
  day_end: string;
  as_at: string;
  segments: Segment[];
  unknown_gaps: { start_at: string; end_at: string }[];
};

const quitDate = "2026-12-15";
const aud = new Intl.NumberFormat("en-AU", { style: "currency", currency: "AUD" });

function brisbaneHour(d: Date): number {
  return Number(d.toLocaleString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", hour12: false })) % 24;
}

function n(v: number | null | undefined): string | null {
  return v === null || v === undefined ? null : v.toLocaleString("en-AU");
}

function minutesText(m: number): string {
  const h = Math.floor(m / 60);
  const r = m % 60;
  return h ? `${h} h ${r} min` : `${r} min`;
}

// A function that is not on the server yet reads as unmeasured, not as an error.
function isMissing(error: { code?: string; message?: string } | null): boolean {
  return !!error && (error.code === "42883" || error.code === "PGRST202" || /could not find the function|does not exist/i.test(error.message ?? ""));
}

/* ------------------------------------------------------------------ Page */

export default async function Today({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const supabase = await createClient();
  await markOpened(supabase, param(params, "opened"));

  const [summary, clean, money, timeline] = await Promise.all([
    supabase.schema("app").rpc("today_summary"),
    supabase.schema("app").rpc("clean_summary", { p_craving: null }),
    supabase.schema("app").rpc("money_summary"),
    supabase.schema("app").rpc("timeline"),
  ]);
  const s = (summary.data ?? null) as Summary | null;
  const c = (clean.data ?? null) as CleanSummary | null;
  const m = (money.error ? null : money.data) as MoneySummary | null;
  // A coalesced $0.00 before any feed has ever reported is not a measurement.
  const moneySeen = !!m && ((m.latest?.length ?? 0) > 0 || (m.feeds ?? []).some((f) => f.as_at !== null));
  const t = (timeline.error ? null : timeline.data) as Timeline | null;
  const error = summary.error;
  const moneyNote = money.error
    ? isMissing(money.error)
      ? "No money feed on the server yet. Pay with the NAB card and it lands on Money."
      : "Money could not be read. Open Money for the error."
    : null;
  const timelineNote = timeline.error
    ? isMissing(timeline.error)
      ? "The timeline is not on the server yet."
      : "The timeline could not be read."
    : null;

  const now = new Date();
  const hour = brisbaneHour(now);
  const before = s ? s.day_key < quitDate : true;
  const dayKey = s?.day_key ?? "";
  const sheet: SheetName | null = param(params, "checkin") ? "checkin" : param(params, "water") ? "water" : null;

  const night = s?.night;
  const morning = s?.morning;
  const apps = s?.apps;
  const steps = s?.steps;
  const water = s?.water;
  const cleanToday = s?.clean_today ?? (c ? { ...c.today, tier: (c.today.weed === null && c.today.vape === null ? "unmeasured" : "self_reported") as TierName } : undefined);
  const card = s?.now_card ?? fallbackCard(s, before);

  /* Clean row */
  const marks = cleanToday ? [cleanToday.weed, cleanToday.vape] : [null, null];
  const cleanState = marks.some((x) => x === false) ? "bad" : marks.every((x) => x === true) ? "ok" : hour >= 20 || hour < 4 ? "warn" : "muted";
  const markWord = (v: boolean | null) => (v === true ? "clean" : v === false ? "slipped" : "not marked");
  const cleanMeta = cleanToday
    ? `Weed ${markWord(cleanToday.weed)} · nicotine ${markWord(cleanToday.vape)}`
    : "The ledger holds no marks for today";
  const cleanTrailing = c ? (before ? `${c.days_to_quit} day${c.days_to_quit === 1 ? "" : "s"} to go` : `${c.days_clean} day${c.days_clean === 1 ? "" : "s"}`) : undefined;

  /* Morning anchor row */
  const wake = night?.wake_at ?? null;
  const checkedIn = !!morning?.checkin_id;
  const morningMeta = [
    wake ? `Up ${clock(wake)}${night?.wake_confirmed ? ", confirmed" : night?.wake_confirmed === false ? ", not confirmed by steps or water" : ""}` : "No alarm stop logged",
    checkedIn && morning ? `check-in energy ${morning.energy}` : "no check-in",
  ].join(" · ");
  const morningState = wake && checkedIn ? "ok" : wake || checkedIn ? "warn" : hour >= 9 && hour < 20 ? "warn" : "muted";
  const morningTier: TierName = wake ? "measured" : checkedIn ? "self_reported" : "unmeasured";

  /* Movement row */
  const moved = t?.segments.filter((x) => x.type === "gym" || x.type === "walk") ?? [];
  const gymBlock = s?.blocks?.find((b) => (b.kind === "gym" || b.kind === "walk") && b.state === "done");
  const moveBits: string[] = [];
  moveBits.push(steps?.steps != null ? `${n(steps.steps)} steps as at ${clock(steps.as_at!)}` : "No steps reported today");
  if (moved.length) moveBits.push(moved.map((x) => x.label.toLowerCase()).join(", "));
  else if (gymBlock) moveBits.push(`${gymBlock.title.toLowerCase()} done`);
  else moveBits.push("no gym or walk seen");
  const moveState = steps?.steps == null ? "muted" : steps.steps >= 10000 ? "ok" : "warn";

  /* Day mode */
  const modeWord = morning ? morning.mode[0].toUpperCase() + morning.mode.slice(1) : null;
  const modeNote = !morning
    ? "The server has no day mode yet"
    : morning.forced_survival
      ? `Forced by under 6 h off the phone (${night?.off_phone_minutes != null ? minutesText(night.off_phone_minutes) : "unmeasured"})`
      : morning.defaulted
        ? "Defaulted: no morning check-in yet"
        : `From the check-in at ${clock(morning.checkin_at!)}, energy ${morning.energy}`;

  /* Next action */
  const next: NextAction = nextFor(card, s, before);

  return (
    <Screen
      title="Today"
      subtitle={
        <>
          {dayText(now)} · Brisbane · ledger heard <Stale asOf={s?.last_event_at ?? null} now={now} />
        </>
      }
      next={next}
    >
      {error && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {!error && !s && <Notice kind="bad">The ledger answered with nothing. Sign out and back in.</Notice>}

      {/* The Now card */}
      <Link href={card.url} className="block border-t-2 border-ink pt-3 no-underline active:opacity-80">
        <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">
          Now · <span className="normal-case">{clock(now)}</span>
        </p>
        <p className="display mt-2 text-[1.5rem] font-semibold leading-tight text-ink">{card.title}</p>
        <p className="mt-1 text-[15px] leading-snug text-muted">{card.body}</p>
        <p className="mt-2 text-[15px] font-medium text-accent">Open ›</p>
      </Link>
      {before && s?.now_card && card.kind !== "craving" && (
        <p className="mt-3 text-[15px] leading-snug text-muted">
          Quit date Tuesday 15 December. The craving button is live: hold the Action Button to test it.
        </p>
      )}

      {/* The three non-negotiables */}
      <Section title="Non-negotiables">
        <Rows>
          <Row title="Clean" meta={cleanMeta} tier={cleanToday?.tier ?? "unmeasured"} trailing={cleanTrailing} state={cleanState} href="/clean" />
          <Row
            title="Morning anchor"
            meta={morningMeta}
            tier={morningTier}
            trailing={wake ? clock(wake) : undefined}
            state={morningState}
            href={checkedIn || hour >= 14 ? "/timeline" : "/?checkin=1"}
          />
          <Row
            title="Movement"
            meta={moveBits.join(" · ")}
            tier={steps?.tier ?? "unmeasured"}
            trailing={steps?.steps != null ? n(steps.steps)! : undefined}
            state={moveState}
            href="/timeline"
          />
        </Rows>
      </Section>

      {/* Day mode and the night */}
      <Section title="Day mode">
        <div className="grid grid-cols-2 gap-x-4">
          <Num label="Mode" value={modeWord} tier={morning?.mode_tier ?? "unmeasured"} href="/?checkin=1" size="lg" />
          <Num
            label="Off the phone last night"
            value={night?.off_phone_minutes != null ? minutesText(night.off_phone_minutes) : null}
            tier={night?.tier ?? "unmeasured"}
            href="/timeline?day=today"
            size="lg"
          />
        </div>
        <p className="mt-1 text-[14px] leading-snug text-muted">
          {modeNote}
          {night?.docked_at ? ` · docked ${clock(night.docked_at)}${night.pickups ? `, ${night.pickups} pick-up${night.pickups === 1 ? "" : "s"}` : ""}` : ""}
        </p>
      </Section>

      {/* The live timeline strip */}
      <Section title="Timeline" aside={t ? <Stale asOf={t.as_at} now={now} /> : undefined}>
        <Link href="/timeline" className="block no-underline active:opacity-80">
          {t ? <Strip t={t} now={now} /> : <Empty what={timelineNote ?? "No timeline for today."} how="It draws itself from charger, alarm, app and purchase events as they land." />}
          <p className="mt-2 flex items-baseline justify-between text-[14px] text-muted">
            <span>
              {t ? `${t.segments.length} segment${t.segments.length === 1 ? "" : "s"}, ${t.unknown_gaps.length} unknown gap${t.unknown_gaps.length === 1 ? "" : "s"}` : "The day replayed, 4am to now"}
            </span>
            <span className="text-accent">Replay the day ›</span>
          </p>
        </Link>
      </Section>

      {/* Apps */}
      <Section title="Instagram and TikTok">
        <Num value={apps?.total_minutes ?? null} unit={`of ${apps?.cap_minutes ?? 60} min`} tier={apps?.tier ?? "unmeasured"} href="/timeline" size="lg" />
        <p className="mt-1 text-[14px] leading-snug text-muted">
          {apps && apps.tier !== "unmeasured"
            ? `Instagram ${apps.instagram_minutes} · TikTok ${apps.tiktok_minutes} · ${apps.opens_since_8pm} open${apps.opens_since_8pm === 1 ? "" : "s"} since 8pm${apps.flagged_sessions ? ` · ${apps.flagged_sessions} session${apps.flagged_sessions === 1 ? "" : "s"} with no close, capped at 20 min` : ""}`
            : "No app events today. The Opened and Closed automations send them."}
        </p>
      </Section>

      {/* Spending against pace */}
      <Section title="Spent today">
        <Num
          value={m && moneySeen && m.today.spent != null ? aud.format(m.today.spent) : null}
          tier={m?.today.tier ?? "unmeasured"}
          href="/money"
          size="lg"
        />
        <p className="mt-1 text-[14px] leading-snug text-muted">
          {!m
            ? moneyNote ?? "No money feed on the server yet. Pay with the NAB card and it lands on Money."
            : !moneySeen
              ? "No purchase has reached the ledger yet. Pay with the NAB card and watch it land on Money."
              : m.month.pace_pct != null
              ? `Month ${m.month.pace_pct}% of pace${m.month.days_left != null ? `, ${m.month.days_left} days left` : ""}${m.today.unconfirmed ? ` · ${aud.format(m.today.unconfirmed)} not yet confirmed by the bank` : ""}`
              : `Month pace unmeasured: no limit set${m.today.unconfirmed ? ` · ${aud.format(m.today.unconfirmed)} not yet confirmed` : ""}`}
        </p>
      </Section>

      {/* Quick actions, lower half */}
      <Section title="Quick actions" aside={water ? <span className="inline-flex items-center gap-1">water <Tier tier={water.tier} glyphOnly /></span> : undefined}>
        <QuickActions bottles={water?.bottles ?? null} />
      </Section>

      <Legend />

      <Sheets open={sheet} dayKey={dayKey} hour={hour} bottles={water?.bottles ?? null} morningDone={checkedIn} />
    </Screen>
  );
}

/* --------------------------------------------------------------- Helpers */

// When the server has no Now card yet, keep the old behaviour: the open
// craving first, else the quit-date line.
function fallbackCard(s: Summary | null, before: boolean): NowCard {
  if (s?.open_craving) {
    return {
      kind: "craving",
      title: `Craving at ${clock(s.open_craving.occurred_at)}, ${s.open_craving.need}. Did it pass?`,
      body: "Ten minutes. Do one replacement, then answer.",
      url: `/clean?craving=${s.open_craving.id}`,
    };
  }
  return before
    ? { kind: "quiet", title: "Quit date Tuesday 15 December.", body: "The craving button is live: hold the Action Button to test it.", url: "/clean" }
    : { kind: "clean_tap", title: "Mark today clean.", body: "Or hold the Action Button when a craving comes.", url: "/clean" };
}

function nextFor(card: NowCard, s: Summary | null, before: boolean): NextAction {
  switch (card.kind) {
    case "craving":
      return { label: "Answer the craving", href: card.url };
    case "slip":
      return { label: "Open Clean", href: card.url };
    case "clean_tap":
      return { label: "Mark today on Clean", href: card.url };
    case "checkin":
      return { label: "Morning check-in", href: card.url };
    case "water":
      return { label: "Log a bottle", href: card.url };
    case "block":
      return { label: `Now: ${card.title}`, href: card.url };
    case "next_block":
      return { label: card.title, href: card.url };
    default:
      if (!s) return { label: "Reload Today", href: "/" };
      return before ? { label: "Check Setup", href: "/setup" } : { label: "Replay the day", href: "/timeline" };
  }
}

/* ----------------------------------------------------------------- Strip */

const stripColour: Record<string, string> = {
  off_phone: "bg-muted",
  charger: "bg-line",
  app_session: "bg-warn",
  purchase: "bg-accent",
  craving: "bg-bad",
  walk: "bg-ok",
  gym: "bg-ok",
  block: "bg-ok",
  wake: "bg-ink",
  checkin: "bg-ink",
  note: "bg-ink",
  other: "bg-ink",
};

// The day as one bar, 4am to 4am. Spans are blocks; points are 2 px ticks;
// unknown gaps are hatched; the clock is a thin line.
function Strip({ t, now }: { t: Timeline; now: Date }) {
  const start = Date.parse(t.day_start);
  const span = Date.parse(t.day_end) - start;
  const pct = (iso: string) => Math.min(100, Math.max(0, ((Date.parse(iso) - start) / span) * 100));
  const nowPct = Math.min(100, Math.max(0, ((now.getTime() - start) / span) * 100));
  return (
    <div>
      <div className="relative h-8 overflow-hidden rounded-md bg-surface" role="img" aria-label="The day as a bar from 4am to 4am">
        {t.unknown_gaps.map((g, i) => (
          <span
            key={`g${i}`}
            className="absolute inset-y-0 border-y border-dashed border-warn"
            style={{ left: `${pct(g.start_at)}%`, width: `${Math.max(0.5, pct(g.end_at) - pct(g.start_at))}%` }}
          />
        ))}
        {t.segments.map((seg, i) => {
          const l = pct(seg.start_at);
          const w = Math.max(0.6, pct(seg.end_at) - l);
          const point = seg.start_at === seg.end_at;
          return (
            <span
              key={i}
              title={`${seg.label} · ${clock(seg.start_at)}`}
              className={`absolute ${point ? "inset-y-2 rounded-full" : "inset-y-1 rounded-sm"} ${stripColour[seg.type] ?? "bg-ink"}`}
              style={{ left: `${l}%`, width: `${w}%` }}
            />
          );
        })}
        {nowPct > 0 && nowPct < 100 && <span aria-hidden className="absolute inset-y-0 w-px bg-ink" style={{ left: `${nowPct}%` }} />}
      </div>
      <div className="mt-1 flex justify-between font-mono text-[11px] text-muted">
        <span>4am</span>
        <span>noon</span>
        <span>8pm</span>
        <span>4am</span>
      </div>
    </div>
  );
}
