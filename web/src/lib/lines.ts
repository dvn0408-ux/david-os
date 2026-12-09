// Small pure helpers for the day layer on Today and the cash question's
// "Not normal" (20261209230000_day_layer.sql). No imports: Node runs
// web/tests/lines.test.mjs on this file as it stands.

const HOUR = 3600_000;

/** "19:45" to "7:45pm", "19:00" to "7pm", "00:30" to "12:30am". Anything else is returned as it came. */
export function hhmm(v: string): string {
  const m = /^([01]\d|2[0-3]):([0-5]\d)$/.exec(v);
  if (!m) return v;
  const h = Number(m[1]);
  const min = Number(m[2]);
  return `${h % 12 || 12}${min ? `:${String(min).padStart(2, "0")}` : ""}${h < 12 ? "am" : "pm"}`;
}

/** A slip form's ?at=: Brisbane wall time YYYY-MM-DDTHH:MM, a real moment, not after now. */
export function slipAtOk(at: string | undefined, nowMs: number): at is string {
  if (!at || !/^\d{4}-\d{2}-\d{2}T([01]\d|2[0-3]):[0-5]\d$/.test(at)) return false;
  const t = Date.parse(`${at}:00+10:00`);
  if (Number.isNaN(t)) return false;
  // Date.parse rolls 2026-02-30 over to March: rebuild and compare.
  if (new Date(t + 10 * HOUR).toISOString().slice(0, 16) !== at) return false;
  return t <= nowMs;
}

/** Where an answer may lead after it is written: only the app's own slip form. */
export function answerOpen(open: unknown): string | null {
  return typeof open === "string" && /^\/clean\?slip=1(&[a-z]+=[0-9A-Za-z:-]+)*$/.test(open) ? open : null;
}
