-- Screens on the server: Today, the Timeline, Feeds, Setup steps, the Inbox,
-- the quit-day gate, the app's writes and the reply channel.
-- Build contract of 9 December, agent DB1. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(160);

-- David, a stranger, the phone, the owner setting and one live subscription.
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-00000000d0d0', 'test@example.com', now()),
  ('00000000-0000-0000-0000-00000000beef', 'stranger@example.com', now());
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'iphone-17-pro', 'iphone', repeat('a', 64));
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');
insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a1', repeat('k', 40), repeat('a', 16));

-- The phone writes one event at a Brisbane time; the server clock is the same moment.
create function pg_temp.phone(kind text, at text, payload jsonb default '{}') returns uuid language sql as $$
  select (ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.today(at text) returns jsonb language sql as $$ select app.today_summary(at::timestamptz) $$;
create function pg_temp.tl(day text, at text) returns jsonb language sql as $$ select app.timeline(day::date, at::timestamptz) $$;
create function pg_temp.step(key text) returns jsonb language sql as $$
  select s from jsonb_array_elements(app.setup_status() -> 'steps') s where s ->> 'key' = key $$;
create function pg_temp.feed(kind text) returns text language sql as $$
  select f ->> 'status' from jsonb_array_elements(app.feeds() -> 'feeds') f where f ->> 'kind' = kind $$;

-- ---------------------------------------------------------------------------
-- Nothing without a signed-in user.
select is(app.today_summary(), null, 'without a signed-in user Today is null');
select is(app.timeline(), null, 'without a signed-in user the Timeline is null');
select is(app.feeds(), null, 'without a signed-in user Feeds is null');
select is(app.inbox(), null, 'without a signed-in user the Inbox is null');
select is(app.gate_status(), null, 'without a signed-in user the gate is null');
select is(app.setup_status(), null, 'without a signed-in user Setup is null');

-- The tables.
select is((select count(*) from plan.block_template), 70::bigint, 'the weekday timetable is seeded: 14 blocks on each of 5 weekdays');
select throws_ok($$insert into ops.check_run (check_key, verdict) values ('verify:clock', 'GREEN')$$, '23514', null,
                 'a check run must be PASS, FAIL or DID_NOT_RUN');

-- The gate before any evidence.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.gate_status() ->> 'verdict', 'DID_NOT_RUN', 'the gate with no evidence at all is DID_NOT_RUN, never green');
select is(app.gate_status() -> 'proven', '0'::jsonb, 'the gate counts nothing proven');
select is(app.inbox() -> 'notes', '[]'::jsonb, 'an empty Inbox is an empty list, not an error');
select is(app.inbox() -> 'count_all', '0'::jsonb, 'an empty Inbox counts zero notes');
reset role;

