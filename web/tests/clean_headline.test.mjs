// Clean's headline in every state (DECISIONS 9 Dec, premortem decision 2).
// Run with: node --test web/tests/clean_headline.test.mjs
// Node strips the types from ../src/app/clean/headline.ts as it loads it.
// Each state has a known-bad case: the big number is never 0, and a silent
// day never grows it.

import { test } from "node:test";
import assert from "node:assert/strict";
import { answered, headline, priceText, runText, rungWhen } from "../src/app/clean/headline.ts";

const base = {
  quit: { started: true, last_use_at: "2026-12-10T21:00:00+10:00", tier: "self_reported" },
  pre_quit: false,
  day: 4,
  slipped_today: false,
  last_slip: null,
  headline: { confirmed: 2, answered: 2, of: 3, open: 1 },
  record: { passed: 0 },
};
const s = (over) => ({ ...base, ...over, headline: { ...base.headline, ...(over.headline ?? {}) }, record: { ...base.record, ...(over.record ?? {}) } });

test("confirmed days are the big number, self-reported", () => {
  const h = headline(s({}));
  assert.equal(h.value, 2);
  assert.equal(h.tier, "self_reported");
  // Known-bad: the day count (4, with a day unanswered) is not the headline.
  assert.notEqual(h.value, 4);
});

test("no data: a word, never 0", () => {
  const h = headline(s({ quit: { started: false, last_use_at: null, tier: "derived" }, pre_quit: true, day: null, headline: { confirmed: 0, answered: 0, of: 0, open: 0 } }));
  assert.equal(h.value, "Not started");
  assert.equal(h.tier, "unmeasured");
  assert.notEqual(h.value, 0);
});

test("pre-quit, the night of the last use", () => {
  const h = headline(s({ pre_quit: true, day: null, headline: { confirmed: 0, answered: 0, of: 0, open: 0 } }));
  assert.equal(h.value, "Day 1 at 4am");
  assert.equal(h.label, "Last use 9:00pm");
  assert.notEqual(h.value, 0);
});

test("day 1: the day count until a day is confirmed", () => {
  const h = headline(s({ day: 1, headline: { confirmed: 0, answered: 0, of: 0, open: 0 } }));
  assert.equal(h.value, "Day 1");
  assert.equal(h.tier, "derived");
  assert.equal(h.note, "Today is confirmed tomorrow morning.");
  assert.notEqual(h.value, 0);
});

test("days open with nothing confirmed ask for the answers", () => {
  const h = headline(s({ day: 3, headline: { confirmed: 0, answered: 0, of: 2, open: 2 } }));
  assert.equal(h.value, "Day 3");
  assert.equal(h.note, "Answer the 2 open days to confirm them.");
});

test("after a slip the confirmed days stay the headline", () => {
  const h = headline(s({ day: null, slipped_today: true, last_slip: { at: "2026-12-13T14:00:00+10:00" } }));
  assert.equal(h.value, 2);
  assert.match(h.note, /stay/);
});

test("a slip with nothing confirmed leads with cravings beaten, else Tomorrow counts; never 0", () => {
  const a = headline(s({ day: null, slipped_today: true, last_slip: { at: "2026-12-11T20:00:00+10:00" }, headline: { confirmed: 0, answered: 0, of: 0, open: 0 }, record: { passed: 3 } }));
  assert.equal(a.value, 3);
  assert.equal(a.label, "Slip logged 8:00pm");
  const b = headline(s({ day: null, slipped_today: true, last_slip: { at: "2026-12-11T20:00:00+10:00" }, headline: { confirmed: 0, answered: 0, of: 0, open: 0 } }));
  assert.equal(b.value, "Tomorrow counts");
  assert.notEqual(b.value, 0);
  // Known-bad: no "Day 1 again", no day count on the slip path.
  assert.doesNotMatch(String(b.value), /Day/);
});

test("answered N of M, and nothing when nothing has ended", () => {
  assert.deepEqual(answered({ confirmed: 2, answered: 2, of: 3, open: 1 }), { value: "2 of 3", unit: "days" });
  assert.equal(answered({ confirmed: 0, answered: 0, of: 0, open: 0 }), null);
});

test("runs restart at 1 after their own slip and never show 0", () => {
  assert.equal(runText({ start: "2026-12-11", day: 4, slipped_today: false, last_slip_day: null, tier: "derived" }, false), "Day 4");
  assert.equal(runText({ start: "2026-12-14", day: null, slipped_today: true, last_slip_day: "2026-12-13", tier: "derived" }, false), "Restarts tomorrow");
  assert.equal(runText({ start: null, day: null, slipped_today: false, last_slip_day: null, tier: "derived" }, true), null);
});

test("the reward clock in words", () => {
  assert.deepEqual(rungWhen("72h", { from: "2026-12-10T21:00:00+10:00", due: "2026-12-13T21:00:00+10:00", reached: false, tier: "derived" }, true),
    { text: "Sun 13 Dec, about 9:00pm", tier: "derived" });
  assert.equal(rungWhen("72h", null, false).text, "Counts from Last one done");
  assert.equal(rungWhen("day30", { goal: 30, reached: false, reached_on: null, earliest: "2027-01-09", answer_open: false, tier: "derived" }, true).text,
    "Sat 9 Jan at the earliest");
  assert.equal(rungWhen("day30", { goal: 30, reached: true, reached_on: "2027-01-09", earliest: null, answer_open: false, tier: "derived" }, true).text,
    "Reached Sat 9 Jan");
  assert.equal(rungWhen("day30", { goal: 30, reached: false, reached_on: null, earliest: null, answer_open: true, tier: "derived" }, true).text,
    "Answer the open days: they reach it");
  assert.equal(priceText(2200), "about $2,200");
  assert.equal(priceText(null), null);
});
