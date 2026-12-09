-- The clean count (CLEAN_MODEL.md, decided by David on 9 December): the quit
-- start as a ledger line, Day 1, confirmations, the held count, slips by
-- their own time, corrections, the morning question, the alarm reply, the
-- cash check and the client key. Every numbered point has a known-bad
-- fixture. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(230);

-- David, the phone, the bank feed, the owner setting and one live subscription.
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-00000000d0d0', 'test@example.com', now());
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'iphone-17-pro', 'iphone', repeat('a', 64)),
  ('00000000-0000-0000-0000-000000000002', 'test-pocketsmith', 'pocketsmith', repeat('b', 64));
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');
insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a1', repeat('k', 40), repeat('a', 16));
-- Only the rules under test fire; the others are tested in nudge.test.sql.
update nudge.rule set enabled = false where key not in ('clean_ask', 'cash_check');

-- The app functions read the signed-in user from the request; David throughout.
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';

create function pg_temp.phone(kind text, at text, payload jsonb default '{}') returns uuid language sql as $$
  select (ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.feed(id int, amount numeric, payee text, date text, received text) returns uuid language sql as $$
  select (ledger.ingest(repeat('b', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'txn.synced', 'occurred_at', date || 'T04:00:00+10:00', 'idem', 'pocketsmith:' || id || ':' || received,
            'payload', jsonb_build_object('pocketsmith_id', id, 'account', 'NAB Qantas Rewards Signature Card', 'amount', amount,
                                          'payee', payee, 'date', date, 'pending', false, 'updated_at', received)))),
            received::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.rec(kind text, payload jsonb, at text) returns jsonb language sql as $$
  select app.record(kind, payload, at::timestamptz) $$;
create function pg_temp.cs(at text) returns jsonb language sql as $$ select app.clean_summary(null, at::timestamptz) $$;
create function pg_temp.td(at text) returns jsonb language sql as $$ select app.today_summary(at::timestamptz) $$;
create function pg_temp.ask_sent(p_slot text) returns bigint language sql as $$
  select count(*) from nudge.sent where rule_key = 'clean_ask' and slot = p_slot $$;
create function pg_temp.cash_q() returns bigint language sql as $$
  select count(*) from nudge.question where rule_key = 'cash_check' $$;

-- ---------------------------------------------------------------------------
-- Eighth and ninth passes (C). Each scenario runs on an empty ledger inside
-- a savepoint; what it reads is kept in a variable and checked after the
-- rollback. Ninth pass (decided 9 December): the history starts at the Day 1
-- of the earliest quit.started line not voided; nothing else decides it. A
-- test tap is removed only by voiding it.
-- Q1: a test tap on "Last one done" on 9 December, a craving on 12 December,
-- the real quit at 10pm on 14 December, 15 and 16 December answered clean,
-- read at 9am on 17 December; then the test tap voided. Q2 is the control
-- without the test tap.
savepoint q1;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00') -> 'ids' ->> 0 as q1_tap \gset
select pg_temp.rec('craving.logged', '{"need":"bored","intensity":3,"client":"iphone"}', '2026-12-12T20:00:00+10:00');
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-16","via":"ask","client":"iphone"}', '2026-12-17T07:31:00+10:00');
select pg_temp.cs('2026-12-17T09:00:00+10:00')::text as q1 \gset
-- Re-stating 14 December (it changed nothing in the seventh pass).
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-14T22:00:00+10:00","client":"iphone"}', '2026-12-17T09:05:00+10:00');
select pg_temp.cs('2026-12-17T09:06:00+10:00')::text as q1_restated \gset
-- "That was wrong" on the test tap, offered by Clean under the history line.
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'q1_tap', 'reason', 'That was wrong', 'client', 'iphone'), '2026-12-17T09:10:00+10:00');
select pg_temp.cs('2026-12-17T09:11:00+10:00')::text as q1_void \gset
rollback to savepoint q1;
savepoint q2;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-16","via":"ask","client":"iphone"}', '2026-12-17T07:31:00+10:00');
select pg_temp.cs('2026-12-17T09:00:00+10:00')::text as q2 \gset
rollback to savepoint q2;
-- Q3, the known-bad for ignoring every earlier line: Q1 with 10 December
-- answered clean. That run was real, so the history starts on 10 December
-- and the 14 December last use is a slip day.
savepoint q3;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-10","via":"ask","client":"iphone"}', '2026-12-11T07:31:00+10:00');
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.cs('2026-12-17T09:00:00+10:00')::text as q3 \gset
rollback to savepoint q3;
-- Q4: a wrong "Last one done" is voided from Clean (quit.corrected). Alone,
-- the quit date falls back to the default; under the real quit, voiding the
-- real one brings the line before it back.
savepoint q4;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00') -> 'ids' ->> 0 as q4_tap \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'q4_tap', 'reason', 'That was wrong', 'client', 'iphone'), '2026-12-09T20:02:00+10:00')::text as q4_void \gset
select (select supersedes::text from ledger.event where kind = 'quit.corrected') as q4_supersedes \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'q4_tap', 'client', 'iphone'), '2026-12-09T20:03:00+10:00')::text as q4_again \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', (select id from ledger.event where kind = 'quit.corrected')), '2026-12-09T20:04:00+10:00')::text as q4_bad \gset
select pg_temp.cs('2026-12-10T09:00:00+10:00')::text as q4 \gset
rollback to savepoint q4;
savepoint q4b;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00');
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00') -> 'ids' ->> 0 as q4b_real \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'q4b_real'), '2026-12-14T22:40:00+10:00');
select pg_temp.cs('2026-12-14T23:00:00+10:00')::text as q4b \gset
rollback to savepoint q4b;
-- Q5: a void is honoured in the slips. The real quit on 14 December, 15 and
-- 16 December confirmed, then a wrong "Last one done" naming 11pm on 17
-- December (no slip), voided.
savepoint q5;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-16","via":"ask","client":"iphone"}', '2026-12-17T07:31:00+10:00');
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-17T23:00:00+10:00","client":"iphone"}', '2026-12-18T12:05:00+10:00') -> 'ids' ->> 0 as q5_wrong \gset
select pg_temp.cs('2026-12-18T12:06:00+10:00')::text as q5_before \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'q5_wrong'), '2026-12-18T12:10:00+10:00');
select pg_temp.cs('2026-12-18T12:11:00+10:00')::text as q5 \gset
rollback to savepoint q5;