-- ---------------------------------------------------------------------------
-- Wednesday 16 December. Docked 10:20pm the night before, one pick-up at
-- 1:12am, alarm stopped 7:31, water at 7:35, steps, a check-in at energy 4,
-- Instagram 9:55 to 10:07, a note, an Apple Pay tap, TikTok opened at noon
-- and never closed, a stray Instagram close at 4pm.
select pg_temp.phone('charger.connected',    '2026-12-15T22:20:00+10:00');
select pg_temp.phone('charger.disconnected', '2026-12-16T01:12:00+10:00');
select pg_temp.phone('charger.connected',    '2026-12-16T01:15:00+10:00');
select pg_temp.phone('alarm.stopped',        '2026-12-16T07:31:00+10:00', '{"label":"Wake"}') as wake_id \gset
select pg_temp.phone('charger.disconnected', '2026-12-16T07:33:00+10:00');
select pg_temp.phone('water.logged',         '2026-12-16T07:35:00+10:00', '{"bottles":1}');
select pg_temp.phone('health.steps',         '2026-12-16T07:50:00+10:00', '{"date":"2026-12-16","steps":450}');
select pg_temp.phone('checkin.morning',      '2026-12-16T08:05:00+10:00', '{"energy":4,"text":"ok"}') as checkin_id \gset
select pg_temp.phone('app.opened',           '2026-12-16T09:55:00+10:00', '{"app":"instagram"}') as open1 \gset
select pg_temp.phone('app.closed',           '2026-12-16T10:07:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('note.captured',        '2026-12-16T10:30:00+10:00', '{"text":"call the broker","via":"back_tap"}');
select pg_temp.phone('pay.tapped',           '2026-12-16T11:15:00+10:00', '{"raw":"Coles $12.30"}');
select pg_temp.phone('app.opened',           '2026-12-16T12:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2026-12-16T16:00:00+10:00', '{"app":"instagram"}');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';

-- Night.
select is((pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2026-12-15T22:20:00+10:00',
          'the dock is the charger interval covering the most of 11pm to 6am, starting at the first connect');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'a disconnect and reconnect inside the dock is one pick-up');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' -> 'off_phone_minutes', '551'::jsonb, 'time off the phone runs from the dock to the alarm stop');
select is((pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' ->> 'wake_at')::timestamptz, timestamptz '2026-12-16T07:31:00+10:00', 'wake is the first alarm stop between 5am and 11am');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' -> 'wake_confirmed', 'true'::jsonb, 'a water tap within 20 minutes confirms the wake');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' ->> 'tier', 'measured', 'a night with charger and alarm events is measured');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'night' ->> 'tier', 'unmeasured', 'a night with no events is unmeasured');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'night' -> 'docked_at', 'null'::jsonb, 'an unmeasured night has null fields, never a zero');

-- Morning and the day mode.
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'morning' ->> 'mode', 'peak', 'energy 4 is a Peak day');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'morning' ->> 'mode_tier', 'self_reported', 'the mode from a check-in is self-reported');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'morning' ->> 'mode', 'normal', 'no check-in defaults to Normal');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'morning' ->> 'mode_tier', 'unmeasured', 'a defaulted mode is unmeasured');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'morning' -> 'defaulted', 'true'::jsonb, 'a defaulted mode is flagged');

-- App sessions.
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'apps' -> 'instagram_minutes', '12'::jsonb, 'an open paired with its close is a session');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'apps' -> 'tiktok_minutes', '5'::jsonb, 'an open with no close yet runs to the clock');
select is(pg_temp.today('2026-12-16T16:30:00+10:00') -> 'apps' -> 'tiktok_minutes', '20'::jsonb, 'an open with no close is capped at 20 minutes');
select is(pg_temp.today('2026-12-16T16:30:00+10:00') -> 'apps' -> 'flagged_sessions', '1'::jsonb, 'the capped session is flagged');
select is(pg_temp.today('2026-12-16T16:30:00+10:00') -> 'apps' -> 'orphan_closes', '1'::jsonb, 'a close with no open is ignored and counted');
select is(pg_temp.today('2026-12-16T16:30:00+10:00') -> 'apps' -> 'total_minutes', '32'::jsonb, 'Instagram plus TikTok minutes');
select is(pg_temp.today('2026-12-16T16:30:00+10:00') -> 'apps' -> 'cap_minutes', '60'::jsonb, 'the cap is 60 minutes');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'apps' ->> 'tier', 'unmeasured', 'a day with no app events is unmeasured');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'apps' -> 'instagram_minutes', 'null'::jsonb, 'unmeasured minutes are null, not zero');

-- Steps and water.
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'steps' -> 'steps', '450'::jsonb, 'steps come from the latest health.steps for the day');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'steps' ->> 'tier', 'unmeasured', 'no steps today is unmeasured');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'water', '{"bottles": 1, "tier": "self_reported"}'::jsonb, 'water counts the day''s bottles');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'water', '{"bottles": null, "tier": "unmeasured"}'::jsonb, 'no water logged is unmeasured, not zero');

-- Blocks.
select is(jsonb_array_length(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks'), 14, 'a weekday has its 14 blocks');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-1100-gym'),
          'now', 'the block covering the clock is now');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-0730-other'),
          'missed', 'a past block with no event is missed');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-1230-other'),
          'upcoming', 'a later block is upcoming');
