// The day layer's small helpers (review of 20261209230000_day_layer.sql,
// findings 6 and 8). Run with: node --test web/tests/lines.test.mjs
// Each check has a known-bad case.

import { test } from "node:test";
import assert from "node:assert/strict";
import { answerOpen, hhmm, slipAtOk } from "../src/lib/lines.ts";

test("hhmm: the outing's start and dock times in his words", () => {
  assert.equal(hhmm("19:45"), "7:45pm");
  assert.equal(hhmm("23:30"), "11:30pm");
  assert.equal(hhmm("19:00"), "7pm");
  assert.equal(hhmm("00:30"), "12:30am");
  assert.equal(hhmm("12:05"), "12:05pm");
  // Known-bad: a 24-hour time shown as it came, or 12 shown as 0.
  assert.notEqual(hhmm("19:45"), "19:45");
  assert.notEqual(hhmm("00:30"), "0:30am");
  assert.equal(hhmm("25:00"), "25:00", "not a time: returned untouched, never a wrong clock");
});

test("slipAtOk: Not normal opens the slip form at the cash's time, never a time that is not one", () => {
  const now = Date.parse("2027-02-22T08:00:00+10:00");
  assert.equal(slipAtOk("2027-02-21T14:10", now), true);
  // Known-bad: a future time, an impossible day, a bad hour, a missing value.
  assert.equal(slipAtOk("2027-02-22T09:00", now), false);
  assert.equal(slipAtOk("2027-02-30T10:00", now), false);
  assert.equal(slipAtOk("2027-02-21T24:10", now), false);
  assert.equal(slipAtOk(undefined, now), false);
  assert.equal(slipAtOk("2027-02-21", now), false);
});

test("answerOpen: an answer leads only to the app's slip form", () => {
  assert.equal(answerOpen("/clean?slip=1&date=2027-02-21&at=2027-02-21T14:10"), "/clean?slip=1&date=2027-02-21&at=2027-02-21T14:10");
  assert.equal(answerOpen("/clean?slip=1&date=2027-02-20"), "/clean?slip=1&date=2027-02-20");
  // Known-bad: anywhere else.
  assert.equal(answerOpen("https://example.com/clean?slip=1"), null);
  assert.equal(answerOpen("//example.com"), null);
  assert.equal(answerOpen("/clean?slip=1&next=https://x"), null);
  assert.equal(answerOpen(undefined), null);
});
