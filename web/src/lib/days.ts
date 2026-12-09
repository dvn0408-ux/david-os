// Days the way the ledger counts them: Brisbane wall time (UTC+10 all year,
// no daylight saving) and the 4am-to-4am day. Pure functions of a clock, so
// the screens and the record route choose the same day, and
// web/tests/days.test.mjs proves each one with a known-bad case. No imports:
// Node runs the tests on this file as it stands.

const HOUR = 3600_000;

/** Brisbane wall time now, as a datetime-local value: YYYY-MM-DDTHH:MM. */
export function brisbaneLocal(nowMs: number): string {
  return new Date(nowMs + 10 * HOUR).toISOString().slice(0, 16);
}

/** The 4am-to-4am day a moment falls in, as YYYY-MM-DD. */
export function dayKeyAt(nowMs: number): string {
  return new Date(nowMs + 6 * HOUR).toISOString().slice(0, 10);
}

/** After midnight and before 4am: the calendar has moved on, the day has not. */
export function isSmallHours(nowMs: number): boolean {
  return Number(brisbaneLocal(nowMs).slice(11, 13)) < 4;
}

/** A real calendar day, YYYY-MM-DD: 2026-02-30 and 2026-13-01 are not. */
export function isCalendarDay(v: unknown): v is string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const [y, m, d] = v.split("-").map(Number);
  const t = new Date(Date.UTC(y, m - 1, d));
  return t.getUTCFullYear() === y && t.getUTCMonth() === m - 1 && t.getUTCDate() === d;
}

export function dayBefore(day: string): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
}

// Spelled out here, not by toLocaleDateString: its punctuation differs between
// the server, Safari and Node ("Wed 16 Dec" or "Wed, 16 Dec").
const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function weekday(day: string): string {
  return DAYS[new Date(`${day}T12:00:00Z`).getUTCDay()];
}

function shortDate(day: string): string {
  const d = new Date(`${day}T12:00:00Z`);
  return `${DAYS[d.getUTCDay()].slice(0, 3)} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}`;
}

/**
 * The night a "Last night" tap means. From 4am to midnight it is the day that
 * ended at 4am; between midnight and 4am it is the night still running, which
 * is today's 4am day (dayKey), never the one before it.
 */
export function lastNightDay(dayKey: string, nowMs: number): string {
  return isSmallHours(nowMs) ? dayKey : dayBefore(dayKey);
}

export type SlipWhen = "now" | "last_night" | "pick" | "day";

/**
 * The slip form's default. Before 4am, "Just now": the slip lands on the
 * night it happened in. From 4am to noon, "Last night". After noon, "Just
 * now". A named day (?date=) always wins.
 */
export function slipDefault(nowMs: number, namedDay?: string): SlipWhen {
  if (namedDay) return "day";
  if (isSmallHours(nowMs)) return "now";
  return Number(brisbaneLocal(nowMs).slice(11, 13)) < 12 ? "last_night" : "now";
}

/**
 * A day in plain words, from where he stands: "tonight, Thursday" (today's
 * 4am day, before 4am or from 6pm), "today, Thursday", "last night,
 * Wednesday" (the day before, after 4am), else "Tue 15 Dec".
 */
export function dayWords(day: string, dayKey: string, nowMs: number): string {
  const hour = Number(brisbaneLocal(nowMs).slice(11, 13));
  if (day === dayKey) return `${isSmallHours(nowMs) || hour >= 18 ? "tonight" : "today"}, ${weekday(day)}`;
  if (day === dayBefore(dayKey) && !isSmallHours(nowMs)) return `last night, ${weekday(day)}`;
  return shortDate(day);
}

/**
 * The day the slip form sends, fixed when the form opened (eighth pass).
 * "Just now" names the 4am day the form opened in, so a form that read
 * "Counts for tonight, Thursday" at 3:58 and is saved at 4:02 still lands on
 * Thursday; with no date the server would stamp the save time, Friday.
 * "Last night" and a named day are fixed the same way. "Pick the time"
 * sends the time instead, and no date.
 */
export function slipDate(when: SlipWhen, dayKey: string, openedAt: number, namedDay?: string): string | undefined {
  if (when === "now") return dayKeyAt(openedAt);
  if (when === "last_night") return lastNightDay(dayKey, openedAt);
  if (when === "day") return namedDay;
  return undefined;
}

/**
 * The time the slip form sends as occurred_at (finding 4). "Just now" sends
 * the moment the form opened, with the date of that 4am day (slipDate), so
 * the slip has its own time: its 72 hours run from it, and a use after the
 * last use at 1:35am is counted. "Pick the time" sends the picked Brisbane
 * wall time. "Last night" and a named day send no time: only the day is known.
 */
export function slipAt(when: SlipWhen, openedAt: number, picked?: string): string | undefined {
  if (when === "now") return `${new Date(openedAt + 10 * HOUR).toISOString().slice(0, 19)}+10:00`;
  if (when === "pick" && picked) return `${picked}:00+10:00`;
  return undefined;
}

/**
 * A slip that carries both a date and its own time must name the 4am day that
 * time falls in. The record route refuses one that does not, then marks the
 * line time_known.
 */
export function slipDayMatches(date: string | undefined, atMs: number): boolean {
  return date === undefined || date === dayKeyAt(atMs);
}

/** The sentence under the slip form's "When" chips: which day the slip counts for. */
export function countsFor(when: SlipWhen, dayKey: string, nowMs: number, namedDay?: string): string {
  if (when === "now") return `Counts for ${dayWords(dayKey, dayKey, nowMs)}.`;
  if (when === "last_night") return `Counts for ${dayWords(lastNightDay(dayKey, nowMs), dayKey, nowMs)}.`;
  if (when === "day" && namedDay) return `Counts for ${dayWords(namedDay, dayKey, nowMs)}.`;
  return "Counts for the 4am-to-4am day that time falls in.";
}