select is(app.record('plan.block_done', '{"block_id":"3-0830-work"}', '2026-12-16T11:00:00+10:00') -> 'accepted', '1'::jsonb, 'the app can mark a block done');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-0830-work'),
          'done', 'a block with a done event is done');
select is(jsonb_array_length(pg_temp.today('2026-12-19T10:00:00+10:00') -> 'blocks'), 0, 'the spec gives the weekend no timed blocks');

-- The Now card, in the brief's order.
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'now_card' ->> 'kind', 'block', 'with nothing overdue the Now card is the current block');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'now_card' ->> 'url', '/timeline', 'the block card opens the Timeline');
select app.record('craving.logged', '{"need":"calm","intensity":3}', '2026-12-16T12:00:00+10:00') -> 'ids' ->> 0 as craving_id \gset
select is(pg_temp.today('2026-12-16T12:10:00+10:00') -> 'now_card' ->> 'kind', 'craving', 'an open craving leads the Now card');
select is(pg_temp.today('2026-12-16T12:10:00+10:00') -> 'now_card' ->> 'url', '/clean?craving=' || :'craving_id', 'the craving card opens that craving');
select app.record('craving.resolved', jsonb_build_object('craving_id', :'craving_id', 'passed', true), '2026-12-16T12:12:00+10:00');
select is(pg_temp.today('2026-12-16T12:10:00+10:00') -> 'now_card' ->> 'kind', 'block', 'a resolved craving leaves the Now card');
select app.record('slip.logged', '{"substance":"vape","what":"one puff"}', '2026-12-16T12:30:00+10:00');
select is(pg_temp.today('2026-12-16T12:35:00+10:00') -> 'now_card' ->> 'kind', 'slip', 'a slip inside three hours is the follow-up card');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'kind', 'clean_tap', 'after 8pm with no clean marks the Now card is the clean tap');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'url', '/clean', 'the clean tap card opens Clean');
select app.record('clean.status', '{"substance":"weed","clean":true,"date":"2026-12-16"}', '2026-12-16T20:10:00+10:00');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'body', 'Nicotine is not marked yet. Not marked is not a pass.', 'one mark missing still asks');
select app.record('clean.status', '{"substance":"vape","clean":true,"date":"2026-12-16"}', '2026-12-16T20:11:00+10:00');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'kind', 'block', 'both marks made, the evening block is the card');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'clean_today', '{"vape": true, "weed": true, "tier": "self_reported"}'::jsonb, 'Today carries both clean marks');
select is(pg_temp.today('2026-12-17T07:45:00+10:00') -> 'now_card' ->> 'kind', 'checkin', 'before 9am with no check-in the Now card is the morning check-in');
select is(pg_temp.today('2026-12-17T07:45:00+10:00') -> 'now_card' ->> 'url', '/?checkin=1', 'the check-in card opens the check-in sheet');
select is(pg_temp.today('2026-12-17T05:00:00+10:00') -> 'now_card' ->> 'kind', 'next_block', 'before anything is due the Now card is the next block');
select is(pg_temp.today('2026-12-17T13:30:00+10:00') -> 'now_card' ->> 'kind', 'water', 'after 1pm with no water the Now card is water');
select is(pg_temp.today('2026-12-19T10:00:00+10:00') -> 'now_card' ->> 'kind', 'quiet', 'a Saturday morning with nothing due is quiet, and still opens the Timeline');
select is(pg_temp.today('2026-12-19T10:00:00+10:00') -> 'now_card' ->> 'url', '/timeline', 'every Now card has a url');
select is(jsonb_array_length(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'quick_actions'), 4, 'four quick actions');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'quick_actions' -> 0 ->> 'url', '/clean?log=1', 'Craving is the first quick action');

