-- Clean's headline (DECISIONS 9 Dec, premortem decision 2): total confirmed
-- clean days as the big number, "answered N of M" beside it, weed and
-- nicotine as two runs, the current run below; slip.logged substance
-- nicotine (vape is nicotine, other is weed, an unnamed slip ends both runs
-- until it is named); a use after the last use and before Day 1 counted; the
-- out list on the night of the last use only; the reward menu, its clock and
-- his picks as ledger lines. Every check has a known-bad fixture.
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(111);

-- David, the phone and the owner setting.
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-00000000d0d0', 'test@example.com', now());
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'iphone-17-pro', 'iphone', repeat('a', 64));
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');
update nudge.rule set enabled = false;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';

create function pg_temp.phone(kind text, at text, payload jsonb default '{}') returns uuid language sql as $$
  select (ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.rec(kind text, payload jsonb, at text) returns jsonb language sql as $$
  select app.record(kind, payload, at::timestamptz) $$;
create function pg_temp.cs(at text) returns jsonb language sql as $$ select app.clean_summary(null, at::timestamptz) $$;
-- The morning answer for a day, at 7:31 the next morning.
create function pg_temp.ok(day text) returns jsonb language sql as $$
  select app.record('clean.status', jsonb_build_object('substance', 'both', 'clean', true, 'date', day, 'via', 'ask', 'client', 'iphone'),
                    ((day::date + 1)::text || 'T07:31:00+10:00')::timestamptz) $$;
-- The quit, case B: last use 9pm Thursday 10 December, said in chat at 9:30pm. Day 1 is Friday 11.
create function pg_temp.quit() returns jsonb language sql as $$
  select ops.record_quit_start('2026-12-10T21:00:00+10:00', '2026-12-10T21:30:00+10:00') $$;
create function pg_temp.rung(j jsonb, r text) returns jsonb language sql as $$
  select x from jsonb_array_elements(j -> 'rewards') x where x ->> 'rung' = r $$;

-- ---------------------------------------------------------------------------
-- Scenarios, each on an empty ledger inside a savepoint; what it reads is
-- kept in a variable and checked after the rollback.

-- H0: before Day 1, the night of the last use.
savepoint h0;
select pg_temp.cs('2026-12-10T20:00:00+10:00')::text as h0_before_line \gset
select pg_temp.quit();
select pg_temp.cs('2026-12-10T22:00:00+10:00')::text as h0 \gset
select pg_temp.cs('2026-12-11T03:59:00+10:00')::text as h0_small \gset
select pg_temp.cs('2026-12-11T04:00:00+10:00')::text as h0_day1 \gset
select pg_temp.cs('2026-12-11T09:00:00+10:00')::text as h0_day1_9am \gset
rollback to savepoint h0;

-- H1: Friday 11 and Saturday 12 answered clean, Sunday 13 not answered, read Monday 14 at 9am.
savepoint h1;
select pg_temp.quit();
select pg_temp.ok('2026-12-11');
select pg_temp.ok('2026-12-12');
select pg_temp.cs('2026-12-14T09:00:00+10:00')::text as h1 \gset
rollback to savepoint h1;

-- H2: Friday 11 clean; a nicotine slip at 8pm Saturday 12 from the slip form; Sunday 13 clean; read Monday 14 at 9am.
savepoint h2;
select pg_temp.quit();
select pg_temp.ok('2026-12-11');
select pg_temp.rec('slip.logged', '{"substance":"nicotine","via":"clean","client":"iphone"}', '2026-12-12T20:00:00+10:00')::text as h2_rec \gset
select pg_temp.ok('2026-12-13');
select pg_temp.cs('2026-12-14T09:00:00+10:00')::text as h2 \gset
rollback to savepoint h2;

-- H3: older lines. Friday 11 clean; Saturday 12 answered "Slipped" on the phone (substance unknown); read Sunday 13 at 9am.
savepoint h3;
select pg_temp.quit();
select pg_temp.ok('2026-12-11');
select pg_temp.phone('slip.logged', '2026-12-13T07:31:00+10:00', '{"substance":"unknown","date":"2026-12-12","via":"ask"}');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h3 \gset
rollback to savepoint h3;
-- H3v: the same with an older "vape" slip.
savepoint h3v;
select pg_temp.quit();
select pg_temp.ok('2026-12-11');
select pg_temp.rec('slip.logged', '{"substance":"vape","date":"2026-12-12","via":"clean"}', '2026-12-13T07:31:00+10:00');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h3v \gset
rollback to savepoint h3v;
-- H3o: "other" with no date, at 8pm Saturday.
savepoint h3o;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"other"}', '2026-12-12T20:00:00+10:00');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h3o \gset
rollback to savepoint h3o;
-- H3b: a "both" mark that said slipped, for Saturday 12.
savepoint h3b;
select pg_temp.quit();
select pg_temp.phone('clean.status', '2026-12-13T07:31:00+10:00', '{"substance":"both","clean":false,"date":"2026-12-12","via":"ask"}');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h3b \gset
rollback to savepoint h3b;
-- H3n: an unknown slip, then named nicotine (the new line, then the unknown corrected).
savepoint h3n;
select pg_temp.quit();
select pg_temp.ok('2026-12-11');
select pg_temp.phone('slip.logged', '2026-12-13T07:31:00+10:00', '{"substance":"unknown","date":"2026-12-12","via":"ask"}') as h3n_unknown \gset
select pg_temp.rec('slip.logged', '{"substance":"nicotine","date":"2026-12-12","via":"which"}', '2026-12-13T08:00:00+10:00');
select pg_temp.rec('slip.corrected', jsonb_build_object('slip_id', :'h3n_unknown', 'reason', 'Named: nicotine'), '2026-12-13T08:00:05+10:00');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h3n \gset
rollback to savepoint h3n;

