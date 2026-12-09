// Clean's headline, the two runs and the reward clock as words (DECISIONS
// 9 Dec, premortem decision 2). Pure functions of the summary, so the states
// are tested without a browser: web/tests/clean_headline.test.mjs.
//
// The big number is total confirmed clean days. It is never a big 0: before
// the first confirmed day the headline is a word or the day count, and after
// a slip with nothing confirmed it leads with the cravings beaten, or with
// "Tomorrow counts". The runs restart at 1 after their own slip; on the slip
// day a run says "Restarts tomorrow", never 0.

export type Tier = "measured" | "derived" | "self_reported" | "estimated" | "unmeasured";

export type Run = { start: string | null; day: number | null; slipped_today: boolean; last_slip_day: string | null; tier: "derived" };

export type Rung72 = { from: string; due: string; reached: boolean; tier: "derived" } | null;
export type RungDays = {
  goal: number;
  reached: boolean;
  reached_on: string | null;
  earliest: string | null;
  answer_open: boolean;
  tier: "derived";
} | null;

export type HeadlineInput = {
  quit: { started: boolean; last_use_at: string | null; tier: "self_reported" | "derived" };
  pre_quit: boolean;
  day: number | null;
  slipped_today: boolean;
  last_slip: { at: string } | null;
  headline: { confirmed: number; answered: number; of: number; open: number };
  record: { passed: number };
};

export type Headline = {
  /** A number to show large, or a short phrase in its place. */
  value: string | number;
  unit?: string;
  label: string;
  tier: Tier;
  href: string;
  /** One quiet line under it, or null. */
  note: string | null;
};

/** A Brisbane clock time, "9:14pm". */
export function clockText(iso: string): string {
  return new Date(iso)
    .toLocaleTimeString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", minute: "2-digit" })
    .replace(/\s/g, "")
    .toLowerCase();
}

/** A Brisbane day, "Sun 13 Dec". A bare date is read as that calendar day. */
export function dayLabel(isoOrDate: string): string {
  const d = /^\d{4}-\d{2}-\d{2}$/.test(isoOrDate) ? new Date(`${isoOrDate}T12:00:00+10:00`) : new Date(isoOrDate);
  const parts = new Intl.DateTimeFormat("en-AU", { timeZone: "Australia/Brisbane", weekday: "short", day: "numeric", month: "short" }).formatToParts(d);
  const part = (t: string) => parts.find((x) => x.type === t)?.value ?? "";
  return `${part("weekday")} ${part("day")} ${part("month")}`;
}

function plural(n: number, one: string, many: string): string {
  return n === 1 ? one : many;
}

export function headline(s: HeadlineInput): Headline {
  const h = s.headline;
  if (h.confirmed > 0) {
    return {
      value: h.confirmed,
      unit: plural(h.confirmed, "clean day", "clean days"),
      label: "Confirmed",
      tier: "self_reported",
      href: "/clean#ask",
      note: s.slipped_today ? "They stay. A slip never takes them away." : null,
    };
  }
  if (!s.quit.started && s.pre_quit) {
    return {
      value: "Not started",
      label: "Clean days, confirmed",
      tier: "unmeasured",
      href: "/clean#quit",
      note: "It starts when you tap Last one done.",
    };
  }
  if (s.pre_quit) {
    return {
      value: "Day 1 at 4am",
      label: s.quit.last_use_at ? `Last use ${clockText(s.quit.last_use_at)}` : "Last one done",
      tier: s.quit.tier,
      href: "/clean#quit",
      note: "The first clean day is confirmed the morning after it.",
    };
  }
  if (s.slipped_today || s.day === null) {
    if (s.record.passed > 0) {
      return {
        value: s.record.passed,
        unit: plural(s.record.passed, "craving beaten", "cravings beaten"),
        label: s.last_slip ? `Slip logged ${clockText(s.last_slip.at)}` : "Slip logged",
        tier: "self_reported",
        href: "/clean#cravings",
        note: "Tomorrow counts.",
      };
    }
    return {
      value: "Tomorrow counts",
      label: s.last_slip ? `Slip logged ${clockText(s.last_slip.at)}` : "Slip logged",
      tier: "self_reported",
      href: "/clean#slips",
      note: "One slip is data.",
    };
  }
  return {
    value: `Day ${s.day}`,
    label: "Clean days, confirmed: none yet",
    tier: "derived",
    href: "/clean#ask",
    note:
      h.open > 0
        ? `Answer ${h.open === 1 ? "the open day" : `the ${h.open} open days`} to confirm ${h.open === 1 ? "it" : "them"}.`
        : "Today is confirmed tomorrow morning.",
  };
}

/** Answered "5 of 6" days, or null when nothing has ended yet (never "0 of 0"). */
export function answered(h: HeadlineInput["headline"]): { value: string; unit: string } | null {
  if (h.of <= 0) return null;
  return { value: `${h.answered} of ${h.of}`, unit: h.of === 1 ? "day" : "days" };
}

/** A run as the screen says it: "Day 12", "Restarts tomorrow", or null before Day 1. */
export function runText(r: Run | null | undefined, preQuit: boolean): string | null {
  if (!r || preQuit) return null;
  if (r.day !== null) return `Day ${r.day}`;
  if (r.slipped_today) return "Restarts tomorrow";
  return null;
}

/** "about $1,250". */
export function priceText(aud: number | null | undefined): string | null {
  if (aud === null || aud === undefined || !Number.isFinite(aud)) return null;
  return `about $${aud.toLocaleString("en-AU")}`;
}

/** When a rung falls, in words. started: a "Last one done" line exists. */
export function rungWhen(rung: string, clock: Rung72 | RungDays, started: boolean): { text: string; tier: Tier } {
  if (rung === "72h") {
    const c = clock as Rung72;
    if (!c) return { text: started ? "Counts from the last use" : "Counts from Last one done", tier: "unmeasured" };
    if (c.reached) return { text: `Reached ${dayLabel(c.due)}, ${clockText(c.due)}`, tier: "derived" };
    return { text: `${dayLabel(c.due)}, about ${clockText(c.due)}`, tier: "derived" };
  }
  const c = clock as RungDays;
  if (!c) return { text: "Counts from Day 1", tier: "unmeasured" };
  if (c.reached && c.reached_on) return { text: `Reached ${dayLabel(c.reached_on)}`, tier: "derived" };
  if (c.answer_open) return { text: "Answer the open days: they reach it", tier: "derived" };
  if (c.earliest) return { text: `${dayLabel(c.earliest)} at the earliest`, tier: "derived" };
  return { text: started ? "Counts from Day 1" : "Counts from Last one done", tier: "unmeasured" };
}