-- The keys the Today page reads today are kept.
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'events_today', '17'::jsonb, 'events_today still counts the day''s real events');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'cravings_today', '1'::jsonb, 'cravings_today is kept');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'open_craving', 'null'::jsonb, 'open_craving is kept');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') ->> 'day_key', '2026-12-16', 'day_key is kept');
select ok(pg_temp.today('2026-12-16T12:05:00+10:00') ? 'last_kind' and pg_temp.today('2026-12-16T12:05:00+10:00') ? 'days_on_system', 'last_kind and days_on_system are kept');

-- ---------------------------------------------------------------------------
-- The Timeline.
select is(app.timeline() ->> 'day_key', (((now() at time zone 'Australia/Brisbane') - interval '4 hours')::date)::text, 'the default day is today''s day key');
select is((select (s ->> 'start_at')::timestamptz from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'off_phone'), timestamptz '2026-12-16T04:00:00+10:00', 'the night dock is an off-phone segment clipped to the day''s 4am start');
select is((select (s ->> 'end_at')::timestamptz from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'off_phone'), timestamptz '2026-12-16T07:33:00+10:00', 'the off-phone segment ends at the pick-up');
select is((select s ->> 'label' from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'wake'),
          'Up at 7:31', 'the wake is a segment');
select alike((select s ->> 'label' from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'app_session' and s ->> 'label' like 'Tiktok%'),
          '%(no close seen)', 'a capped session says so');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'purchase'), 1::bigint, 'a tap is a purchase segment');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'craving'), 2::bigint, 'the craving and its verdict are craving segments');
select is(jsonb_array_length(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'unknown_gaps'), 2, 'two waking gaps over 90 minutes with no events are unknown');
select is((pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'unknown_gaps' -> 1 ->> 'start_at')::timestamptz, timestamptz '2026-12-16T12:30:00+10:00', 'the afternoon gap starts at the last event');
select is((pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'unknown_gaps' -> 1 ->> 'end_at')::timestamptz, timestamptz '2026-12-16T16:30:00+10:00', 'the afternoon gap runs to the clock');
select is((pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'unknown_gaps' -> 0 ->> 'start_at')::timestamptz, timestamptz '2026-12-16T08:05:00+10:00', 'the morning gap starts after the check-in');
select is((pg_temp.tl('2026-12-16', '2026-12-16T11:30:00+10:00') -> 'unknown_gaps' -> 0 ->> 'start_at')::timestamptz, timestamptz '2026-12-16T08:05:00+10:00', 'a gap under 90 minutes before the clock is not unknown');
select is(jsonb_array_length(pg_temp.tl('2026-12-16', '2026-12-16T11:30:00+10:00') -> 'unknown_gaps'), 1, 'only the morning gap at 11:30');
select is(pg_temp.tl('2026-12-18', '2026-12-18T12:00:00+10:00') -> 'segments', '[]'::jsonb, 'a day with nothing has no segments');
select is(pg_temp.tl('2026-12-18', '2026-12-18T12:00:00+10:00') -> 'unknown_gaps', '[]'::jsonb, 'a day with nothing has no unknown gaps: nothing is known to be waking');
select ok((select bool_and(s ? 'event_ids' and s ? 'tier') from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s),
          'every segment carries its event ids and tier');