-- F1: quit 10pm 14 December, a craving on 15 December, "clean so far" at
-- 6pm, a slip logged at 9pm, then a new last use of 9pm stated at 9:30pm
-- ("had one, last one done now"), read 9am 18 December. F1c is the control
-- without the new last use. Known-bad (eighth pass): slip_days 0 and the
-- craving moved to pre-quit.
savepoint f1;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('craving.logged', '{"need":"bored","intensity":3,"client":"iphone"}', '2026-12-15T15:00:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"clean","client":"iphone"}', '2026-12-15T18:00:00+10:00');
select pg_temp.rec('slip.logged', '{"substance":"vape","via":"clean","client":"iphone"}', '2026-12-15T21:00:00+10:00') -> 'ids' ->> 0 as f1_slip \gset
select ops.record_quit_start('2026-12-15T21:00:00+10:00', '2026-12-15T21:30:00+10:00');
select pg_temp.cs('2026-12-18T09:00:00+10:00')::text as f1 \gset
rollback to savepoint f1;
savepoint f1c;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('craving.logged', '{"need":"bored","intensity":3,"client":"iphone"}', '2026-12-15T15:00:00+10:00');
select pg_temp.rec('slip.logged', '{"substance":"vape","via":"clean","client":"iphone"}', '2026-12-15T21:00:00+10:00');
select pg_temp.cs('2026-12-18T09:00:00+10:00')::text as f1c \gset
rollback to savepoint f1c;
-- F2: quit 14 December, 15 December unanswered, the morning question
-- answered "Slipped" for 16 December, a new last use of 9pm 17 December,
-- read 9am 19 December. Known-bad (eighth pass): Day 1 18 December with
-- slip_days 0; the 16 December slip, the 17 December use and the open 15
-- December all gone.
savepoint f2;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('slip.logged', '{"substance":"unknown","date":"2026-12-16","via":"ask","client":"iphone"}', '2026-12-17T07:31:00+10:00') -> 'ids' ->> 0 as f2_slip \gset
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-17T21:00:00+10:00","client":"iphone"}', '2026-12-17T21:30:00+10:00');
select pg_temp.cs('2026-12-19T09:00:00+10:00')::text as f2 \gset
rollback to savepoint f2;
-- F3: quit 14 December, 15 December confirmed, a wrong last use of 9pm 17
-- December, voided twice; then a new last use after the void.
savepoint f3;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00') -> 'ids' ->> 0 as f3_real \gset
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-17T21:00:00+10:00","client":"iphone"}', '2026-12-17T21:30:00+10:00') -> 'ids' ->> 0 as f3_wrong \gset
select pg_temp.cs('2026-12-18T09:00:00+10:00')::text as f3_before \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'f3_wrong', 'client', 'iphone'), '2026-12-18T09:01:00+10:00');
select (pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'f3_wrong', 'client', 'iphone'), '2026-12-18T09:02:00+10:00') - 'ids' - 'settled')::text as f3_again \gset
select pg_temp.cs('2026-12-18T09:03:00+10:00')::text as f3 \gset
select (pg_temp.rec('quit.started', '{"last_use_at":"2026-12-18T20:00:00+10:00","client":"iphone"}', '2026-12-18T20:30:00+10:00') -> 'ids' ->> 0) as f3_next \gset
select (select supersedes::text from ledger.event where id = :'f3_next') as f3_next_supersedes \gset
rollback to savepoint f3;
-- F4: a test tap on 9 December, a stray "clean so far" on 11 December, the
-- real quit on 14 December, 15 and 16 December confirmed; then the 9
-- December line voided (the 14 December line already supersedes it).
savepoint f4;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00') -> 'ids' ->> 0 as f4_tap \gset
select pg_temp.rec('clean.status', '{"substance":"weed","clean":true,"date":"2026-12-11","via":"clean","client":"iphone"}', '2026-12-11T12:00:00+10:00');
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-16","via":"ask","client":"iphone"}', '2026-12-17T07:31:00+10:00');
select pg_temp.cs('2026-12-17T09:00:00+10:00')::text as f4_before \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'f4_tap'), '2026-12-17T09:01:00+10:00');
select pg_temp.cs('2026-12-17T09:02:00+10:00')::text as f4 \gset
rollback to savepoint f4;
-- F5: the only line voided falls back to the default Day 1.
savepoint f5;
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-09T20:00:00+10:00","client":"iphone"}', '2026-12-09T20:00:30+10:00') -> 'ids' ->> 0 as f5_tap \gset
select pg_temp.rec('quit.corrected', jsonb_build_object('quit_id', :'f5_tap'), '2026-12-09T20:01:00+10:00');
select pg_temp.cs('2026-12-10T09:00:00+10:00')::text as f5 \gset
rollback to savepoint f5;
-- C5: quit 14 December, a craving beaten on 15 December, 15 and 16 December
-- confirmed, a slip at 9pm 17 December, then a new last use of 11pm 17
-- December. C5b: 15 December confirmed, then the last use moved back to 9pm
-- 13 December.
savepoint c5;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('craving.logged', '{"need":"bored","intensity":4,"client":"iphone"}', '2026-12-15T20:00:00+10:00') -> 'ids' ->> 0 as c5_craving \gset
select pg_temp.rec('craving.resolved', jsonb_build_object('craving_id', :'c5_craving', 'passed', true, 'client', 'iphone'), '2026-12-15T20:10:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-16","via":"ask","client":"iphone"}', '2026-12-17T07:31:00+10:00');
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean","client":"iphone"}', '2026-12-17T21:00:00+10:00');
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-17T23:00:00+10:00","client":"iphone"}', '2026-12-18T12:05:00+10:00');
select pg_temp.cs('2026-12-18T12:06:00+10:00')::text as c5 \gset
rollback to savepoint c5;
savepoint c5b;
select ops.record_quit_start('2026-12-14T22:00:00+10:00', '2026-12-14T22:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2026-12-15","via":"ask","client":"iphone"}', '2026-12-16T07:31:00+10:00');
select pg_temp.rec('quit.started', '{"last_use_at":"2026-12-13T21:00:00+10:00","client":"iphone"}', '2026-12-16T08:05:00+10:00');
select pg_temp.cs('2026-12-16T08:06:00+10:00')::text as c5b \gset
rollback to savepoint c5b;

-- Q1 without a void: the ledger says the quit started 9 December, so the
-- history runs from 10 December and Clean offers that line "That was wrong".
-- Known-bad (eighth pass): 15 December, the test line hidden by the
-- clean-evidence rule.
select is(:'q1'::jsonb ->> 'first_day1', '2026-12-10', 'Q1: without a void the history starts at the earliest line, 10 December (the eighth pass said 15 Dec)');
select is(:'q1'::jsonb -> 'slip_days', '1'::jsonb, 'Q1: and 14 December, the later line''s last use, is a slip day');
select is(:'q1'::jsonb -> 'open_days', '["2026-12-13", "2026-12-12", "2026-12-11", "2026-12-10"]'::jsonb, 'Q1: 10 to 13 December are open, asked about');
select is(:'q1'::jsonb -> 'record' -> 'logged', '1'::jsonb, 'Q1: the 12 December craving is in the record');
select is(:'q1'::jsonb -> 'quit' ->> 'first_event_id', :'q1_tap', 'Q1: the screen is told which line starts the history, so it can offer "That was wrong" on it');
select isnt(:'q1'::jsonb -> 'quit' ->> 'first_event_id', :'q1'::jsonb -> 'quit' ->> 'event_id', 'Q1: and it is not the current line (voiding the current one would void the real quit)');
select is(:'q1_restated'::jsonb ->> 'first_day1', '2026-12-10', 'Q1: re-stating 14 December removes nothing; only a void does');
-- Q1 with the void: reads as the control.
select is(:'q1_void'::jsonb ->> 'first_day1', :'q2'::jsonb ->> 'first_day1', 'Q1 voided: the history starts where the control''s does, 15 December');
select is(:'q1_void'::jsonb -> 'slip_days', :'q2'::jsonb -> 'slip_days', 'Q1 voided: no slip day, as the control');
select is(:'q1_void'::jsonb -> 'longest_run', :'q2'::jsonb -> 'longest_run', 'Q1 voided: the longest run matches the control, 3');
select is(:'q1_void'::jsonb -> 'open_days', :'q2'::jsonb -> 'open_days', 'Q1 voided: no days before the quit are asked about');
select is(:'q1_void'::jsonb -> 'ask', :'q2'::jsonb -> 'ask', 'Q1 voided: no question, as the control');
select is(:'q1_void'::jsonb -> 'confirmed_total', :'q2'::jsonb -> 'confirmed_total', 'Q1 voided: the confirmed days match the control');
select is(:'q1_void'::jsonb -> 'record' -> 'pre_quit', '1'::jsonb, 'Q1 voided: the 12 December craving is before Day 1, out of the record');
select is(:'q1_void'::jsonb -> 'quit' ->> 'first_event_id', :'q1_void'::jsonb -> 'quit' ->> 'event_id', 'Q1 voided: the history line is the current line again');
-- F1, F2: a new last use after a logged slip keeps the slip and the craving.
select is(:'f1'::jsonb -> 'slip_days', '1'::jsonb, 'F1: a new last use after a logged slip keeps slip_days 1 (known-bad: 0)');
select is(:'f1'::jsonb -> 'slip_days', :'f1c'::jsonb -> 'slip_days', 'F1: as the control without the new last use');
select is(:'f1'::jsonb -> 'record', :'f1c'::jsonb -> 'record', 'F1: the 15 December craving stays in the record (known-bad: moved to pre-quit)');
select is(:'f1'::jsonb ->> 'first_day1', '2026-12-15', 'F1: the history still starts 15 December');
select is(:'f1'::jsonb ->> 'day1', '2026-12-16', 'F1: the new line moves only the current run''s Day 1, to 16 December');
select ok(:'f1'::jsonb -> 'slips' @> jsonb_build_array(jsonb_build_object('id', :'f1_slip')), 'F1: the logged slip stays on screen');
select is(:'f2'::jsonb ->> 'first_day1', '2026-12-15', 'F2: the history still starts 15 December (known-bad: 18 December)');
select is(:'f2'::jsonb -> 'slip_days', '2'::jsonb, 'F2: the 16 December slip and the 17 December last use are both slip days (known-bad: 0)');
select ok(:'f2'::jsonb -> 'slips' @> jsonb_build_array(jsonb_build_object('id', :'f2_slip', 'day', '2026-12-16')), 'F2: the slip he answered stays on screen');
select is(:'f2'::jsonb -> 'open_days', '["2026-12-18", "2026-12-15"]'::jsonb, 'F2: 15 December is still open, and 18 December has ended unanswered');
-- F3: voiding the current line.
select is(:'f3_before'::jsonb -> 'slip_days', '1'::jsonb, 'F3: before the void, the 17 December last use is a slip day');
select is(:'f3_again'::jsonb, '{"accepted": 0, "rejected": [], "duplicates": 1}'::jsonb, 'F3: a second void writes nothing');
select is(:'f3'::jsonb ->> 'day1', '2026-12-15', 'F3: after the void Day 1 is back to the 14 December line''s');
select is(:'f3'::jsonb -> 'slip_days', '0'::jsonb, 'F3: and its slip day is gone');
select is(:'f3_next_supersedes'::text, :'f3_real'::text, 'F3: a new last use after the void supersedes the 14 December line, not the voided one');
-- F4: a stray mark does not matter; the void does.
select is(:'f4_before'::jsonb ->> 'first_day1', '2026-12-10', 'F4: before the void the history starts at the test line, 10 December');
select is(:'f4'::jsonb ->> 'first_day1', '2026-12-15', 'F4: voiding the test line, already superseded, starts the history at 15 December');
select is(:'f4'::jsonb -> 'slips', '[]'::jsonb, 'F4: no slip days remain');
select is(:'f4'::jsonb -> 'open_days', '[]'::jsonb, 'F4: and no days before the quit are asked about');
-- F5: the only line voided.
select is(array[:'f5'::jsonb -> 'quit' ->> 'source', :'f5'::jsonb ->> 'first_day1'], array['default', '2026-12-15'],
          'F5: with the only line voided, the default Day 1, 15 December, starts the history');
