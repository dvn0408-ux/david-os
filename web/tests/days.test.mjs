// The day the screens and the record route choose (seventh pass, finding A
// and the impossible-date nit). Run with: node --test web/tests/days.test.mjs
// Node strips the types from ../src/lib/days.ts as it loads it. Each check
// has a known-bad case: the old rule, which these values must not match.

import { test } from "node:test";
import assert from "node:assert/strict";
import {
  countsFor,
  dayKeyAt,
  dayWords,
  isCalendarDay,
  isSmallHours,
  lastNightDay,
  slipDate,
  slipDefault,
} from "../src/lib/days.ts";

// Brisbane wall time to epoch milliseconds.
const at = (local) => Date.parse(`${local}:00+10:00`);

// Thursday 17 December 2026, 2:00am: the night of Wednesday 16 December is
// still running. Friday 18, 2:00am: Thursday night.
const wed2am = at("2026-12-17T02:00"); // day key 2026-12-16 (Wednesday)
const fri2am = at("2026-12-18T02:00"); // day key 2026-12-17 (Thursday)

test("the day key follows the 4am rule", () => {
  assert.equal(dayKeyAt(at("2026-12-17T03:59")), "2026-12-16");
  assert.equal(dayKeyAt(at("2026-12-17T04:00")), "2026-12-17");
  assert.equal(isSmallHours(wed2am), true);
  assert.equal(isSmallHours(at("2026-12-17T04:00")), false);
});

test("A: between midnight and 4am the slip defaults to the night it happened in", () => {
  assert.equal(slipDefault(fri2am), "now");
  // The slip written with no time lands on the day key of now: Thursday.
  assert.equal(dayKeyAt(fri2am), "2026-12-17");
  // Known-bad: the old default (any hour before noon is "Last night", the day
  // before the day key) put a 2am slip on Wednesday, a day already confirmed.
  const oldMorning = Number(new Date(fri2am + 10 * 3600_000).toISOString().slice(11, 13)) < 12;
  assert.equal(oldMorning, true);
  assert.notEqual(slipDefault(fri2am), "last_night");
});

test("A: 'Last night' between midnight and 4am is tonight, never the night before", () => {
  assert.equal(lastNightDay("2026-12-17", fri2am), "2026-12-17");
  assert.notEqual(lastNightDay("2026-12-17", fri2am), "2026-12-16", "known-bad: the old rule took the day before the day key");
  // After 4am it is the day that ended at 4am.
  assert.equal(lastNightDay("2026-12-18", at("2026-12-18T08:00")), "2026-12-17");
});

test("A: the label says which day it counts for, in plain words", () => {
  assert.equal(countsFor("now", "2026-12-17", fri2am), "Counts for tonight, Thursday.");
  assert.equal(countsFor("last_night", "2026-12-17", fri2am), "Counts for tonight, Thursday.");
  assert.equal(countsFor("last_night", "2026-12-18", at("2026-12-18T08:00")), "Counts for last night, Thursday.");
  assert.equal(countsFor("now", "2026-12-18", at("2026-12-18T14:00")), "Counts for today, Friday.");
  assert.equal(countsFor("day", "2026-12-18", at("2026-12-18T14:00"), "2026-12-15"), "Counts for Tue 15 Dec.");
  // Known-bad: the old label at 2am said "yesterday, the day that ended at 4am".
  assert.doesNotMatch(countsFor("last_night", "2026-12-17", fri2am), /yesterday/i);
});

test("A: the morning defaults are unchanged after 4am", () => {
  assert.equal(slipDefault(at("2026-12-18T04:00")), "last_night");
  assert.equal(slipDefault(at("2026-12-18T11:59")), "last_night");
  assert.equal(slipDefault(at("2026-12-18T12:00")), "now");
  assert.equal(slipDefault(fri2am, "2026-12-15"), "day");
});

test("the words for an open day: never 'last night' for the night before last", () => {
  assert.equal(dayWords("2026-12-16", "2026-12-17", fri2am), "Wed 16 Dec");
  assert.equal(dayWords("2026-12-16", "2026-12-17", at("2026-12-17T09:00")), "last night, Wednesday");
  assert.equal(dayWords("2026-12-17", "2026-12-17", at("2026-12-17T20:00")), "tonight, Thursday");
});

test("impossible dates are refused, as /api/record does", () => {
  assert.equal(isCalendarDay("2026-12-17"), true);
  assert.equal(isCalendarDay("2028-02-29"), true);
  assert.equal(isCalendarDay("2026-02-30"), false);
  assert.equal(isCalendarDay("2026-13-01"), false);
  assert.equal(isCalendarDay("2027-02-29"), false);
  assert.equal(isCalendarDay("17-12-2026"), false);
  assert.equal(isCalendarDay(20261217), false);
  // Known-bad: the old check (pattern plus Date.parse) took 2026-02-30.
  const old = (v) => /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v));
  assert.equal(old("2026-02-30"), true);
});

test("eighth pass: 'Just now' sends the day the form showed when it opened", () => {
  // Opened at 3:58am on Friday 18 December: the form reads "Counts for
  // tonight, Thursday". Saved at 4:02am.
  const opened = at("2026-12-18T03:58");
  const saved = at("2026-12-18T04:02");
  const dayKey = dayKeyAt(opened);
  assert.equal(dayKey, "2026-12-17");
  assert.equal(countsFor("now", dayKey, opened), "Counts for tonight, Thursday.");
  assert.equal(slipDate("now", dayKey, opened), "2026-12-17");
  // Known-bad: with no date the server stamps the save time, and the slip
  // lands on Friday, a day the form never showed.
  assert.equal(dayKeyAt(saved), "2026-12-18");
  assert.notEqual(slipDate("now", dayKey, opened), dayKeyAt(saved));
  // The other choices: "Last night" and a named day are fixed too; a picked
  // time sends no date (the time decides).
  assert.equal(slipDate("last_night", dayKey, opened), "2026-12-17");
  assert.equal(slipDate("last_night", "2026-12-18", at("2026-12-18T08:00")), "2026-12-17");
  assert.equal(slipDate("day", dayKey, opened, "2026-12-15"), "2026-12-15");
  assert.equal(slipDate("pick", dayKey, opened), undefined);
  // An ordinary afternoon: "Just now" is today.
  assert.equal(slipDate("now", "2026-12-18", at("2026-12-18T14:00")), "2026-12-18");
});