-- ---------------------------------------------------------------------------
-- Feeds: stale, never, ok; the parser; the latest check.
reset role;
select pg_temp.phone('heartbeat', to_char((now() - interval '2 days') at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00', '{"battery":50}');
select pg_temp.phone('bank.notified', '2026-12-16T11:16:00+10:00', '{"app":"NAB","body":"You spent $12.30 at Coles"}');
select pg_temp.phone('pay.tapped', '2026-12-16T13:00:00+10:00', '{"raw":"Woolworths $8.00","merchant":"Woolworths","amount":8}');
insert into ops.check_run (check_key, verdict, ran_at, detail) values
  ('verify:clock', 'PASS', now() - interval '1 day', '{}'),
  ('verify:clock', 'FAIL', now(), '{"future_stamped": 1}');
-- Whether DB2's parser is installed (checked as the owner; the app role has no usage on schema money).
select (to_regprocedure('money.parse_alert(text,text)') is not null)::text as parser \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.feed('heartbeat'), 'stale', 'a heartbeat older than its gap is stale');
select is(pg_temp.feed('lift.set'), 'never', 'a kind never seen is never');
select is(pg_temp.feed('water.logged'), 'ok', 'a kind with no expected gap is ok once seen');
select is(pg_temp.feed('alarm.stopped'), 'ok', 'a kind inside its gap is ok');
select is((select count(*) from jsonb_array_elements(app.feeds() -> 'feeds') f where f ->> 'kind' = 'test.ping'), 0::bigint, 'test pings are not a feed');
select is(app.feeds() -> 'parser_present', to_jsonb(:'parser'::boolean), 'Feeds says whether the alert parser exists');
select is((select count(*) from jsonb_array_elements(app.feeds() -> 'unreadable') u where u ->> 'raw' = 'Coles $12.30'), 1::bigint,
          'a tap with raw text and no amount is unreadable');
select is((select count(*) from jsonb_array_elements(app.feeds() -> 'unreadable') u where u ->> 'raw' = 'Woolworths $8.00'), 0::bigint,
          'a tap with an amount is readable');
select ok(case when not :'parser'::boolean
               then exists (select 1 from jsonb_array_elements(app.feeds() -> 'unreadable') u where u ->> 'kind' = 'bank.notified')
               else true end,
          'with no parser every bank alert is unreadable, which is the truth');
select is((select f ->> 'verdict' from jsonb_array_elements(app.feeds() -> 'checks') f where f ->> 'check_key' = 'verify:clock'), 'FAIL', 'the latest run of each check is shown');
select is(jsonb_array_length(app.feeds() -> 'checks'), 1, 'one row per check');

-- ---------------------------------------------------------------------------
-- Setup steps, proven only by evidence.
select is(jsonb_array_length(app.setup_status() -> 'steps'), 21, 'every phone step from RUNBOOK Part 4 is listed');
select is(app.setup_status() -> 'phone' ->> 'name', 'iphone-17-pro', 'the existing phone key is kept');
select is(app.setup_status() -> 'push' -> 'subscriptions', '1'::jsonb, 'the existing push key is kept');
select is(pg_temp.step('tick') ->> 'state', 'waiting', 'the rules tick is waiting when it has never run');
select is(pg_temp.step('alerts') ->> 'state', 'waiting', 'a subscription with no delivered alert is not proof');
select is(pg_temp.step('craving') ->> 'state', 'waiting', 'a craving logged from the app does not prove DOS Craving');
select is(pg_temp.step('n6') ->> 'state', 'waiting', 'no follow-up acted on yet');
select is(pg_temp.step('charger') ->> 'state', 'proven', 'a dock and a pick-up prove the charger automations');
select is(pg_temp.step('apps') ->> 'state', 'proven', 'Instagram and TikTok opens prove the app automations');
select is(pg_temp.step('checks') ->> 'state', 'proven', 'a verify:clock run inside 26 hours proves the nightly checks');
select alike(pg_temp.step('checks') ->> 'evidence', 'verify:clock FAIL%', 'the checks step shows the latest verdict');
select is(pg_temp.step('phone_key') ->> 'state', 'proven', 'an active iphone key is proven');
reset role;
insert into ops.setting (key, value) values ('rules_last_tick', (now() - interval '10 minutes')::text);
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.step('tick') ->> 'state', 'stale', 'a tick older than three minutes is stale (the known-bad fixture)');
select alike(pg_temp.step('tick') ->> 'evidence', '%10 min ago', 'a stale step says how old its evidence is');
reset role;
update ops.setting set value = (now() - interval '30 seconds')::text where key = 'rules_last_tick';
insert into nudge.sent (id, rule_key, title, body, url, subscription_id, delivered, sent_at)
values ('00000000-0000-0000-0000-0000000000b1', 'canary', 'Hello', 'Body', '/setup', '00000000-0000-0000-0000-0000000000a1', true, now() - interval '1 hour');
select pg_temp.phone('craving.logged', '2026-12-16T15:00:00+10:00', '{"need":"bored","intensity":2}') as phone_craving \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.step('tick') ->> 'state', 'proven', 'a tick inside three minutes is proven');
select is(pg_temp.step('alerts') ->> 'state', 'proven', 'a delivered alert proves alerts');
select is(pg_temp.step('craving') ->> 'state', 'proven', 'a craving from the phone proves DOS Craving');
select is(pg_temp.step('action_button') ->> 'state', 'proven', 'and the Action Button');
select ok((select bool_and(s ? 'how' and s ? 'title' and s ? 'evidence') from jsonb_array_elements(app.setup_status() -> 'steps') s),
          'every step names its runbook section, title and evidence');