-- C5, C5b: unchanged by the ninth pass.
select is(array[:'c5'::jsonb ->> 'day1', :'c5'::jsonb ->> 'first_day1', :'c5'::jsonb ->> 'slip_days', :'c5'::jsonb ->> 'confirmed_total', :'c5'::jsonb ->> 'longest_run'],
          array['2026-12-18', '2026-12-15', '1', '2', '2'], 'C5: a new last use after a slip: Day 1 18 December, history from 15 December, one slip day, 2 confirmed, longest 2');
select is(:'c5'::jsonb -> 'record', '{"logged": 1, "passed": 1, "tier": "self_reported", "pre_quit": 0, "resolved": 1}'::jsonb, 'C5: the craving beaten on 15 December stays in the record');
select is(array[:'c5b'::jsonb ->> 'day1', :'c5b'::jsonb ->> 'first_day1', :'c5b'::jsonb ->> 'slip_days', :'c5b'::jsonb ->> 'day'],
          array['2026-12-14', '2026-12-14', '0', '3'], 'C5b: a last use moved back to 13 December: Day 1 and the history start 14 December, no slip, Day 3');
select is(:'c5b'::jsonb -> 'open_days', '["2026-12-14"]'::jsonb, 'C5b: 14 December is asked about');
select is(:'q3'::jsonb ->> 'first_day1', '2026-12-10', 'Q3: known-bad for dropping every earlier line: a run with a clean day keeps its history');
select is(:'q3'::jsonb -> 'slip_days', '1'::jsonb, 'Q3: and its last use, 14 December, is a slip day');
select is(:'q4_void'::jsonb -> 'accepted', '1'::jsonb, 'Q4: "That was wrong" writes quit.corrected');
select is(:'q4_supersedes'::text, :'q4_tap'::text, 'Q4: carried as supersedes, naming the tap');
select is(:'q4_again'::jsonb -> 'accepted', '0'::jsonb, 'Q4: a second tap writes nothing more');
select is(:'q4_bad'::jsonb -> 'rejected' -> 0 ->> 'reason', 'quit_id_must_name_a_last_use', 'Q4: known-bad: it must name a "Last one done" line');
select is(:'q4'::jsonb -> 'quit' ->> 'source', 'default', 'Q4: with the only line voided, the quit date is the default again (it stayed started)');
select is(:'q4'::jsonb ->> 'day1', '2026-12-15', 'Q4: Day 1 is 15 December');
select is(:'q4b'::jsonb ->> 'day1', '2026-12-10', 'Q4: voiding the latest line brings back the one before it');
select is(:'q5_before'::jsonb -> 'slip_days', '1'::jsonb, 'Q5: before the void, the wrong last use is a slip day');
select is(:'q5'::jsonb -> 'slip_days', '0'::jsonb, 'Q5: known-bad: the voided line is no slip day (the slips ignored the void)');
select is(:'q5'::jsonb ->> 'run_start', '2026-12-15', 'Q5: the run is back to 15 December');

-- ---------------------------------------------------------------------------
-- 1. Before any quit.started line, the quit date comes from the helper's
-- setting (default 15 December), never a constant.
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') -> 'quit' ->> 'source', 'default', '1: with no line the quit date is the default');
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') ->> 'day1', '2026-12-15', '1: the default Day 1 is 15 December');
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') -> 'days_to_quit', '5'::jsonb, '1: five days to go on 10 December');
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') -> 'day', 'null'::jsonb, '1: no day number before Day 1, never 0');
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') ->> 'quit_date', '2026-12-15', '1: the older quit_date key reads the helper');
update ops.setting set value = '2026-12-20' where key = 'quit_date_default';
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') ->> 'day1', '2026-12-20', '1: known-bad: the date moves with the setting, so no constant decides it');
delete from ops.setting where key = 'quit_date_default';
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') -> 'quit' ->> 'source', 'none', '1: with no setting and no line there is no quit date');
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') -> 'day1', 'null'::jsonb, '1: and no Day 1');
insert into ops.setting (key, value) values ('quit_date_default', '2026-12-15');
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('app', 'ledger', 'nudge') and p.prosrc like '%2026-12-15%'), 0::bigint,
          '1: no function in app, ledger or nudge hard-codes 2026-12-15');
-- Before the line, every screen behaves as before: no morning question.
select pg_temp.phone('alarm.stopped', '2026-12-17T07:31:00+10:00', '{"label":"Wake"}') as dec_wake \gset
select isnt(pg_temp.td('2026-12-17T08:00:00+10:00') -> 'now_card' ->> 'kind', 'confirm', '1: no line, no morning question on Today');
select is(ledger.reply(:'dec_wake', '2026-12-17T07:31:20+10:00') -> 'question', null, '1: no line, no question in the alarm reply');
select is((nudge.tick('2026-12-17T11:00:30+10:00') ->> 'queued'), '0', '1: no line, no 11:00 reminder');