-- H9: the pen-out night. Last use 9pm Thursday 10 (said 9:30pm), then a use at
-- 1:30am, before the 4am that starts Day 1; read noon Friday 11.
savepoint h9;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean"}', '2026-12-11T01:30:00+10:00');
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h9 \gset
rollback to savepoint h9;
-- H9b: known-bad for the window: a slip logged before the last use is not a later use.
savepoint h9b;
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean"}', '2026-12-10T20:00:00+10:00');
select pg_temp.quit();
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h9b \gset
rollback to savepoint h9b;
-- Finding 4: the slip form's real lines, as /api/record writes them.
-- H10: "Just now", the form opened at 1:35am Friday 11: the date of that 4am
-- day (Thursday 10) and the moment it opened, marked time_known.
savepoint h10;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","date":"2026-12-10","via":"clean","client":"iphone","time_known":true}', '2026-12-11T01:35:00+10:00');
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h10 \gset
rollback to savepoint h10;
-- H10b: known-bad: the line the form wrote before (the date, no time) is a day-only slip.
savepoint h10b;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","date":"2026-12-10","via":"clean","client":"iphone"}', '2026-12-11T01:35:00+10:00');
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h10b \gset
rollback to savepoint h10b;
-- H11: "Just now" at 3pm Saturday 12; read 9am Sunday 13.
savepoint h11;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","date":"2026-12-12","via":"clean","client":"iphone","time_known":true}', '2026-12-12T15:00:00+10:00');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h11 \gset
rollback to savepoint h11;
-- H11b: known-bad: the same without its time.
savepoint h11b;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","date":"2026-12-12","via":"clean","client":"iphone"}', '2026-12-12T15:00:00+10:00');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h11b \gset
rollback to savepoint h11b;
-- H12: "Last night", the form's default at 8:10am Friday 11: Thursday 10, no
-- time (the route sends none; the line is stamped 8:10am).
savepoint h12;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","date":"2026-12-10","via":"clean","client":"iphone"}', '2026-12-11T08:10:00+10:00');
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h12 \gset
rollback to savepoint h12;
-- H12b: known-bad: a day-only Thursday slip logged at 8pm, before the 9pm last use, was that use.
savepoint h12b;
select pg_temp.rec('slip.logged', '{"substance":"weed","date":"2026-12-10","via":"clean","client":"iphone"}', '2026-12-10T20:00:00+10:00');
select pg_temp.quit();
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h12b \gset
rollback to savepoint h12b;
-- H13: "Pick the time" 1:30am, as the route writes it now (no date, time_known).
savepoint h13;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean","client":"iphone","time_known":true}', '2026-12-11T01:30:00+10:00');
select pg_temp.cs('2026-12-11T12:00:00+10:00')::text as h13 \gset
rollback to savepoint h13;

-- H4: Friday 11 and Saturday 12 clean, a weed slip at 2pm Sunday 13, read 3pm Sunday.
savepoint h4;
select pg_temp.quit();
select pg_temp.ok('2026-12-11');
select pg_temp.ok('2026-12-12');
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean"}', '2026-12-13T14:00:00+10:00');
select pg_temp.cs('2026-12-13T15:00:00+10:00')::text as h4 \gset
rollback to savepoint h4;
-- H4z: a slip at 8pm on Day 1, read 9pm: nothing confirmed yet.
savepoint h4z;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean"}', '2026-12-11T20:00:00+10:00');
select pg_temp.cs('2026-12-11T21:00:00+10:00')::text as h4z \gset
rollback to savepoint h4z;