-- ---------------------------------------------------------------------------
-- The gate: FAIL with three of four, PASS with all four.
select is(app.gate_status() ->> 'verdict', 'FAIL', 'craving and clean tap alone fail the gate');
select is(app.gate_status() -> 'proven', '2'::jsonb, 'two of four');
reset role;
insert into nudge.sent (rule_key, title, body, url, subscription_id, about_event_id, delivered, sent_at, acted_at)
values ('N6', 'Did it pass?', '10 minutes up.', '/clean', '00000000-0000-0000-0000-0000000000a1', :'phone_craving', true,
        '2026-12-16T15:10:00+10:00', '2026-12-16T15:12:00+10:00');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.gate_status() ->> 'verdict', 'FAIL', 'three of four still fails the gate');
select is(app.gate_status() -> 'proven', '3'::jsonb, 'three of four');
select is(pg_temp.step('n6') ->> 'state', 'proven', 'an N6 acted on proves the follow-up step');
reset role;
insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, delivered, sent_at)
values ('N1', 'Dock the phone', '10:15.', '/', '00000000-0000-0000-0000-0000000000a1', '2026-12-16 22:15', true, '2026-12-16T22:15:30+10:00');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.gate_status() ->> 'verdict', 'PASS', 'all four proven passes the gate');
select is(app.gate_status() -> 'dock_alert' -> 'acted', 'false'::jsonb, 'the gate says whether the dock alert was acted on');

-- ---------------------------------------------------------------------------
-- The Inbox and the app's writes.
select is(app.record('note.captured', '{"text":"hi","via":"app"}', '2026-12-16T14:00:00+10:00') -> 'accepted', '1'::jsonb, 'the app can write a note');
select is(app.inbox() -> 'notes' -> 0 ->> 'text', 'hi', 'the Inbox lists notes newest first');
select is(app.inbox() -> 'notes' -> 1 ->> 'via', 'back_tap', 'a note keeps how it was captured');
select is(app.inbox() -> 'count_all', '2'::jsonb, 'the Inbox counts every note');
select is(jsonb_array_length(app.inbox(1) -> 'notes'), 1, 'the limit holds');
select is(app.record('lift.set', '{"exercise":"squat","kg":100,"reps":5}') -> 'rejected' -> 0 ->> 'reason', 'kind_not_allowed_from_app',
          'a registered kind the app may not write is refused');
select is(app.record('nonsense.kind', '{}') -> 'rejected' -> 0 ->> 'reason', 'kind_not_allowed_from_app', 'an unregistered kind is refused');
select is(app.record('note.captured', '{"via":"app"}') -> 'rejected' -> 0 ->> 'reason', 'payload_does_not_match_schema', 'schema validation still runs');
select is(app.record('water.logged', '{"bottles":1}', now(), 'bottle-1') -> 'accepted', '1'::jsonb, 'a water tap is written');
select is(app.record('water.logged', '{"bottles":1}', now(), 'bottle-1') -> 'duplicates', '1'::jsonb, 'the same tap twice counts once');
reset role;
select is((select count(*) from ops.ingest_error where item ->> 'kind' = 'nonsense.kind'), 0::bigint, 'a refused kind never reaches ingest');
select is((select tier from ledger.event where kind = 'plan.block_done'), 'self_reported', 'a block marked by the app is self-reported');