-- W09: before Day 1 nothing asks for a clean mark, and planned use gets no slip card.
select pg_temp.rec('slip.logged', '{"substance":"vape","what":"planned use"}', '2026-12-10T12:00:00+10:00');
select isnt(pg_temp.td('2026-12-10T12:30:00+10:00') -> 'now_card' ->> 'kind', 'slip', 'W09: before Day 1 planned use gets no slip card');
select isnt(pg_temp.td('2026-12-10T20:30:00+10:00') -> 'now_card' ->> 'kind', 'clean_tap', 'W09: before Day 1 no "mark today clean" card');
update nudge.rule set enabled = true where key = 'N13';
select nudge.tick('2026-12-10T21:00:30+10:00');
select is((select count(*) from nudge.sent where rule_key = 'N13' and slot = '2026-12-10 21:00'), 0::bigint, 'W09: before Day 1 no 9pm clean reminder');
select is(pg_temp.td('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'kind', 'clean_tap', 'W09: known-bad: from Day 1 the evening card asks');
select nudge.tick('2026-12-16T21:00:30+10:00');
select is((select count(*) from nudge.sent where rule_key = 'N13' and slot = '2026-12-16 21:00'), 1::bigint, 'W09: known-bad: from Day 1 N13 fires');
update nudge.rule set enabled = false where key = 'N13';

-- The line from the Mac. Last use 10:30pm on 1 February.
select is(ops.record_quit_start('2027-02-01T22:30:00+10:00', '2027-02-01T22:35:00+10:00') -> 'accepted', '1'::jsonb,
          '1: Claude records the quit start from the Mac');
select is((select source || '/' || tier from ledger.event where kind = 'quit.started'), 'claude/self_reported',
          '1: the line is Claude''s and self-reported');
select ok(pg_temp.cs('2027-02-01T23:00:00+10:00') -> 'quit' -> 'started' = 'true'::jsonb, '1: the line starts the quit');
select is(pg_temp.cs('2027-02-01T23:00:00+10:00') ->> 'day1', '2027-02-02', '1: Day 1 is the first 4am day after the last use');
select is(pg_temp.cs('2027-02-01T23:00:00+10:00') -> 'day', 'null'::jsonb, '1: the evening of the last use is not Day 1');
select is(pg_temp.cs('2027-02-02T04:30:00+10:00') -> 'day', '1'::jsonb, '1: 4:30am the next morning is Day 1');
-- A later line supersedes it: the last use was 2am (still 1 February's day).
select is(ops.record_quit_start('2027-02-02T02:00:00+10:00', '2027-02-02T02:05:00+10:00') -> 'accepted', '1'::jsonb, '1: a later line is written');
select is((select supersedes from ledger.event where kind = 'quit.started' order by occurred_at desc limit 1),
          (select id from ledger.event where kind = 'quit.started' order by occurred_at limit 1),
          '1: the later line names the one it supersedes');
select is((pg_temp.cs('2027-02-02T03:00:00+10:00') -> 'quit' ->> 'last_use_at')::timestamptz, timestamptz '2027-02-02T02:00:00+10:00', '1: the later line decides');
select is(pg_temp.cs('2027-02-02T03:00:00+10:00') ->> 'day1', '2027-02-02',
          '1: known-bad: a 2am last use is the day before by the 4am rule, so Day 1 is 2 February, not 3 February');
select throws_ok($$select ops.record_quit_start('2027-02-05T10:00:00+10:00', '2027-02-02T10:00:00+10:00')$$, '22023', null,
                 '1: a last use after the moment it is stated is refused');
set local role authenticated;
select throws_ok($$select ops.record_quit_start(now())$$, '42501', null, '1: the app cannot call the Mac path');
reset role;
set local role anon;
select throws_ok($$select ops.record_quit_start(now())$$, '42501', null, '1: nor can the public key');
reset role;

-- ---------------------------------------------------------------------------
-- 2. Before Day 1: marks never count; cravings are kept, tagged, out of the record.
select pg_temp.rec('clean.status', '{"substance":"both","clean":true,"date":"2027-01-31"}', '2027-02-01T08:00:00+10:00');
select pg_temp.phone('craving.logged', '2027-02-01T15:00:00+10:00', '{"need":"bored","intensity":4}') as pre_craving \gset
select pg_temp.rec('craving.resolved', jsonb_build_object('craving_id', :'pre_craving', 'passed', true), '2027-02-01T15:12:00+10:00');
select pg_temp.phone('craving.logged', '2027-02-02T15:00:00+10:00', '{"need":"escape","intensity":3}') as c1 \gset
select pg_temp.rec('craving.resolved', jsonb_build_object('craving_id', :'c1', 'passed', true), '2027-02-02T15:11:00+10:00');
select pg_temp.phone('craving.logged', '2027-02-03T16:00:00+10:00', '{"need":"reward","intensity":5}') as c2 \gset
select pg_temp.rec('craving.resolved', jsonb_build_object('craving_id', :'c2', 'passed', false), '2027-02-03T16:12:00+10:00');
select is(pg_temp.cs('2027-02-02T03:00:00+10:00') -> 'cravings_today' -> 0 -> 'pre_quit', 'true'::jsonb, '2: a craving before Day 1 is kept and tagged pre-quit');
select is(pg_temp.cs('2027-02-04T12:00:00+10:00') -> 'record',
          '{"logged": 2, "passed": 1, "tier": "self_reported", "pre_quit": 1, "resolved": 2}'::jsonb,
          '2: the record counts cravings from Day 1 only: 1 of 2 passed, the pre-quit one apart');
select is(ledger.reply(:'c2', '2027-02-03T16:00:20+10:00') ->> 'body',
          'Reward: you train because that''s who you are now. The sauna is the reward, then the next block. 1 of 1 passed. Ten minutes.',
          '2: known-bad: the craving reply''s record leaves out the passed pre-quit craving (it would say 2 of 2)');
select is(pg_temp.cs('2027-02-04T12:00:00+10:00') -> 'confirmed_total', '0'::jsonb,
          '2: known-bad: a confirmed mark for 31 January, before Day 1, never counts');

-- ---------------------------------------------------------------------------
-- 3. Confirmed means answered after the day ended. Day 1 marked "clean so far"
-- at 8:30pm; answered by the morning question at 7:31am.
select pg_temp.rec('clean.status', '{"substance":"weed","clean":true,"date":"2027-02-02"}', '2027-02-02T20:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"vape","clean":true,"date":"2027-02-02"}', '2027-02-02T20:30:10+10:00');
select is(pg_temp.cs('2027-02-02T21:00:00+10:00') -> 'today', '{"vape": true, "weed": true}'::jsonb, '3: the evening marks show as clean so far');
select is(pg_temp.cs('2027-02-02T21:00:00+10:00') -> 'confirmed_total', '0'::jsonb, '3: known-bad: marks during the day confirm nothing');
select pg_temp.phone('clean.status', '2027-02-03T07:31:00+10:00', '{"substance":"both","clean":true,"date":"2027-02-02","via":"ask"}');
select is(pg_temp.cs('2027-02-03T08:00:00+10:00') -> 'confirmed_total', '1'::jsonb, '3: the morning answer confirms the day that ended');
-- 4 February: weed answered late, nicotine never. 5 February: answered three days later.
select pg_temp.rec('clean.status', '{"substance":"weed","clean":true,"date":"2027-02-04"}', '2027-02-05T08:00:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"weed","clean":true,"date":"2027-02-05"}', '2027-02-08T09:00:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"vape","clean":true,"date":"2027-02-05"}', '2027-02-08T09:00:05+10:00');
select ok(pg_temp.cs('2027-02-06T12:00:00+10:00') -> 'open_days' ? '2027-02-04', '3: known-bad: weed alone does not confirm a day');
select ok(pg_temp.cs('2027-02-06T12:00:00+10:00') -> 'open_days' ? '2027-02-05', '3: 5 February is open before its answer');
select ok(not (pg_temp.cs('2027-02-08T12:00:00+10:00') -> 'open_days' ? '2027-02-05'), '3: any later answer confirms it');

-- ---------------------------------------------------------------------------
-- 4. An unanswered day holds the count: Day N runs on, "N of M confirmed" beside it.
select is(pg_temp.cs('2027-02-06T12:00:00+10:00') -> 'day', '5'::jsonb, '4: known-bad: three unanswered days do not reset the count (it read 0)');
select is(pg_temp.cs('2027-02-06T12:00:00+10:00') -> 'confirmed', '1'::jsonb, '4: one of the days so far is confirmed');
select is(pg_temp.cs('2027-02-06T12:00:00+10:00') -> 'confirmable', '4'::jsonb, '4: of four days that have ended');
select is(pg_temp.cs('2027-02-06T12:00:00+10:00') -> 'open_days', '["2027-02-05", "2027-02-04", "2027-02-03"]'::jsonb, '4: the open days, newest first');
select is(pg_temp.cs('2027-02-08T12:00:00+10:00') -> 'day', '7'::jsonb, '4: Day 7 on 8 February');
select is(pg_temp.cs('2027-02-08T12:00:00+10:00') ->> 'confirmed' || ' of ' || (pg_temp.cs('2027-02-08T12:00:00+10:00') ->> 'confirmable'), '2 of 6',
          '4: 2 of 6 confirmed after the late answer');

-- ---------------------------------------------------------------------------
-- 5. A slip lands on the day its own time falls in. Logged at 8:10am on
-- 9 February for 2:30am: that is 8 February by the 4am rule.
select is(pg_temp.rec('slip.logged', '{"substance":"vape","what":"one at 2:30"}', '2027-02-09T02:30:00+10:00') -> 'accepted', '1'::jsonb,
          '5: the slip is logged with its own time');
select is(pg_temp.cs('2027-02-09T03:00:00+10:00') -> 'slipped_today', 'true'::jsonb, '5: at 3am it is still 8 February''s slip');
select is(pg_temp.cs('2027-02-09T03:00:00+10:00') -> 'day', 'null'::jsonb, '5: on the slip day there is no number, never a large 0');
select is(pg_temp.cs('2027-02-09T03:00:00+10:00') -> 'last_slip' ->> 'at', '2027-02-08T16:30:00+00:00', '5: "Back on since" the slip''s own time');
select is(pg_temp.cs('2027-02-09T12:00:00+10:00') -> 'last_slip' ->> 'day', '2027-02-08', '5: known-bad: it lands on 8 February, not the day it was tapped');
select is(pg_temp.cs('2027-02-09T12:00:00+10:00') -> 'day', '1'::jsonb, '5: Day restarts at 1 the next day');
select is(pg_temp.cs('2027-02-09T12:00:00+10:00') -> 'longest_run', '6'::jsonb, '5: the longest run stays visible: 2 to 7 February');
select is(pg_temp.cs('2027-02-09T12:00:00+10:00') -> 'confirmed_total', '2'::jsonb, '5: total confirmed days stay visible');
select is(pg_temp.cs('2027-02-09T12:00:00+10:00') -> 'record' -> 'passed', '1'::jsonb, '5: every craving passed stays visible');
-- The morning answer "Slipped" names its day: it lands on 10 February, not 11.
select pg_temp.phone('slip.logged', '2027-02-11T07:31:00+10:00', '{"substance":"unknown","date":"2027-02-10","via":"ask"}');
select is(pg_temp.cs('2027-02-11T12:00:00+10:00') -> 'last_slip' ->> 'day', '2027-02-10', '5: a slip that names its day lands on that day');
select is(pg_temp.cs('2027-02-11T12:00:00+10:00') -> 'day', '1'::jsonb, '5: and today, 11 February, is Day 1');
select is(pg_temp.cs('2027-02-11T12:00:00+10:00') -> 'slip_days', '2'::jsonb, '5: two slip days');

-- ---------------------------------------------------------------------------
-- 6. A clean tap never erases a slip; a correction that names it does.
select pg_temp.rec('slip.logged', '{"substance":"weed","what":"test"}', '2027-02-12T21:00:00+10:00') -> 'ids' ->> 0 as s12 \gset
select pg_temp.rec('clean.status', '{"substance":"weed","clean":true,"date":"2027-02-12"}', '2027-02-12T21:30:00+10:00');
select pg_temp.rec('clean.status', '{"substance":"vape","clean":true,"date":"2027-02-12"}', '2027-02-12T21:30:05+10:00');
select pg_temp.phone('clean.status', '2027-02-13T07:31:00+10:00', '{"substance":"both","clean":true,"date":"2027-02-12","via":"ask"}');
select is(pg_temp.cs('2027-02-13T12:00:00+10:00') -> 'last_slip' ->> 'day', '2027-02-12', '6: known-bad: later clean taps and a morning "Clean" leave the slip standing');
select is(pg_temp.cs('2027-02-13T12:00:00+10:00') -> 'day', '1'::jsonb, '6: so 13 February is Day 1');
select pg_temp.phone('water.logged', '2027-02-13T12:00:00+10:00', '{"bottles":1}') as water \gset
select is(pg_temp.rec('slip.corrected', jsonb_build_object('slip_id', :'water'), '2027-02-13T12:30:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'slip_id_must_name_a_slip', '6: known-bad: a correction must name a slip');
select is(pg_temp.rec('slip.corrected', jsonb_build_object('slip_id', :'s12', 'reason', 'a test tap'), '2027-02-13T12:30:00+10:00') -> 'accepted', '1'::jsonb,
          '6: the correction names the slip');
select is((select supersedes::text from ledger.event where kind = 'slip.corrected'), :'s12', '6: and is carried as supersedes');
select is(pg_temp.cs('2027-02-13T13:00:00+10:00') -> 'day', '3'::jsonb, '6: the corrected day counts again: Day 3 since the 10 February slip');
select ok(not (pg_temp.cs('2027-02-13T13:00:00+10:00') -> 'open_days' ? '2027-02-12'), '6: 12 February is confirmed by its morning answer');

-- ---------------------------------------------------------------------------
-- 7. The question stays open on Today until answered; one push at 11:00.
select is(pg_temp.td('2027-02-14T08:00:00+10:00') -> 'now_card' ->> 'kind', 'confirm', '7: Today asks about the day that ended');
select is(pg_temp.td('2027-02-14T08:00:00+10:00') -> 'now_card' ->> 'title', 'Last night clean?', '7: in his words');
select is(pg_temp.td('2027-02-14T08:00:00+10:00') -> 'now_card' ->> 'url', '/clean#ask', '7: it opens the answer on Clean');
select is(pg_temp.td('2027-02-14T08:00:00+10:00') -> 'clean' -> 'ask' ->> 'day', '2027-02-13', '7: Today carries the day it asks about');
select is(pg_temp.td('2027-02-14T08:00:00+10:00') -> 'clean' -> 'day', pg_temp.cs('2027-02-14T08:00:00+10:00') -> 'day',
          '7: Today and Clean read one count');
select is(nudge.tick('2027-02-14T10:59:30+10:00') ->> 'queued', '0', '7: nothing before 11:00');
select is(nudge.tick('2027-02-14T11:00:30+10:00') ->> 'queued', '1', '7: the reminder at 11:00');
select is(pg_temp.ask_sent('2027-02-14 11:00'), 1::bigint, '7: one reminder for the day');
select is(nudge.tick('2027-02-14T11:02:00+10:00') ->> 'queued', '0', '7: reminded once, then it waits');
select pg_temp.phone('clean.status', '2027-02-14T11:20:00+10:00', '{"substance":"both","clean":true,"date":"2027-02-13","via":"ask"}');
select nudge.tick('2027-02-14T11:30:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'clean_ask' and slot = '2027-02-14 11:00'), timestamptz '2027-02-14T11:20:00+10:00',
          '7: the reminder is acted on by the answer');
select is(pg_temp.td('2027-02-14T12:00:00+10:00') -> 'clean' -> 'ask' ->> 'day', '2027-02-11',
          '7: an earlier unanswered day stays open on Today after yesterday is answered');
select is(pg_temp.td('2027-02-14T12:00:00+10:00') -> 'now_card' ->> 'title', 'Thu 11 Feb clean?', '7: named by its date');
select is(pg_temp.cs('2027-02-14T12:00:00+10:00') -> 'open_days', '["2027-02-11", "2027-02-09", "2027-02-07", "2027-02-06", "2027-02-04", "2027-02-03"]'::jsonb,
          '7: Clean lists every open day since Day 1');
-- Known-bad: yesterday answered before 11:00, no reminder.
select pg_temp.phone('clean.status', '2027-02-15T07:40:00+10:00', '{"substance":"both","clean":true,"date":"2027-02-14","via":"ask"}');
select nudge.tick('2027-02-15T11:00:30+10:00');
select is(pg_temp.ask_sent('2027-02-15 11:00'), 0::bigint, '7: known-bad: no reminder when the day is already answered');
-- Known-bad: a switched-off rule row sends nothing.
update nudge.rule set enabled = false where key = 'clean_ask';
select nudge.tick('2027-02-16T11:00:30+10:00');
select is(pg_temp.ask_sent('2027-02-16 11:00'), 0::bigint, '7: known-bad: a disabled rule row sends nothing');
update nudge.rule set enabled = true where key = 'clean_ask';

-- ---------------------------------------------------------------------------
-- 8. The alarm reply carries the question and the two answers.
select pg_temp.phone('alarm.stopped', '2027-02-16T07:31:00+10:00', '{"label":"Wake"}') as wake16 \gset
select is(ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') ->> 'question', 'Last night clean?', '8: the alarm reply asks about the night');
select is(ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') ->> 'day', '2027-02-15', '8: for the day that just ended');
select is(ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') -> 'answers' -> 0,
          '{"kind": "clean.status", "label": "Clean", "payload": {"via": "ask", "date": "2027-02-15", "clean": true, "substance": "both"}}'::jsonb,
          '8: the first answer is one clean line for both');
select is(ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') -> 'answers' -> 1,
          '{"kind": "slip.logged", "label": "Slipped", "payload": {"via": "ask", "date": "2027-02-15", "substance": "unknown"}}'::jsonb,
          '8: the second is one slip line naming the day');
select ok(extensions.jsonb_matches_schema((select payload_schema from ledger.event_kind where kind = 'slip.logged')::json,
                                          ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') -> 'answers' -> 1 -> 'payload'),
          '8: the slip answer passes its schema as it stands');
select is(pg_temp.phone('clean.status', '2027-02-16T07:31:40+10:00', ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') -> 'answers' -> 0 -> 'payload') is not null,
          true, '8: the phone posts the clean answer as it stands, and the ledger takes it');
select is(ledger.reply(:'wake16', '2027-02-16T07:31:20+10:00') ->> 'title', 'Up at 7:31.', '8: the reply keeps its title');
select pg_temp.phone('alarm.stopped', '2027-02-17T07:31:00+10:00', '{"label":"Wake"}') as wake17 \gset
select pg_temp.phone('clean.status', '2027-02-17T07:00:00+10:00', '{"substance":"both","clean":true,"date":"2027-02-16","via":"clean"}');
select is(ledger.reply(:'wake17', '2027-02-17T07:31:20+10:00') -> 'question', null, '8: known-bad: no question when the night is already answered');

-- ---------------------------------------------------------------------------
-- 9. The cash check. An ATM withdrawal from the bank feed (no time) and one
-- from a bank alert (2:10pm) that the feed later confirms.
select pg_temp.feed(9001, -50.00, 'ATM WITHDRAWAL NAB TOOWONG', '2027-02-20', '2027-02-20T10:00:00+10:00') as atm1 \gset
select pg_temp.feed(9002, -42.10, 'WOOLWORTHS JINDALEE', '2027-02-20', '2027-02-20T10:00:00+10:00');
select pg_temp.feed(9003, 100.00, 'ATM DEPOSIT NAB TOOWONG', '2027-02-20', '2027-02-20T10:00:00+10:00');
select is(nudge.tick('2027-02-20T10:01:00+10:00') ->> 'asked', '1', '9: one question for the ATM withdrawal');
select is((select body from nudge.question where about_event_id = :'atm1'), 'Cash $50.00 on Sat 20 Feb: what for?', '9: the feed gives the day, not a time');
select is(pg_temp.cash_q(), 1::bigint, '9: known-bad: no question for a Woolworths purchase or a cash deposit');
select is(nudge.tick('2027-02-20T10:02:00+10:00') ->> 'asked', '0', '9: asked once');
select pg_temp.phone('bank.notified', '2027-02-21T14:10:00+10:00', '{"app":"NAB","raw":"You withdrew $80.00 at ATM NAB TOOWONG on your card ending 5678"}') as atm2 \gset
select is(nudge.tick('2027-02-21T14:11:00+10:00') ->> 'asked', '1', '9: the alert raises its question the same day');
select is((select body from nudge.question where about_event_id = :'atm2'), 'Cash $80.00 at 2:10pm: what for?', '9: with the time');
select pg_temp.feed(9004, -80.00, 'ATM WITHDRAWAL NAB TOOWONG', '2027-02-21', '2027-02-22T07:00:00+10:00');
select is(nudge.tick('2027-02-22T07:01:00+10:00') ->> 'asked', '0', '9: the feed''s sighting of the same withdrawal asks nothing more');
select is(pg_temp.cash_q(), 2::bigint, '9: two withdrawals, two questions');
select is(jsonb_array_length(app._questions('2027-02-22T08:00:00+10:00')), 2, '9: both are open');
select is(jsonb_typeof(app.inbox() -> 'questions'), 'array', '9: the Inbox carries the open questions');
select is((select jsonb_agg(a ->> 'label') from jsonb_array_elements(app._questions('2027-02-22T08:00:00+10:00') -> 0 -> 'answers') a),
          '["Normal", "Not normal"]'::jsonb, '9: one-tap answers, Normal and Not normal (blueprint B17; known-bad: it listed five, the pen named in red)');
select ok(app._questions('2027-02-22T08:00:00+10:00')::text !~* '\mpen\M', '9: no answer names the pen after the out list');
select is((select a ->> 'open' from jsonb_array_elements((select q -> 'answers' from jsonb_array_elements(app._questions('2027-02-22T08:00:00+10:00')) q
                                                          where q ->> 'about_event_id' = :'atm2')) a where a ->> 'label' = 'Not normal'),
          '/clean?slip=1&date=2027-02-21&at=2027-02-21T14:10', '9: Not normal opens the slip form on the day and at the time of the cash');
select is((select a ->> 'open' from jsonb_array_elements((select q -> 'answers' from jsonb_array_elements(app._questions('2027-02-22T08:00:00+10:00')) q
                                                          where q ->> 'about_event_id' = :'atm1')) a where a ->> 'label' = 'Not normal'),
          '/clean?slip=1&date=2027-02-20', '9: a withdrawal the feed saw first opens the slip form on its day, time unknown');
select is(jsonb_array_length(pg_temp.td('2027-02-22T08:00:00+10:00') -> 'questions'), 2, '9: Today carries the open questions');
select is(pg_temp.td('2027-02-22T08:00:00+10:00') -> 'now_card' ->> 'kind', 'confirm', '9: the morning question outranks a cash question');
select is(pg_temp.rec('cash.explained', jsonb_build_object('txn_event_id', :'atm1', 'answer', 'not_normal'), '2027-02-22T08:05:00+10:00') -> 'accepted', '1'::jsonb,
          '9: "Not normal" is one tap, written as the answer');
select is((select count(*) from ledger.event where kind = 'slip.logged' and payload ->> 'cash_event_id' = :'atm1'), 0::bigint,
          '9: and writes no slip by itself: the slip form is his to fill');
select is(jsonb_array_length(app._questions('2027-02-22T08:10:00+10:00')), 1, '9: an answered question leaves the Inbox at once');
select nudge.tick('2027-02-22T08:11:00+10:00');
select isnt((select acted_at from nudge.question where about_event_id = :'atm1'), null, '9: and is recorded as acted on');
select is(pg_temp.rec('cash.explained', jsonb_build_object('txn_event_id', :'atm2', 'answer', 'pen'), '2027-02-22T08:20:00+10:00') -> 'accepted', '2'::jsonb,
          '9: "the pen" writes the answer and a slip in one call');
select is((select day_key::text || '/' || (payload ->> 'substance') || '/' || (payload ->> 'cash_event_id')
             from ledger.event where kind = 'slip.logged' and payload ->> 'via' = 'cash'),
          '2027-02-21/weed/' || :'atm2', '9: the slip lands on the day of the cash and names it');
select is(pg_temp.cs('2027-02-22T09:00:00+10:00') -> 'last_slip' ->> 'day', '2027-02-21', '9: and the count reads it');
select is(pg_temp.rec('cash.explained', jsonb_build_object('txn_event_id', :'water', 'answer', 'food'), '2027-02-22T08:30:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'txn_event_id_must_name_a_money_line', '9: known-bad: an answer must name a money line');
update nudge.rule set enabled = false where key = 'cash_check';
select pg_temp.feed(9005, -20.00, 'ATM WITHDRAWAL NAB TOOWONG', '2027-02-23', '2027-02-23T10:00:00+10:00');
select is(nudge.tick('2027-02-23T10:01:00+10:00') ->> 'asked', '0', '9: known-bad: a disabled rule row asks nothing');
update nudge.rule set enabled = true where key = 'cash_check';
select is(nudge.tick('2027-02-23T10:02:00+10:00') ->> 'asked', '1', '9: switched back on, it asks');
select is((select count(*) from nudge.sent where rule_key = 'cash_check'), 0::bigint, '9: a question is never a push');
-- Before any quit line (December), with nothing else due, the cash question is the Now card.
select pg_temp.feed(9006, -60.00, 'ATM WITHDRAWAL NAB TOOWONG', '2026-12-20', '2026-12-20T10:00:00+10:00') as atm_dec \gset
select is(nudge.tick('2026-12-20T10:01:00+10:00') ->> 'asked', '1', '9: a December withdrawal is asked about');
select is(pg_temp.td('2026-12-20T10:05:00+10:00') -> 'now_card' ->> 'kind', 'question', '9: Today leads with an open cash question once nothing else is due');
select is(pg_temp.td('2026-12-20T10:05:00+10:00') -> 'now_card' ->> 'title', 'Cash $60.00 on Sun 20 Dec: what for?', '9: in his words');
-- Seventh pass: the fee, the spellings, the cash part, the pen twice.
select pg_temp.feed(9101, -3.00, 'ATM OPERATOR FEE', '2027-02-24', '2027-02-24T10:00:00+10:00') as fee1 \gset
select pg_temp.feed(9102, -40.00, 'WDL ATM NAB TOOWONG', '2027-02-24', '2027-02-24T10:00:00+10:00') as wdl1 \gset
select is(nudge.tick('2027-02-24T10:01:00+10:00') ->> 'asked', '1', '9: a withdrawal with its $3 operator fee is one question (it asked two)');
select is((select count(*) from nudge.question where about_event_id = :'fee1'), 0::bigint, '9: the fee under $5 is part of the withdrawal, not its own question');
select is((select body from nudge.question where about_event_id = :'wdl1'), 'Cash $40.00 on Wed 24 Feb: what for?', '9: the question names the cash');
select pg_temp.feed(9103, -2.50, 'ATM OPERATOR FEE', '2027-02-25', '2027-02-25T10:00:00+10:00') as fee2 \gset
select pg_temp.feed(9104, -50.00, 'EFTPOS CASH-OUT WOOLWORTHS', '2027-02-25', '2027-02-25T10:00:00+10:00') as hyph \gset
select is(nudge.tick('2027-02-25T10:01:00+10:00') ->> 'asked', '2', '9: a fee with no withdrawal that day is still asked about, and so is the hyphenated cash-out');
select is((select count(*) from nudge.question where about_event_id in (:'fee2', :'hyph')), 2::bigint, '9: known-bad: "CASH-OUT" was not matched');
select is(array[money.is_cash('EFTPOS CASH-OUT WOOLWORTHS'), money.is_cash('woolworths cash out'), money.is_cash('Woolworths Cashout'),
                money.is_cash('PURCHASE WITH CASH OUT'), money.is_cash('Cash-Out at Coles')],
          array[true, true, true, true, true], '9: cash-out, cash out, cashout and CASH OUT in any case');
select is(array[money.is_cash('CASHEW NUTS CO'), money.is_cash('CASH CONVERTERS'), money.is_cash('PATMOS CAFE')],
          array[false, false, false], '9: known-bad for a loose pattern: cashew, Cash Converters and patmos are not cash');
select is(array[money.cash_part('You spent $70.00 at WOOLWORTHS TOOWONG incl. $50.00 cash out'), money.cash_part('cash-out $20'),
                money.cash_part('EFTPOS PURCHASE WITH CASH OUT'), money.cash_part('$1,200.00 CASHOUT')],
          array[50.00, 20, null, 1200.00]::numeric[], '9: the cash part a text names, or none');
select pg_temp.phone('bank.notified', '2027-02-26T12:00:00+10:00', '{"app":"NAB","raw":"You spent $70.00 at WOOLWORTHS TOOWONG incl. $50.00 cash out"}') as part \gset
select is(nudge.tick('2027-02-26T12:01:00+10:00') ->> 'asked', '1', '9: a purchase with cash out raises one question');
select is((select body from nudge.question where about_event_id = :'part'), 'Cash $50.00 at 12:00pm: what for?',
          '9: about the $50 cash, not the $70 total (it asked about $70)');
select is(pg_temp.rec('cash.explained', jsonb_build_object('txn_event_id', :'atm2', 'answer', 'pen'), '2027-02-26T13:00:00+10:00') -> 'accepted', '0'::jsonb,
          '9: "the pen" answered twice writes nothing more');
select is((select count(*) from ledger.event where kind = 'slip.logged' and payload ->> 'cash_event_id' = :'atm2'), 1::bigint,
          '9: one slip per question (it wrote two)');

-- ---------------------------------------------------------------------------
-- 10. Every number keeps its tier; unmeasured is never a pass.
select is(pg_temp.cs('2027-02-14T12:00:00+10:00') ->> 'day_tier', 'derived', '10: the day count is derived');
select is(pg_temp.cs('2027-02-14T12:00:00+10:00') ->> 'confirmed_tier', 'self_reported', '10: confirmations are self-reported');
select is(pg_temp.cs('2027-02-14T12:00:00+10:00') -> 'quit' ->> 'tier', 'self_reported', '10: the quit line is self-reported');
select is(pg_temp.cs('2026-12-10T12:00:00+10:00') -> 'quit' ->> 'tier', 'derived', '10: the default quit date is derived, not reported');
select ok((pg_temp.cs('2027-02-14T12:00:00+10:00') ->> 'confirmed')::int < (pg_temp.cs('2027-02-14T12:00:00+10:00') ->> 'confirmable')::int,
          '10: known-bad: unanswered days are never counted as confirmed');
select is(pg_temp.td('2027-02-14T12:00:00+10:00') -> 'clean' ->> 'confirmed_tier', 'self_reported', '10: Today carries the tiers too');
select is((select tier from ledger.event where kind = 'cash.explained' limit 1), 'self_reported', '10: a cash answer is self-reported');
select is((select q ->> 'tier' from jsonb_array_elements(app._questions('2027-02-23T10:05:00+10:00')) q limit 1), 'measured',
          '10: the cash amount the question names is measured');

-- ---------------------------------------------------------------------------
-- 1 again: "Last one done" from the app. Last use 9pm on 1 March.
select is(pg_temp.rec('quit.started', '{"last_use_at":"2027-03-01T21:30:00+10:00"}', '2027-03-01T21:00:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'last_use_at_after_now', '1: known-bad: a last use after the tap is refused');
select is(pg_temp.rec('quit.started', '{"last_use_at":"yesterday"}', '2027-03-01T21:00:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'last_use_at_must_be_a_time', '1: known-bad: the last use must be a time');
select is(pg_temp.rec('quit.started', '{"last_use_at":"2027-03-01T21:00:00+10:00","client":"iphone"}', '2027-03-01T21:00:00+10:00') -> 'accepted', '1'::jsonb,
          '1: one tap on Clean writes the line');
select is((select source from ledger.event where kind = 'quit.started' order by occurred_at desc limit 1), 'app', '1: from the app');
select isnt((select supersedes from ledger.event where kind = 'quit.started' order by occurred_at desc limit 1), null, '1: superseding the line before');
select is(pg_temp.cs('2027-03-02T12:00:00+10:00') -> 'day', '1'::jsonb, '1: 2 March is Day 1 of the new start');
select is(pg_temp.cs('2027-03-02T12:00:00+10:00') ->> 'first_day1', '2027-02-02', 'C: the history still starts at the first Day 1');
select is(pg_temp.cs('2027-03-02T12:00:00+10:00') -> 'slip_days', '4'::jsonb,
          'C: February''s three slip days stay, and 1 March, the new last use, is a slip day (it said 0: the later line wiped them)');
select is(pg_temp.cs('2027-03-02T12:00:00+10:00') -> 'record' -> 'pre_quit', '1'::jsonb,
          'C: only the craving before the first Day 1 is pre-quit (it said 3: February''s cravings were re-tagged)');
select is(pg_temp.cs('2027-03-02T12:00:00+10:00') -> 'last_slip' ->> 'kind', 'quit.started', 'C: the new last use shows with the slips, by its own line');

-- ---------------------------------------------------------------------------
-- Seventh pass. Day 1 is 2 March (the line above). A craving passed on 2 March.
select pg_temp.phone('craving.logged', '2027-03-02T15:00:00+10:00', '{"need":"calm","intensity":3}') as c3 \gset
select pg_temp.rec('craving.resolved', jsonb_build_object('craving_id', :'c3', 'passed', true), '2027-03-02T15:10:00+10:00');
-- Between midnight and 4am the day before is named by its date: at 2am on
-- 4 March it is still 3 March's night, so 2 March is not "last night".
select is(pg_temp.cs('2027-03-04T02:00:00+10:00') -> 'ask' ->> 'question', 'Tue 2 Mar clean?',
          'A: at 2am the open day before is named by its date (it said "Last night clean?", the night before last)');
select pg_temp.phone('clean.status', '2027-03-04T07:31:00+10:00', '{"substance":"both","clean":true,"date":"2027-03-02","via":"ask"}');
select is(pg_temp.cs('2027-03-04T08:00:00+10:00') -> 'ask' ->> 'question', 'Last night clean?', 'A: from 4am the day that just ended is last night');
select pg_temp.phone('clean.status', '2027-03-04T08:05:00+10:00', '{"substance":"both","clean":true,"date":"2027-03-03","via":"ask"}');
-- A: a slip at 2am on 5 March, logged at 2:05 with the form's default ("Just
-- now", no date) lands on the night it happened in, 4 March.
select pg_temp.rec('slip.logged', '{"substance":"weed","via":"clean","client":"iphone"}', '2027-03-05T02:05:00+10:00');
select is(pg_temp.cs('2027-03-05T02:10:00+10:00') -> 'last_slip' ->> 'day', '2027-03-04', 'A: the 2am slip lands on 4 March, the night it happened in');
select is(pg_temp.cs('2027-03-05T02:10:00+10:00') -> 'slipped_today', 'true'::jsonb, 'A: tonight is the slip day');
select is(pg_temp.cs('2027-03-05T12:00:00+10:00') -> 'confirmed_total', pg_temp.cs('2027-03-05T01:50:00+10:00') -> 'confirmed_total',
          'A: known-bad: 3 March, answered clean, stays confirmed (the old default put the slip on it and un-confirmed it)');
-- C: a later quit.started corrects Day 1; the history stays.
select pg_temp.cs('2027-03-05T12:00:00+10:00') as c_before \gset
select is(pg_temp.rec('quit.started', '{"last_use_at":"2027-03-05T02:00:00+10:00","client":"iphone"}', '2027-03-05T12:05:00+10:00') -> 'accepted', '1'::jsonb,
          'C: "Last one done" after the slip');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') ->> 'day1', '2027-03-05', 'C: the current run''s Day 1 moves to 5 March');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') -> 'day', '1'::jsonb, 'C: Day 1');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') -> 'confirmed_total', :'c_before'::jsonb -> 'confirmed_total',
          'C: total confirmed days stay (it said 0)');
select ok((:'c_before'::jsonb ->> 'confirmed_total')::int >= 4, 'C: and they are the February and March days');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') -> 'longest_run', :'c_before'::jsonb -> 'longest_run', 'C: the longest run stays (it said 1)');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') -> 'record', :'c_before'::jsonb -> 'record', 'C: the craving record stays (it said 0 passed, all pre-quit)');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') -> 'record' -> 'passed', '2'::jsonb, 'C: 2 of 3 passed since the first Day 1');
select is(pg_temp.cs('2027-03-05T12:06:00+10:00') -> 'slip_days', :'c_before'::jsonb -> 'slip_days', 'C: the slip days stay');
select pg_temp.phone('craving.logged', '2027-03-05T12:30:00+10:00', '{"need":"bored","intensity":2}') as c4 \gset
select is(ledger.reply(:'c4', '2027-03-05T12:30:20+10:00') ->> 'body',
          'Bored: pick one now. Walk, sauna, Atomic Habits, build something. 2 of 3 passed. Ten minutes.',
          'C: the craving reply''s record counts from the first Day 1 too');
-- A mistaken line, then the correction back: the mistake is not a use.
select pg_temp.rec('quit.started', '{"last_use_at":"2027-03-05T12:40:00+10:00","client":"iphone"}', '2027-03-05T12:41:00+10:00');
select is(pg_temp.cs('2027-03-05T12:42:00+10:00') -> 'slipped_today', 'true'::jsonb, 'C: a later last use on today makes today a use day');
select pg_temp.rec('quit.started', '{"last_use_at":"2027-03-05T02:00:00+10:00","client":"iphone"}', '2027-03-05T12:45:00+10:00');
select is(pg_temp.cs('2027-03-05T12:46:00+10:00') -> 'slipped_today', 'false'::jsonb,
          'C: known-bad: a line moved back to an earlier last use was a mistake, not a use');
select is(pg_temp.cs('2027-03-05T12:46:00+10:00') -> 'day', '1'::jsonb, 'C: Day 1 again');

-- Seventh pass: a named day must be a real day.
select is(pg_temp.rec('clean.status', '{"substance":"weed","clean":true,"date":"2027-02-30"}', '2027-03-05T20:00:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'date_must_be_a_real_day', 'the app refuses 30 February (the pattern took it)');
select is(pg_temp.rec('slip.logged', '{"substance":"weed","date":"2027-13-01"}', '2027-03-05T20:00:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'date_must_be_a_real_day', 'and month 13');
select pg_temp.phone('clean.status', '2027-03-05T20:05:00+10:00', '{"substance":"vape","clean":true,"date":"2027-02-30"}');
select isnt(pg_temp.td('2027-03-05T20:10:00+10:00'), null, 'known-bad: a bad stored date from the phone never blanks Today (it threw)');
select is(pg_temp.td('2027-03-05T20:10:00+10:00') -> 'clean_today' -> 'vape', 'true'::jsonb, 'the mark counts for the day it was written');
update nudge.rule set enabled = true where key = 'N13';
select lives_ok($$select nudge.tick('2027-03-05T21:00:30+10:00')$$, 'nor stops the tick (N13 reads the marks'' days)');
update nudge.rule set enabled = false where key = 'N13';

-- ---------------------------------------------------------------------------
-- Night rule 16, the write side: every kind the app writes accepts client.
select is((select count(*) from ledger.event_kind
            where payload_schema -> 'properties' -> 'client' = '{"enum":["iphone","mac","other"]}'::jsonb
              and kind in ('craving.logged', 'craving.resolved', 'clean.status', 'slip.logged', 'checkin.morning', 'checkin.evening',
                           'note.captured', 'water.logged', 'water.corrected', 'want.logged', 'want.resolved', 'spend.judgement',
                           'plan.block_done', 'plan.block_skipped', 'quit.started', 'slip.corrected', 'cash.explained',
                           'quit.corrected')), 18::bigint,
          'rule 16: all 18 kinds the app writes accept client');
select is(pg_temp.rec('note.captured', '{"text":"from the Mac","client":"mac"}', '2027-03-02T12:10:00+10:00') -> 'accepted', '1'::jsonb,
          'rule 16: a line from the Mac carries client mac');
select is(pg_temp.rec('note.captured', '{"text":"x","client":"android"}', '2027-03-02T12:11:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'payload_does_not_match_schema', 'rule 16: known-bad: an unknown client is refused');
select is((select payload ->> 'client' from ledger.event where kind = 'note.captured' and payload ->> 'text' = 'from the Mac'), 'mac',
          'rule 16: the client is kept on the line');

-- The screens stay the owner's.
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000beef","role":"authenticated"}';
select is(pg_temp.cs('2027-03-02T12:00:00+10:00'), null, 'a stranger gets no Clean screen');
select is(app.inbox(), null, 'nor the Inbox questions');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
set local role authenticated;
select throws_ok($$select count(*) from nudge.question$$, '42501', null, 'a signed-in user cannot read the questions table directly');
select throws_ok($$select app._clean(now())$$, '42501', null, 'nor call the count''s helper');
reset role;

select * from finish();
rollback;