-- H5: 30 clean days. Every day from Friday 11 December to Saturday 9 January answered, read Sunday 10 January at 9am.
-- H5o: the same with Saturday 9 January not answered yet.
savepoint h5;
select pg_temp.quit();
select count(pg_temp.ok(d::date::text)) from generate_series('2026-12-11'::date, '2027-01-08'::date, interval '1 day') d;
select pg_temp.cs('2027-01-10T09:00:00+10:00')::text as h5o \gset
select pg_temp.ok('2027-01-09');
select pg_temp.cs('2027-01-10T09:00:00+10:00')::text as h5 \gset
rollback to savepoint h5;

-- H6: a slip on day 2 (Saturday 12, 8pm) moves the 72-hour mark to 72 hours after it.
savepoint h6;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed"}', '2026-12-12T20:00:00+10:00');
select pg_temp.cs('2026-12-13T09:00:00+10:00')::text as h6 \gset
rollback to savepoint h6;
-- H6l: a slip after the 72 hours (Tuesday 15) leaves the mark reached.
savepoint h6l;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed"}', '2026-12-15T20:00:00+10:00');
select pg_temp.cs('2026-12-16T09:00:00+10:00')::text as h6l \gset
rollback to savepoint h6l;
-- H6t: a slip at 11pm Sunday 13, after the 72 hours ended at 9pm the same 4am day: still reached at 9pm.
savepoint h6t;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed"}', '2026-12-13T23:00:00+10:00');
select pg_temp.cs('2026-12-14T09:00:00+10:00')::text as h6t \gset
rollback to savepoint h6t;
-- H6n: a slip named only by its day (Sunday 13, the 72 hours' last day): the mark runs from 4am Monday 14.
savepoint h6n;
select pg_temp.quit();
select pg_temp.phone('slip.logged', '2026-12-14T07:31:00+10:00', '{"substance":"unknown","date":"2026-12-13","via":"ask"}');
select pg_temp.cs('2026-12-14T09:00:00+10:00')::text as h6n \gset
rollback to savepoint h6n;

-- H7: out list after a slip and a new "Last one done" days later; and a test tap voided the day before.
savepoint h7;
select pg_temp.quit();
select pg_temp.rec('slip.logged', '{"substance":"weed"}', '2026-12-20T20:00:00+10:00');
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-20T21:00:00+10:00","client":"iphone"}', '2026-12-20T21:30:00+10:00');
select pg_temp.cs('2026-12-20T22:00:00+10:00')::text as h7 \gset
rollback to savepoint h7;
savepoint h7v;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00') -> 'ids' ->> 0 as h7v_tap \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'h7v_tap'), '2026-12-09T20:01:00+10:00');
select pg_temp.quit();
select pg_temp.cs('2026-12-10T22:00:00+10:00')::text as h7v \gset
rollback to savepoint h7v;
-- H7m: said in chat the next morning (last use 11pm Thursday, said 8am Friday): the list shows that day.
savepoint h7m;
select ops.record_quit_start('2026-12-10T23:00:00+10:00', '2026-12-11T08:00:00+10:00');
select pg_temp.cs('2026-12-11T08:05:00+10:00')::text as h7m \gset
select pg_temp.cs('2026-12-12T04:00:00+10:00')::text as h7m_next \gset
rollback to savepoint h7m;

-- H8: reward picks.
savepoint h8;
select pg_temp.quit();
select app.pick_reward('72h', 'float', 'iphone', '2026-12-10T22:00:00+10:00')::text as h8_first \gset
select (select id::text from ledger.event where kind = 'reward.picked') as h8_first_id \gset
select pg_temp.cs('2026-12-10T22:01:00+10:00')::text as h8_after_first \gset
select app.pick_reward('72h', 'float', 'iphone', '2026-12-10T22:02:00+10:00')::text as h8_again \gset
select (select count(*) from ledger.event where kind = 'reward.picked') as h8_count_again \gset
select app.pick_reward('72h', 'dinner', 'iphone', '2026-12-10T22:03:00+10:00')::text as h8_swap \gset
select (select supersedes::text from ledger.event where kind = 'reward.picked' and payload ->> 'option' = 'dinner') as h8_swap_supersedes \gset
select app.pick_reward('72h', 'float', 'iphone', '2026-12-10T22:04:00+10:00')::text as h8_back \gset
select app.pick_reward('day30', 'byron', 'robot', '2026-12-10T22:05:00+10:00')::text as h8_day30 \gset
select (select payload ->> 'client' from ledger.event where kind = 'reward.picked' and payload ->> 'rung' = 'day30') as h8_client \gset
select app.pick_reward('72h', 'boat', 'iphone', '2026-12-10T22:06:00+10:00')::text as h8_boat \gset
select app.pick_reward('day90', 'float', 'iphone', '2026-12-10T22:06:00+10:00')::text as h8_wrong_rung \gset
update ops.reward_option set retired_at = now() where rung = 'day30' and key = 'byron';
select app.pick_reward('day30', 'byron', 'iphone', '2026-12-10T22:07:00+10:00')::text as h8_retired \gset
select pg_temp.cs('2026-12-10T22:10:00+10:00')::text as h8 \gset
select (select count(*) from ledger.event where kind = 'reward.picked') as h8_count \gset
select (select tier || '/' || source from ledger.event where kind = 'reward.picked' order by occurred_at desc limit 1) as h8_tier \gset
select (ledger.ingest((select key_hash from ops.device where name = 'app'), jsonb_build_object('events', jsonb_build_array(
          jsonb_build_object('kind', 'reward.picked', 'occurred_at', '2026-12-10T22:11:00+10:00',
                             'payload', '{"rung":"day7","option":"x","title":"x"}'::jsonb)))) -> 'rejected' -> 0 ->> 'reason') as h8_bad_rung \gset
rollback to savepoint h8;

-- ---------------------------------------------------------------------------
-- 1. The headline: total confirmed clean days, answered N of M.
select is(array[:'h1'::jsonb -> 'headline' ->> 'confirmed', :'h1'::jsonb -> 'headline' ->> 'answered', :'h1'::jsonb -> 'headline' ->> 'of',
                :'h1'::jsonb -> 'headline' ->> 'open', :'h1'::jsonb -> 'headline' ->> 'tier'],
          array['2', '2', '3', '1', 'self_reported'], 'H1: 2 confirmed clean days, answered 2 of 3, 1 open, self-reported');
select is(:'h1'::jsonb -> 'day', '4'::jsonb, 'H1: the current run still says Day 4 (an unanswered day holds it)');
select isnt(:'h1'::jsonb -> 'headline' -> 'confirmed', :'h1'::jsonb -> 'day',
            'H1: known-bad: the big number is not the day count, so a silent day never grows it');
select is(:'h1'::jsonb -> 'headline' -> 'confirmed', :'h1'::jsonb -> 'confirmed_total', 'H1: the big number is confirmed_total');
select is(:'h2'::jsonb -> 'headline' ->> 'answered', '3', 'H2: a logged slip is an answer: answered 3 of 3');
select is(:'h2'::jsonb -> 'headline' ->> 'confirmed', '2', 'H2: the slip day is not a clean day: 2 confirmed');
select is(array[:'h0'::jsonb -> 'headline' ->> 'confirmed', :'h0'::jsonb -> 'headline' ->> 'of'], array['0', '0'],
          'H0: before Day 1 nothing has ended: 0 of 0 (the screen shows no big 0)');
select is(:'h4'::jsonb -> 'headline' ->> 'confirmed', '2', 'H4: a slip today leaves the 2 confirmed days standing');
select is(:'h4'::jsonb -> 'day', 'null'::jsonb, 'H4: known-bad: the run has no day on the slip day, so it cannot be the headline');
select is(:'h4z'::jsonb -> 'headline' ->> 'confirmed', '0', 'H4z: a Day 1 slip with nothing confirmed: 0 (the screen leads with the slip time instead)');

-- 2. Two runs.
select is(array[:'h1'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h1'::jsonb -> 'runs' -> 'nicotine' ->> 'day', :'h1'::jsonb -> 'runs' -> 'weed' ->> 'tier'],
          array['4', '4', 'derived'], 'H1: no slip: weed Day 4, nicotine Day 4, derived');
select is(array[:'h2'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h2'::jsonb -> 'runs' -> 'nicotine' ->> 'day', :'h2'::jsonb ->> 'day'],
          array['4', '2', '2'], 'H2: a nicotine slip restarts nicotine (Day 2) and the current run (Day 2); weed stays Day 4');
select isnt(:'h2'::jsonb -> 'runs' -> 'weed' -> 'day', :'h2'::jsonb -> 'runs' -> 'nicotine' -> 'day',
            'H2: known-bad: one nicotine slip does not wipe the weed run');
select is(:'h2'::jsonb -> 'slip_days', '1'::jsonb, 'H2: it is still a slip day');
select is(:'h2'::jsonb -> 'runs' -> 'nicotine' ->> 'start', '2026-12-13', 'H2: nicotine runs from Sunday 13');
select is(:'h2'::jsonb -> 'last_slip' ->> 'run', 'nicotine', 'H2: the slip says which run it ended');
select is(:'h2_rec'::jsonb -> 'accepted', '1'::jsonb, 'H2: slip.logged takes substance nicotine');
select is(array[:'h3'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h3'::jsonb -> 'runs' -> 'nicotine' ->> 'day', :'h3'::jsonb -> 'last_slip' ->> 'run'],
          array['1', '1', 'both'],
          'H3: the morning "Slipped" names no substance, so it ends both runs until named (known-bad: it read as weed, nicotine stayed Day 3)');
select is(array[:'h3v'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h3v'::jsonb -> 'runs' -> 'nicotine' ->> 'day'], array['3', '1'],
          'H3v: an older "vape" slip reads as nicotine');
select is(array[:'h3o'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h3o'::jsonb -> 'runs' -> 'nicotine' ->> 'day'], array['1', '3'],
          'H3o: "other" reads as weed');
select is(array[:'h3b'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h3b'::jsonb -> 'runs' -> 'nicotine' ->> 'day'], array['1', '1'],
          'H3b: a "both" mark that said slipped restarts both runs');
select is(array[:'h3n'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h3n'::jsonb -> 'runs' -> 'nicotine' ->> 'day', :'h3n'::jsonb ->> 'slip_days'],
          array['3', '1', '1'], 'H3n: an unknown slip named nicotine: weed back to Day 3, nicotine Day 1, still one slip day');
select is(array[:'h4'::jsonb -> 'runs' -> 'weed' ->> 'day', :'h4'::jsonb -> 'runs' -> 'weed' ->> 'slipped_today', :'h4'::jsonb -> 'runs' -> 'nicotine' ->> 'day'],
          array[null, 'true', '3'], 'H4: the slipped run has no day today (never 0); nicotine Day 3');
select is(:'h0'::jsonb -> 'runs' -> 'weed' -> 'day', 'null'::jsonb, 'H0: no run day before Day 1');
-- A use after the last use and before Day 1.
select is(:'h9'::jsonb -> 'day', '1'::jsonb, 'H9: a use at 1:30am, before the 4am that starts Day 1, leaves Friday Day 1');
select is(array[:'h9'::jsonb -> 'last_slip' ->> 'at', :'h9'::jsonb -> 'last_slip' ->> 'after_last_use', jsonb_array_length(:'h9'::jsonb -> 'slips')::text],
          array[to_jsonb('2026-12-11T01:30:00+10:00'::timestamptz) #>> '{}', 'true', '1'],
          'H9: it is listed with the slips, marked after the last use (known-bad: Clean showed no slip)');
select is(:'h9'::jsonb -> 'slip_days', '0'::jsonb, 'H9: it lands on the last-use day, not on Day 1');
select is((pg_temp.rung(:'h9'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-14T01:30:00+10:00'::timestamptz,
          'H9: the 72 hours restart from it (known-bad: they still said Sunday 9pm)');
select is(pg_temp.rung(:'h9'::jsonb, '72h') -> 'clock' ->> 'reached', 'false', 'H9: not reached');
select is(array[jsonb_array_length(:'h9b'::jsonb -> 'slips')::text, ((pg_temp.rung(:'h9b'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz = '2026-12-13T21:00:00+10:00'::timestamptz)::text],
          array['0', 'true'], 'H9b: known-bad: a slip before the last use is not counted, and the 72 hours run from the last use');
select is(:'h0_day1'::jsonb -> 'runs' -> 'weed' -> 'day', '1'::jsonb, 'H0: Day 1 at 4am Friday');
-- Finding 4: the slip form's default paths.
select is(array[:'h10'::jsonb -> 'last_slip' ->> 'at', :'h10'::jsonb -> 'last_slip' ->> 'after_last_use', jsonb_array_length(:'h10'::jsonb -> 'slips')::text],
          array[to_jsonb('2026-12-11T01:35:00+10:00'::timestamptz) #>> '{}', 'true', '1'],
          'H10: "Just now" at 1:35am is listed, after the last use (known-bad: Clean showed no slip)');
select is((pg_temp.rung(:'h10'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-14T01:35:00+10:00'::timestamptz,
          'H10: its 72 hours run from 1:35am: due Monday 1:35am (known-bad: Sunday 9pm, from the last use)');
select is(array[:'h10'::jsonb ->> 'day', :'h10'::jsonb ->> 'slip_days'], array['1', '0'], 'H10: Friday is still Day 1; no slip day');
select is((pg_temp.rung(:'h10b'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-14T04:00:00+10:00'::timestamptz,
          'H10b: known-bad: with no time the same line is day-only, due Monday 4am, not 1:35am');
select is((pg_temp.rung(:'h11'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-15T15:00:00+10:00'::timestamptz,
          'H11: "Just now" at 3pm Saturday: due Tuesday 3pm');
select is(:'h11'::jsonb -> 'last_slip' ->> 'at', to_jsonb('2026-12-12T15:00:00+10:00'::timestamptz) #>> '{}', 'H11: listed at its own time');
select is((pg_temp.rung(:'h11b'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-16T04:00:00+10:00'::timestamptz,
          'H11b: known-bad: with no time it reads Wednesday 4am, 13 hours late');
select is(array[jsonb_array_length(:'h12'::jsonb -> 'slips')::text, :'h12'::jsonb -> 'last_slip' ->> 'after_last_use', :'h12'::jsonb -> 'last_slip' ->> 'day'],
          array['1', 'true', '2026-12-10'], 'H12: "Last night" at 8:10am names Thursday: listed, after the last use (known-bad: not listed)');
select is((pg_temp.rung(:'h12'::jsonb, '72h') -> 'clock' ->> 'from')::timestamptz, '2026-12-11T04:00:00+10:00'::timestamptz,
          'H12: time unknown: the 72 hours run from the end of Thursday, 4am Friday');
select is((pg_temp.rung(:'h12'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-14T04:00:00+10:00'::timestamptz,
          'H12: due Monday 4am (known-bad: Sunday 9pm, from the last use)');
select is(array[:'h12'::jsonb ->> 'day', :'h12'::jsonb -> 'runs' -> 'weed' ->> 'start', :'h12'::jsonb ->> 'slip_days'],
          array['1', '2026-12-11', '0'], 'H12: the use was on Thursday, so its run starts Friday: Day 1, no slip day');
select is(array[jsonb_array_length(:'h12b'::jsonb -> 'slips')::text, ((pg_temp.rung(:'h12b'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz = '2026-12-13T21:00:00+10:00'::timestamptz)::text],
          array['0', 'true'], 'H12b: known-bad: a day-only Thursday slip logged before the last use is not a later use');
select is(array[(pg_temp.rung(:'h13'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz::text, jsonb_array_length(:'h13'::jsonb -> 'slips')::text],
          array['2026-12-14T01:30:00+10:00'::timestamptz::text, '1'], 'H13: "Pick the time" 1:30am is still right: due Monday 1:30am, listed');
select ok(extensions.jsonb_matches_schema((select payload_schema from ledger.event_kind where kind = 'slip.logged')::json,
          '{"substance":"weed","date":"2026-12-10","time_known":true}'::jsonb), 'H10: time_known passes the slip schema');
select ok(not extensions.jsonb_matches_schema((select payload_schema from ledger.event_kind where kind = 'slip.logged')::json,
          '{"substance":"weed","time_known":"yes"}'::jsonb), 'H10: known-bad: time_known is a boolean');

-- 3. slip.logged takes weed or nicotine; older values still pass.
select ok(extensions.jsonb_matches_schema((select payload_schema from ledger.event_kind where kind = 'slip.logged')::json,
          '{"substance":"nicotine"}'::jsonb), '3: nicotine passes the slip schema');
select ok(extensions.jsonb_matches_schema((select payload_schema from ledger.event_kind where kind = 'slip.logged')::json,
          '{"substance":"vape","date":"2026-12-12"}'::jsonb), '3: an older vape line still passes');
select ok(not extensions.jsonb_matches_schema((select payload_schema from ledger.event_kind where kind = 'slip.logged')::json,
          '{"substance":"cigarette"}'::jsonb), '3: known-bad: an unknown substance is refused');

-- 4. The out list: the night of the last use, never again.
select is(:'h0_before_line'::jsonb -> 'out_list', 'null'::jsonb, '4: no out list before "Last one done"');
select is(jsonb_array_length(:'h0'::jsonb -> 'out_list' -> 'lines'), 4, '4: the night of the last use: four lines');
select ok(:'h0'::jsonb -> 'out_list' -> 'lines' ->> 0 ~* '\mpen\M', '4: the first line names what leaves the room');
select is(:'h0'::jsonb -> 'out_list' -> 'lines' ->> 1, 'Into the spot by the bed: the book and a full bottle.', '4: the book and a full bottle go in the spot by the bed');
select ok(:'h0'::jsonb -> 'out_list' -> 'lines' ->> 2 ~ 'Mon 14 Dec', '4: the bag leaves the house on his date, from the setting');
select is((:'h0'::jsonb -> 'out_list' ->> 'until')::timestamptz, '2026-12-11T04:00:00+10:00'::timestamptz, '4: until 4am');
select isnt(:'h0_small'::jsonb -> 'out_list', 'null'::jsonb, '4: still there at 3:59am');
select is(:'h0_day1'::jsonb -> 'out_list', 'null'::jsonb, '4: known-bad: gone at 4am on Day 1');
select ok(:'h0_day1_9am'::text !~* '\mpen\M', '4: after the out list the Clean screen never names the pen');
select ok(:'h3'::text !~* '\mpen\M', '4: nor after a slip');
select is(:'h7'::jsonb -> 'out_list', 'null'::jsonb, '4: a new "Last one done" after a slip does not show it again');
select isnt(:'h7v'::jsonb -> 'out_list', 'null'::jsonb, '4: a voided test tap the day before does not hide it on the real night');
select isnt(:'h7m'::jsonb -> 'out_list', 'null'::jsonb, '4: said the next morning: shown that day');
select is(:'h7m_next'::jsonb -> 'out_list', 'null'::jsonb, '4: and gone the day after');
update ops.setting set value = '2026-12-09' where key = 'devices_out_date';
savepoint h0b;
select pg_temp.quit();
select ok(pg_temp.cs('2026-12-10T22:00:00+10:00') -> 'out_list' -> 'lines' ->> 2 ~ 'this week', '4: a bag date already past says "this week", never a past date');
rollback to savepoint h0b;
update ops.setting set value = '2026-12-14' where key = 'devices_out_date';

-- 5. The reward clock.
select is((pg_temp.rung(:'h0'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-13T21:00:00+10:00'::timestamptz,
          '5: 72 hours from the last use: Sunday 13 December, 9pm');
select is(pg_temp.rung(:'h0'::jsonb, '72h') -> 'clock' ->> 'reached', 'false', '5: not reached on Thursday');
select is(pg_temp.rung(:'h0'::jsonb, '72h') -> 'clock' ->> 'tier', 'derived', '5: derived');
select is(pg_temp.rung(:'h1'::jsonb, '72h') -> 'clock' ->> 'reached', 'true', '5: reached by Monday 14');
select is(pg_temp.rung(:'h0'::jsonb, 'day30') -> 'clock' ->> 'earliest', '2027-01-09', '5: the 30th clean day is Saturday 9 January at the earliest');
select is(pg_temp.rung(:'h0'::jsonb, 'day90') -> 'clock' ->> 'earliest', '2027-03-10', '5: the 90th, Wednesday 10 March');
select is(pg_temp.rung(:'h1'::jsonb, 'day30') -> 'clock' ->> 'earliest', '2027-01-09', '5: with one day open the date holds, if he answers it');
select is(pg_temp.rung(:'h2'::jsonb, 'day30') -> 'clock' ->> 'earliest', '2027-01-10', '5: a slip day moves the 30th clean day one day later');
select is((pg_temp.rung(:'h6'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-15T20:00:00+10:00'::timestamptz,
          '5: a slip inside the first 72 hours moves the mark to 72 hours after the slip');
select is((pg_temp.rung(:'h6l'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-13T21:00:00+10:00'::timestamptz,
          '5: a slip after the 72 hours leaves the first mark');
select is(pg_temp.rung(:'h6l'::jsonb, '72h') -> 'clock' ->> 'reached', 'true', '5: and it stays reached');
select is((pg_temp.rung(:'h6t'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-13T21:00:00+10:00'::timestamptz,
          '5: known-bad for a day-level check: a timed slip two hours after the mark, on the same 4am day, leaves it reached');
select is((pg_temp.rung(:'h6n'::jsonb, '72h') -> 'clock' ->> 'due')::timestamptz, '2026-12-17T04:00:00+10:00'::timestamptz,
          '5: a slip known only by its day (the last of the 72 hours) runs the mark from 4am the next day');
select is(pg_temp.rung(:'h5'::jsonb, 'day30') -> 'clock' ->> 'reached', 'true', '5: 30 confirmed days: reached');
select is(pg_temp.rung(:'h5'::jsonb, 'day30') -> 'clock' ->> 'reached_on', '2027-01-09', '5: on Saturday 9 January');
select is(pg_temp.rung(:'h5'::jsonb, 'day90') -> 'clock' ->> 'earliest', '2027-03-10', '5: the 90th still Wednesday 10 March');
select is(pg_temp.rung(:'h5o'::jsonb, 'day30') -> 'clock' ->> 'reached', 'false', '5: known-bad: 29 confirmed and 1 open is not 30');
select is(pg_temp.rung(:'h5o'::jsonb, 'day30') -> 'clock' ->> 'answer_open', 'true', '5: answering the open day would reach it');
select is(pg_temp.rung(:'h5o'::jsonb, 'day30') -> 'clock' -> 'earliest', 'null'::jsonb, '5: so no date is given');
select is(pg_temp.rung(pg_temp.cs('2026-12-10T12:00:00+10:00'), '72h') -> 'clock', 'null'::jsonb,
          '5: known-bad: before "Last one done" there is no 72-hour date (the default quit date gives none)');
select is(pg_temp.rung(pg_temp.cs('2026-12-10T12:00:00+10:00'), 'day30') -> 'clock' -> 'earliest', 'null'::jsonb,
          '5: nor a day-30 date');

-- 6. The menu and his picks.
select is(jsonb_array_length(:'h0'::jsonb -> 'rewards'), 3, '6: three rungs');
select is(array(select x ->> 'rung' from jsonb_array_elements(:'h0'::jsonb -> 'rewards') x), array['72h', 'day30', 'day90'], '6: in order');
select is((select count(*) from jsonb_array_elements(:'h0'::jsonb -> 'rewards') r, jsonb_array_elements(r -> 'options') o
            where o ->> 'price_tier' = 'estimated' and (o ->> 'price_aud')::int > 0 and o ->> 'priced_on' is not null), 9::bigint,
          '6: three options each, every price estimated with the day priced');
select is(pg_temp.rung(:'h0'::jsonb, '72h') -> 'pick', 'null'::jsonb, '6: nothing picked yet');
select is(:'h8_first'::jsonb -> 'accepted', '1'::jsonb, '6: one tap writes reward.picked');
select is(pg_temp.rung(:'h8_after_first'::jsonb, '72h') -> 'pick' ->> 'option', 'float', '6: the pick shows on Clean');
select is(array[pg_temp.rung(:'h8_after_first'::jsonb, '72h') -> 'pick' ->> 'price_aud', pg_temp.rung(:'h8_after_first'::jsonb, '72h') -> 'pick' ->> 'price_tier',
                pg_temp.rung(:'h8_after_first'::jsonb, '72h') -> 'pick' ->> 'tier'],
          array['180', 'estimated', 'self_reported'], '6: with its price as shown (estimated); the pick is self-reported');
select is(array[:'h8_again'::jsonb ->> 'accepted', :'h8_again'::jsonb ->> 'duplicates', :'h8_count_again'], array['0', '1', '1'],
          '6: tapping the current pick again writes nothing');
select is(:'h8_swap'::jsonb -> 'accepted', '1'::jsonb, '6: a swap is one tap');
select is(:'h8_swap_supersedes'::text, :'h8_first_id'::text, '6: and supersedes the pick before it');
select is(:'h8_back'::jsonb -> 'accepted', '1'::jsonb, '6: swapping back is a new line, not a duplicate');
select is(pg_temp.rung(:'h8'::jsonb, '72h') -> 'pick' ->> 'option', 'float', '6: the latest pick wins');
select is(:'h8_client'::text, 'other', '6: an unknown client is stored as other');
select is(:'h8_boat'::jsonb -> 'rejected' -> 0 ->> 'reason', 'option_not_on_the_menu', '6: known-bad: an option not on the menu is refused');
select is(:'h8_wrong_rung'::jsonb -> 'rejected' -> 0 ->> 'reason', 'option_not_on_the_menu', '6: known-bad: an option of another rung is refused');
select is(:'h8_retired'::jsonb -> 'rejected' -> 0 ->> 'reason', 'option_not_on_the_menu', '6: known-bad: a retired option is refused');
select is(pg_temp.rung(:'h8'::jsonb, 'day30') -> 'pick' ->> 'option', 'byron', '6: a pick of a retired option still shows');
select is((select count(*) from jsonb_array_elements(pg_temp.rung(:'h8'::jsonb, 'day30') -> 'options')), 2::bigint, '6: and the retired option leaves the menu');
select is(:'h8_count'::text, '4', '6: four lines: float, dinner, float, byron');
select is(:'h8_tier'::text, 'self_reported/app', '6: written as the app, self-reported');
select is(:'h8_bad_rung'::text, 'payload_does_not_match_schema', '6: known-bad: the ledger refuses a rung that does not exist');

-- 7. The owner only.
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000beef","role":"authenticated"}';
select throws_ok($$select app.pick_reward('72h', 'float')$$, '42501', null, '7: a stranger cannot pick');
select is(pg_temp.cs('2026-12-10T22:00:00+10:00'), null, '7: nor read the menu');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
set local role anon;
select throws_ok($$select app.pick_reward('72h', 'float')$$, '42501', null, '7: the public key cannot pick');
reset role;
set local role authenticated;
select throws_ok($$select count(*) from ops.reward_option$$, '42501', null, '7: the menu table is not readable directly');
reset role;
select is((select count(*) from ledger.event where kind = 'reward.picked'), 0::bigint, '7: nothing was written by the refusals');

select * from finish();
rollback;