-- ---------------------------------------------------------------------------
-- Replies.
select is(ledger.reply(:'wake_id', '2026-12-16T07:31:20+10:00') ->> 'title', 'Up at 7:31.', 'the wake reply names the time');
select is(ledger.reply(:'wake_id', '2026-12-16T07:31:20+10:00') ->> 'body', 'Water, then the walk. 9 h 11 min off the phone.', 'the wake reply carries the time off the phone when the night is measured');
select pg_temp.phone('alarm.stopped', '2026-12-18T07:40:00+10:00') as wake2 \gset
select is(ledger.reply(:'wake2', '2026-12-18T07:40:20+10:00') ->> 'body', 'Water, then the walk.', 'an unmeasured night adds no number');
select is(ledger.reply(:'checkin_id', '2026-12-16T08:05:20+10:00') ->> 'title', 'Peak day.', 'the check-in reply names the mode');
select is(ledger.reply(:'open1', '2026-12-16T09:55:10+10:00') ->> 'body', '0 of 60 minutes used today.', 'the first open of the day shows 0 of 60 and no evening count');
select pg_temp.phone('app.opened', '2026-12-16T20:40:00+10:00', '{"app":"instagram"}') as o1 \gset
select is(ledger.reply(:'o1', '2026-12-16T20:40:10+10:00') ->> 'title', 'Instagram', 'the app reply is titled with the app');
select is(ledger.reply(:'o1', '2026-12-16T20:40:10+10:00') ->> 'body', '32 of 60 minutes used today. 1st open since 8pm.', 'minutes used of the cap and the count of opens since 8pm');
select pg_temp.phone('app.opened', '2026-12-16T20:50:00+10:00', '{"app":"instagram"}') as o2 \gset
select is(ledger.reply(:'o2', '2026-12-16T20:50:10+10:00') ->> 'body', '42 of 60 minutes used today. 2nd open since 8pm.', 'an open with no close before the next open counts up to 20 minutes');
select is(ledger.reply(:'o2', '2026-12-16T20:51:10+10:00'), null, 'an event over 60 seconds old gets no reply');
select is(ledger.reply(:'phone_craving', '2026-12-16T15:00:20+10:00') ->> 'title', 'Remember your potential. God''s watching.', 'the craving reply is unchanged');
select is(app._day_mode(4, 300), 'survival', 'under 6 hours off the phone forces Survival');

-- ---------------------------------------------------------------------------
-- A stranger and the public key.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000beef","role":"authenticated"}';
select is(app.today_summary(), null, 'a stranger gets no Today');
select is(app.timeline(), null, 'a stranger gets no Timeline');
select is(app.feeds(), null, 'a stranger gets no Feeds');
select is(app.inbox(), null, 'a stranger gets no Inbox');
select is(app.gate_status(), null, 'a stranger gets no gate');
select is(app.setup_status(), null, 'a stranger gets no Setup');
select throws_ok($$select app.record('note.captured', '{"text":"x"}')$$, '42501', null, 'a stranger cannot write');
select throws_ok($$select * from plan.block_template$$, '42501', null, 'a signed-in user cannot read the timetable directly');
select throws_ok($$select * from ops.check_run$$, '42501', null, 'a signed-in user cannot read check runs directly');
reset role;
set local role anon;
select throws_ok($$select app.today_summary()$$, '42501', null, 'the public key cannot call Today');
select throws_ok($$select app.timeline()$$, '42501', null, 'the public key cannot call the Timeline');
select throws_ok($$select app.feeds()$$, '42501', null, 'the public key cannot call Feeds');
select throws_ok($$select app.inbox()$$, '42501', null, 'the public key cannot call the Inbox');
select throws_ok($$select app.gate_status()$$, '42501', null, 'the public key cannot call the gate');
select throws_ok($$select app._night('2026-12-16', now())$$, '42501', null, 'the public key cannot call the internal derivations');
reset role;

select * from finish();
rollback;
