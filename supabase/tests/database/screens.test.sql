-- Screens on the server: Today, the Timeline, Feeds, Setup steps, the Inbox,
-- the quit-day gate, the app's writes and the reply channel.
-- Build contract of 9 December, agent DB1. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(484);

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
select is((select count(*) from plan.block_template), 75::bigint, 'the decided week is seeded: 75 blocks, weekend included');
select is((select count(*) from plan.block_template where id = '1-1230-other'), 0::bigint, 'the draft rows are gone (the old seed fails this)');
select is((select min(start_local) from plan.block_template where weekday between 1 and 5), time '07:30', 'the weekday alarm block is at 7:30');
select is((select min(start_local) from plan.block_template where weekday in (0, 6)), time '08:30', 'the weekend alarm block is at 8:30');
select is((select count(*) from plan.block_template where kind = 'gym' and start_local = '11:00' and end_local = '13:00' and weekday between 1 and 4),
          4::bigint, 'the gym is 11 to 1, Monday to Thursday');
select is((select count(*) from plan.block_template where kind = 'gym' and weekday not between 1 and 4), 0::bigint, 'no gym block on Friday or the weekend');
select is((select count(*) from plan.block_template where kind = 'learning' and start_local = '16:30' and end_local = '18:00'), 5::bigint,
          'learning or building in the afternoon, after the walk, every weekday');
select is((select count(*) from plan.block_template where title like '%Ellie%' and start_local >= '18:00'), 5::bigint, 'Ellie in the weekday evenings');
select is((select max(end_local) from plan.block_template), time '23:00', 'every day ends with lights out by 11');
select is((select count(distinct weekday) from plan.block_template where kind = 'winddown' and title like '%read%'), 7::bigint, 'a wind-down read every night');
select is((select count(*) from plan.block_template where title ilike '%pickleball%' and weekday in (0, 6)), 2::bigint, 'pickleball at the weekend');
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
-- Instagram 9:55 to 10:07, a note from the Lock Screen control, an Apple Pay
-- tap, TikTok opened at noon and never closed, a stray Instagram close at 4pm.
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
select pg_temp.phone('note.captured',        '2026-12-16T10:30:00+10:00', '{"text":"call the broker","via":"lock_screen"}');
select pg_temp.phone('pay.tapped',           '2026-12-16T11:15:00+10:00', '{"raw":"Coles $12.30"}');
select pg_temp.phone('app.opened',           '2026-12-16T12:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2026-12-16T16:00:00+10:00', '{"app":"instagram"}');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';

-- Night.
select is((pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2026-12-15T22:20:00+10:00',
          'the dock is the charger interval covering the most of 11pm to 6am, starting at the first connect');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'a disconnect and reconnect inside the dock is one pick-up');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' -> 'off_phone_minutes', '548'::jsonb,
          'time off the phone runs from the dock to the alarm stop, less the 3-minute pick-up whose both ends are logged (night rule 6; it said 551)');
select is(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'night' -> 'pickup_minutes', '3'::jsonb, 'the pick-up 1:12 to 1:15 is 3 minutes, both ends logged');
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
select is((pg_temp.today('2026-12-16T12:05:00+10:00') -> 'water') - 'event_ids' - 'last_logged_id',
          '{"bottles": 1, "tier": "self_reported", "logged": 1, "duplicates": 0, "corrected": 0}'::jsonb, 'water counts the day''s bottles');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'water' ->> 'tier', 'unmeasured', 'no water logged is unmeasured');
select is(pg_temp.today('2026-12-18T12:00:00+10:00') -> 'water' -> 'bottles', 'null'::jsonb, 'no water logged is null, not zero');

-- Blocks.
select is(jsonb_array_length(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks'), 13, 'a gym weekday has its 13 blocks');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-1100-gym'),
          'now', 'the block covering the clock is now');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-0730-other'),
          'missed', 'a past block with no event is missed');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-1300-other'),
          'upcoming', 'a later block is upcoming');
select is(app.record('plan.block_done', '{"block_id":"3-0830-work"}', '2026-12-16T11:00:00+10:00') -> 'accepted', '1'::jsonb, 'the app can mark a block done');
select is((select b ->> 'state' from jsonb_array_elements(pg_temp.today('2026-12-16T12:05:00+10:00') -> 'blocks') b where b ->> 'id' = '3-0830-work'),
          'done', 'a block with a done event is done');
select is(jsonb_array_length(pg_temp.today('2026-12-19T10:00:00+10:00') -> 'blocks'), 5, 'a Saturday has its five blocks');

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
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'title', 'Mark weed clean today.',
          'after a nicotine slip the tap offers weed only (known-bad: it asked to mark the slipped day clean)');
select app.record('clean.status', '{"substance":"weed","clean":true,"date":"2026-12-16"}', '2026-12-16T20:10:00+10:00');
select isnt(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'kind', 'clean_tap',
            'weed marked and nicotine slipped: nothing left to mark, so no clean tap (it asked for nicotine)');
select app.record('clean.status', '{"substance":"vape","clean":true,"date":"2026-12-16"}', '2026-12-16T20:11:00+10:00');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'now_card' ->> 'kind', 'block', 'both marks made, the evening block is the card');
select is(pg_temp.today('2026-12-16T20:30:00+10:00') -> 'clean_today', '{"vape": true, "weed": true, "tier": "self_reported"}'::jsonb, 'Today carries both clean marks');
select is(pg_temp.today('2026-12-17T07:45:00+10:00') -> 'now_card' ->> 'kind', 'checkin', 'before 9am with no check-in the Now card is the morning check-in');
select is(pg_temp.today('2026-12-17T07:45:00+10:00') -> 'now_card' ->> 'url', '/?checkin=1', 'the check-in card opens the check-in sheet');
select is(pg_temp.today('2026-12-17T05:00:00+10:00') -> 'now_card' ->> 'kind', 'next_block', 'before anything is due the Now card is the next block');
select is(pg_temp.today('2026-12-17T13:30:00+10:00') -> 'now_card' ->> 'kind', 'water', 'after 1pm with no water the Now card is water');
select is(pg_temp.today('2026-12-19T10:00:00+10:00') -> 'now_card' ->> 'title', 'Pickleball, or the gym', 'a Saturday morning''s card is its sport block');
select is(pg_temp.today('2026-12-16T23:30:00+10:00') -> 'now_card' ->> 'kind', 'quiet', 'after the last block, with everything marked, the card is quiet');
select is(pg_temp.today('2026-12-16T23:30:00+10:00') -> 'now_card' ->> 'url', '/timeline', 'every Now card has a url');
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
select is((select (s ->> 'end_at')::timestamptz from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'off_phone'), timestamptz '2026-12-16T07:31:00+10:00',
          'the off-phone segment ends at the wake end, the alarm stop, where Today ends the night (night rule 11; it ended at the 7:33 unplug)');
select is((select (s ->> 'start_at')::timestamptz || '|' || (s ->> 'end_at')::timestamptz from jsonb_array_elements(pg_temp.tl('2026-12-16', '2026-12-16T16:30:00+10:00') -> 'segments') s where s ->> 'type' = 'charger'),
          timestamptz '2026-12-16T07:31:00+10:00' || '|' || timestamptz '2026-12-16T07:33:00+10:00', 'and the two minutes to the unplug are drawn on the charger');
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
-- Feeds judge the clock against now(), so these lines are stamped relative to it.
create function pg_temp.local(at timestamptz) returns text language sql as $$
  select to_char(at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00' $$;
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000002', 'test-pocketsmith', 'pocketsmith', repeat('e', 64));
-- A bank-feed row: stamped 4am on the bank's date, delivered when the pull ran.
create function pg_temp.bank(bank_date date, delivered timestamptz, payload jsonb) returns uuid language sql as $$
  select (ledger.ingest(repeat('e', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'txn.synced', 'occurred_at', bank_date::text || 'T04:00:00+10:00',
            'payload', payload || jsonb_build_object('date', bank_date::text)))), delivered) -> 'ids' ->> 0)::uuid $$;
select pg_temp.phone('charger.connected', pg_temp.local(now() - interval '2 days'));
select pg_temp.phone('alarm.stopped', pg_temp.local(now() - interval '1 hour'));
select pg_temp.phone('water.logged', pg_temp.local(now() - interval '1 hour'), '{"bottles":1}');
select pg_temp.phone('bank.notified', '2026-12-16T11:16:00+10:00', '{"app":"NAB","body":"You spent $12.30 at Coles"}');
select pg_temp.phone('pay.tapped', '2026-12-16T13:00:00+10:00', '{"raw":"Woolworths $8.00","merchant":"Woolworths","amount":8}');
insert into ops.check_run (check_key, verdict, ran_at, detail) values
  ('verify:clock', 'PASS', now() - interval '1 day', '{}'),
  ('verify:clock', 'FAIL', now(), '{"future_stamped": 1}');
-- Whether DB2's parser is installed (checked as the owner; the app role has no usage on schema money).
select (to_regprocedure('money.parse_alert(text,text)') is not null)::text as parser \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.feed('charger.connected'), 'stale', 'a charger silent past its 26-hour gap is stale');
select is(pg_temp.feed('lift.set'), 'never', 'a kind never seen is never');
select is(pg_temp.feed('water.logged'), 'ok', 'a kind with no expected gap is ok once seen');
select is(pg_temp.feed('alarm.stopped'), 'ok', 'a kind inside its gap is ok');
-- The bank feed: alive by delivery and by the pull, never by the bank's date.
reset role;
select pg_temp.bank(((now() at time zone 'Australia/Brisbane') - interval '3 days')::date, now() - interval '3 days',
                    '{"pocketsmith_id":901,"amount":-12.3,"payee":"COLES"}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.feed('txn.synced'), 'stale', 'no delivery and no pull for 72 hours: the bank feed is stale (the known-bad fixture)');
select is((select f ->> 'clock' from jsonb_array_elements(app.feeds() -> 'feeds') f where f ->> 'kind' = 'txn.synced'), 'received_at',
          'the bank feed says which clock it is judged by');
select is(pg_temp.step('pocketsmith') ->> 'state', 'stale', 'and the Setup step agrees: stale');
reset role;
insert into ops.setting (key, value) values ('pocketsmith_last_pull', (now() - interval '1 hour')::text);
insert into ops.setting (key, value) values ('pocketsmith_last_result', '{"accepted":0,"fetched":0,"rejected":0}');
insert into ops.setting (key, value) values ('pocketsmith_last_error', 'not json');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.feed('txn.synced'), 'ok', 'a quiet weekend with the pull running is ok: the pull is the clock');
select is(pg_temp.step('pocketsmith') ->> 'state', 'proven', 'and the Setup step agrees: proven by the pull');
select is((select (f ->> 'last_seen_at')::timestamptz from jsonb_array_elements(app.feeds() -> 'feeds') f where f ->> 'kind' = 'txn.synced'),
          now() - interval '1 hour', 'the bank feed was last seen at the pull');
select is(app.feeds() -> 'pull' -> 'last_result' -> 'fetched', '0'::jsonb, 'Feeds carries the last pull''s outcome');
select is(app.feeds() -> 'pull' -> 'last_error', 'null'::jsonb, 'an unreadable pull error is null, not a failure of Feeds');
reset role;
delete from ops.setting where key in ('pocketsmith_last_pull', 'pocketsmith_last_result', 'pocketsmith_last_error');
select pg_temp.bank(((now() at time zone 'Australia/Brisbane') - interval '50 hours')::date, now() - interval '5 minutes',
                    '{"pocketsmith_id":902,"amount":-8,"payee":"WOOLWORTHS"}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.feed('txn.synced'), 'ok', 'a row dated two days back but delivered five minutes ago is ok');
select is((select count(*) from jsonb_array_elements(app.feeds() -> 'feeds') f where f ->> 'kind' = 'test.ping'), 0::bigint, 'test pings are not a feed');
select is(app.feeds() -> 'parser_present', to_jsonb(:'parser'::boolean), 'Feeds says whether the alert parser exists');
select is((select count(*) from jsonb_array_elements(app.feeds() -> 'unreadable') u where u ->> 'raw' = 'Coles $12.30'), 0::bigint,
          'a tap whose raw text Money reads as $12.30 is readable on Feeds too (it said unreadable while Money counted it)');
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
select is(pg_temp.step('charger') ->> 'state', 'stale', 'Setup agrees with Feeds: proven once, red while charger.connected is silent past its gap (the known-bad fixture)');
select alike(pg_temp.step('charger') ->> 'evidence', '%charger.connected silent past its gap%', 'the red step names the feed that stopped');
select is(pg_temp.step('apps') ->> 'state', 'proven', 'Instagram and TikTok opens prove the app automations');
select is(pg_temp.step('checks') ->> 'state', 'stale', 'a failing nightly check is red, never proven (the known-bad fixture)');
select alike(pg_temp.step('checks') ->> 'evidence', 'verify:clock FAIL%', 'the checks step shows the latest verdict');
select is(pg_temp.step('phone_key') ->> 'state', 'proven', 'an active iphone key is proven');
select is(pg_temp.step('note') ->> 'title', 'DOS Note (Lock Screen control)', 'DOS Note lives on the Lock Screen control');
select is(pg_temp.step('note') ->> 'how', '4.4 step 2', 'the note step cites RUNBOOK 4.4 step 2');
select is(pg_temp.step('water') ->> 'title', 'DOS Water (Lock Screen control)', 'DOS Water lives on the Lock Screen control');
select is(pg_temp.step('water') ->> 'how', '4.6', 'the water step cites RUNBOOK 4.6');
reset role;
insert into ops.setting (key, value) values ('rules_last_tick', (now() - interval '10 minutes')::text);
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.step('tick') ->> 'state', 'stale', 'a tick older than three minutes is stale (the known-bad fixture)');
select alike(pg_temp.step('tick') ->> 'evidence', '%10 min ago', 'a stale step says how old its evidence is');
reset role;
insert into ops.check_run (check_key, verdict, ran_at, detail) values ('verify:clock', 'DID_NOT_RUN', now() + interval '1 second', '{}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.step('checks') ->> 'state', 'waiting', 'a check that had nothing to judge is waiting, never green');
reset role;
insert into ops.check_run (check_key, verdict, ran_at, detail) values ('verify:clock', 'PASS', now() + interval '2 seconds', '{}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.step('checks') ->> 'state', 'proven', 'a PASS inside 26 hours proves the nightly checks');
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
select is(app.inbox() -> 'notes' -> 1 ->> 'via', 'lock_screen', 'a note from the Lock Screen control is valid and keeps how it was captured');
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
select is(ledger.reply(:'wake_id', '2026-12-16T07:31:20+10:00') ->> 'body', 'Water, then the walk. 9 h 8 min off the charger and off TikTok and Instagram.', 'the wake reply carries the time off the phone when the night is measured, less the logged pick-up (it said 9 h 11 min)');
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
-- The 9 December fixes, each with the fixture that broke the code before them.

-- The craving card's replacement line is the pack's banner line (phone/make.py NEEDS).
select pg_temp.phone('craving.logged', '2026-12-20T09:00:00+10:00', '{"need":"calm","intensity":2}') as cr_calm \gset
select pg_temp.phone('craving.logged', '2026-12-20T09:01:00+10:00', '{"need":"escape","intensity":2}') as cr_escape \gset
select pg_temp.phone('craving.logged', '2026-12-20T09:02:00+10:00', '{"need":"stimulation","intensity":2}') as cr_stim \gset
select pg_temp.phone('craving.logged', '2026-12-20T09:03:00+10:00', '{"need":"bored","intensity":2}') as cr_bored \gset
select pg_temp.phone('craving.logged', '2026-12-20T09:04:00+10:00', '{"need":"reward","intensity":2}') as cr_reward \gset
-- The reply's body starts with the line, then the record so far.
create function pg_temp.starts(id uuid, at text, line text) returns text language sql as $$
  select left(ledger.reply(id, at::timestamptz) ->> 'body', length(line) + 1) $$;
select is(pg_temp.starts(:'cr_calm', '2026-12-20T09:00:20+10:00', 'Calm: two breaths in, one long breath out, five times. Then Mac Miller or country, and a walk.'), 'Calm: two breaths in, one long breath out, five times. Then Mac Miller or country, and a walk. ', 'calm: the pack''s line');
select is(pg_temp.starts(:'cr_escape', '2026-12-20T09:01:20+10:00', 'Escape: walk 10, music on, or call Ellie.'), 'Escape: walk 10, music on, or call Ellie. ', 'escape: the pack''s line');
select is(pg_temp.starts(:'cr_stim', '2026-12-20T09:02:20+10:00', 'Stimulation: the hardest task on your list for 10 minutes, or the gym.'), 'Stimulation: the hardest task on your list for 10 minutes, or the gym. ', 'stimulation: the pack''s line');
select is(pg_temp.starts(:'cr_bored', '2026-12-20T09:03:20+10:00', 'Bored: pick one now. Walk, sauna, Atomic Habits, build something.'), 'Bored: pick one now. Walk, sauna, Atomic Habits, build something. ', 'bored: the pack''s line, no list that does not exist');
select is(pg_temp.starts(:'cr_reward', '2026-12-20T09:04:20+10:00', 'Reward: you train because that''s who you are now. The sauna is the reward, then the next block.'), 'Reward: you train because that''s who you are now. The sauna is the reward, then the next block. ', 'reward: the pack''s line answers the relapse thought, never "the gym was the win"');

-- Opens since 8pm: one definition across both apps, on the pause screen and on Today.
select pg_temp.phone('app.opened', '2026-12-21T20:30:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2026-12-21T20:35:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2026-12-21T20:40:00+10:00', '{"app":"tiktok"}') as tt_open \gset
select is(ledger.reply(:'tt_open', '2026-12-21T20:40:10+10:00') ->> 'body', '5 of 60 minutes used today. 2nd open since 8pm.',
          'the TikTok pause screen counts the Instagram open before it (per-app counting said 1st)');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2026-12-21T20:40:10+10:00') -> 'apps' -> 'opens_since_8pm', '2'::jsonb, 'and Today says the same number');
reset role;

-- A dock that began before 6pm covers the night (A4).
select pg_temp.phone('charger.connected',    '2026-12-22T17:30:00+10:00');
select pg_temp.phone('alarm.stopped',        '2026-12-23T07:31:00+10:00') as s2_wake \gset
select pg_temp.phone('charger.disconnected', '2026-12-23T07:35:00+10:00');
-- A desk charge before bed is not the dock (B4).
select pg_temp.phone('charger.connected',    '2026-12-24T21:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2026-12-24T21:55:00+10:00');
select pg_temp.phone('charger.connected',    '2026-12-24T22:20:00+10:00');
select pg_temp.phone('alarm.stopped',        '2026-12-25T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2026-12-25T07:33:00+10:00');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2026-12-23T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated',
          'S2: a dock at 5:30pm with nothing after 6pm in its chain is estimated, not measured (night rule 5; it said measured)');
select is(pg_temp.today('2026-12-23T12:00:00+10:00') -> 'night' ->> 'label', 'plugged in since 17:30, no unplug logged', 'S2: and says why');
select is((pg_temp.today('2026-12-23T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2026-12-22T17:30:00+10:00', 'docked from 5:30pm');
select is(pg_temp.today('2026-12-23T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '841'::jsonb, 'off the phone from the dock to the alarm');
select is((select (s ->> 'end_at')::timestamptz from jsonb_array_elements(pg_temp.tl('2026-12-23', '2026-12-23T12:00:00+10:00') -> 'segments') s where s ->> 'type' = 'off_phone'),
          timestamptz '2026-12-23T07:31:00+10:00', 'and the Timeline draws that night to the alarm stop, as Today counts it (night rule 11; it drew to the 7:35 unplug)');
select is((pg_temp.today('2026-12-25T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2026-12-24T22:20:00+10:00',
          'a desk charge 9 to 9:55 is not the dock: docked 10:20pm (the merge said 9pm)');
select is(pg_temp.today('2026-12-25T12:00:00+10:00') -> 'night' -> 'pickups', '0'::jsonb, 'unplugging the desk charge is not an overnight pick-up');
select is(pg_temp.today('2026-12-25T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '551'::jsonb, 'off the phone from 10:20pm');
select is((select s ->> 'type' from jsonb_array_elements(pg_temp.tl('2026-12-24', '2026-12-24T23:00:00+10:00') -> 'segments') s
            where (s ->> 'start_at')::timestamptz = timestamptz '2026-12-24T21:00:00+10:00'), 'charger', 'the desk charge is drawn as a charge, not a night');

-- Tonight: the dock tile flips when he plugs in (B2), by the fact N1 reads.
select is(pg_temp.today('2026-12-26T22:10:00+10:00') -> 'tonight' ->> 'tier', 'unmeasured', 'no charger event in 24 hours: tonight is unmeasured');
select is(pg_temp.today('2026-12-26T22:10:00+10:00') -> 'tonight' -> 'docked', 'null'::jsonb, 'unmeasured is null, never false');
reset role;
select pg_temp.phone('charger.connected', '2026-12-26T22:20:00+10:00') as dock_tonight \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2026-12-26T22:30:00+10:00') -> 'tonight' -> 'docked', 'true'::jsonb, 'plugged in at 10:20pm: tonight is docked at 10:30pm');
select is((pg_temp.today('2026-12-26T22:30:00+10:00') -> 'tonight' ->> 'docked_at')::timestamptz, timestamptz '2026-12-26T22:20:00+10:00', 'docked at the connect');
select is(pg_temp.today('2026-12-26T22:30:00+10:00') -> 'tonight' ->> 'event_id', :'dock_tonight', 'tonight opens its ledger line');
select is(jsonb_array_length((select s -> 'event_ids' from jsonb_array_elements(pg_temp.tl('2026-12-26', '2026-12-26T22:30:00+10:00') -> 'segments') s
                               where s ->> 'type' = 'charger')), 1, 'a charge with no disconnect yet lists one id, no null (it listed [id, null])');
select is(pg_temp.today('2026-12-19T12:00:00+10:00') -> 'night' -> 'event_ids', '[]'::jsonb, 'an unmeasured night lists no ids (it listed [null, null])');
reset role;
select pg_temp.phone('charger.disconnected', '2026-12-26T23:00:00+10:00');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2026-12-26T23:05:00+10:00') -> 'tonight' -> 'docked', 'false'::jsonb, 'unplugged at 11pm: tonight is not docked');
reset role;

-- A gym session over 90 minutes is known, not an unknown gap (A1).
select pg_temp.phone('alarm.stopped', '2026-12-27T07:31:00+10:00');
select pg_temp.phone('place.left',    '2026-12-27T07:42:00+10:00', '{"place":"home"}');
select pg_temp.phone('place.arrived', '2026-12-27T08:08:00+10:00', '{"place":"home"}');
select pg_temp.phone('place.arrived', '2026-12-27T11:00:00+10:00', '{"place":"gym"}');
select pg_temp.phone('place.left',    '2026-12-27T12:45:00+10:00', '{"place":"gym"}');
select pg_temp.phone('note.captured', '2026-12-27T14:00:00+10:00', '{"text":"x","via":"lock_screen"}');
-- A day with bank-feed rows only (stamped 4am) and no phone events (A2).
select pg_temp.bank('2026-12-28', '2026-12-29T01:00:00+10:00', '{"pocketsmith_id":911,"amount":-12.3,"payee":"COLES"}');
select pg_temp.bank('2026-12-28', '2026-12-29T01:00:00+10:00', '{"pocketsmith_id":912,"amount":2500,"payee":"SALARY"}');
select pg_temp.bank('2026-12-28', '2026-12-29T01:00:00+10:00', '{"pocketsmith_id":913,"amount":-500,"payee":"Transfer to Spend","transfer":true}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(jsonb_array_length(pg_temp.tl('2026-12-27', '2026-12-27T16:00:00+10:00') -> 'unknown_gaps'), 2, 'two unknown gaps, not three: the gym is not one');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2026-12-27', '2026-12-27T16:00:00+10:00') -> 'unknown_gaps') g
            where (g ->> 'start_at')::timestamptz = timestamptz '2026-12-27T11:00:00+10:00'), 0::bigint, 'no gap from 11:00 to 12:45 while at the gym');
select is(pg_temp.tl('2026-12-28', '2026-12-30T12:00:00+10:00') -> 'unknown_gaps', '[]'::jsonb,
          'bank rows stamped 4am say nothing about waking: no 24-hour gap');
select is((select string_agg(s ->> 'type', ',' order by s ->> 'type') from jsonb_array_elements(pg_temp.tl('2026-12-28', '2026-12-30T12:00:00+10:00') -> 'segments') s),
          'credit,purchase,transfer', 'a credit and a transfer are not purchases');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.tl('2026-12-27', '2026-12-27T16:00:00+10:00') -> 'segments') s,
                                    jsonb_array_elements(s -> 'event_ids') i where i = 'null'::jsonb),
          'no segment lists a null id');
reset role;

-- Water: a held Lock Screen control fires twice inside a second; it is one bottle.
-- A wrong bottle is undone by a correction line, never an edit. Tuesday 29 December.
select pg_temp.phone('water.logged', '2026-12-29T09:27:27+10:00', '{"bottles":1}') as w3 \gset
select pg_temp.phone('water.logged', '2026-12-29T09:27:28+10:00', '{"bottles":1}');
select is((ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'water.corrected', 'occurred_at', '2026-12-29T09:30:00+10:00',
            'payload', jsonb_build_object('bottles', -1, 'supersedes', :'w3')))), '2026-12-29T09:30:00+10:00') -> 'rejected' -> 0 ->> 'reason'),
          'source_not_allowed_for_kind', 'a correction comes from the app, not the phone');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select app.record('water.logged', '{"bottles":1}', '2026-12-29T09:16:43+10:00', 'w-test') -> 'ids' ->> 0 as w1 \gset
select app.record('water.logged', '{"bottles":1}', '2026-12-29T09:17:52+10:00', 'w-misfire') -> 'ids' ->> 0 as w2 \gset
select is(pg_temp.today('2026-12-29T09:35:00+10:00') -> 'water' -> 'bottles', '3'::jsonb, 'four lines, one a second apart: three bottles (counting lines said four)');
select is(pg_temp.today('2026-12-29T09:35:00+10:00') -> 'water' -> 'duplicates', '1'::jsonb, 'the second sighting is named a duplicate');
select is(pg_temp.today('2026-12-29T09:35:00+10:00') -> 'water' ->> 'last_logged_id', :'w3', 'the bottle to undo is the latest counted one');
select is(app.record('water.corrected', jsonb_build_object('bottles', -1, 'supersedes', :'w1'), '2026-12-29T09:36:00+10:00', 'undo-1') -> 'accepted', '1'::jsonb,
          'the app can undo a bottle');
select is(pg_temp.today('2026-12-29T09:40:00+10:00') -> 'water' -> 'bottles', '2'::jsonb, 'an undone bottle no longer counts');
select is(app.record('water.corrected', jsonb_build_object('bottles', -1, 'supersedes', :'w1'), '2026-12-29T09:36:30+10:00', 'undo-1b') -> 'accepted', '1'::jsonb,
          'a second undo of the same bottle is written');
select is(pg_temp.today('2026-12-29T09:40:00+10:00') -> 'water' -> 'bottles', '2'::jsonb, 'but undoes it only once');
select is(app.record('water.corrected', jsonb_build_object('bottles', -1, 'supersedes', :'cr_calm'), '2026-12-29T09:37:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'supersedes_must_name_a_water_line', 'a correction must name a water line');
select is(app.record('water.corrected', '{"bottles":-1,"supersedes":"00000000-0000-0000-0000-00000000dead"}', '2026-12-29T09:37:00+10:00') -> 'rejected' -> 0 ->> 'reason',
          'supersedes_not_found', 'a correction of a missing line is refused by the ledger');
select app.record('water.corrected', jsonb_build_object('bottles', -5, 'supersedes', :'w2'), '2026-12-29T09:38:00+10:00', 'undo-2');
select is(pg_temp.today('2026-12-29T09:40:00+10:00') -> 'water' -> 'bottles', '0'::jsonb, 'corrections beyond the bottles logged stop at zero (the known-bad fixture)');
select is(pg_temp.today('2026-12-29T09:40:00+10:00') -> 'water' ->> 'tier', 'self_reported', 'a day with water lines is measured by them even at zero');
select is((select s ->> 'label' from jsonb_array_elements(pg_temp.tl('2026-12-29', '2026-12-29T09:40:00+10:00') -> 'segments') s
            where (s ->> 'start_at')::timestamptz = timestamptz '2026-12-29T09:36:00+10:00'), 'Water: a bottle undone', 'the Timeline shows the undo');
reset role;
select is((select supersedes::text from ledger.event where idem = 'undo-1'), :'w1', 'the correction line names the line it undoes');
select is((select count(*) from ledger.event where kind = 'water.logged' and day_key = '2026-12-29'), 4::bigint, 'every sighting stays in the ledger');

-- Survival day: the Now card follows the minimum list. Wednesday 30 December, energy 2.
select pg_temp.phone('checkin.morning', '2026-12-30T08:30:00+10:00', '{"energy":2}') as surv_checkin \gset
select is(ledger.reply(:'surv_checkin', '2026-12-30T08:30:20+10:00') ->> 'title', 'Survival day.', 'the check-in reply names Survival');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2026-12-30T09:30:00+10:00') -> 'morning' ->> 'mode', 'survival', 'energy 2 is a Survival day on Today');
select is(pg_temp.today('2026-12-30T09:30:00+10:00') -> 'morning' -> 'forced_survival', 'false'::jsonb, 'chosen by energy, not forced by the night');
select is(pg_temp.today('2026-12-30T09:30:00+10:00') -> 'now_card' ->> 'kind', 'survival', 'the Now card is the minimum list, not the work block');
select is(pg_temp.today('2026-12-30T09:30:00+10:00') -> 'now_card' -> 'left', '["water", "walk", "clean"]'::jsonb, 'water, a 20-minute walk and the clean marks are left');
select is(pg_temp.today('2026-12-30T09:30:00+10:00') -> 'now_card' ->> 'url', '/?water=1', 'the card opens the first of them');
select app.record('water.logged', '{"bottles":1}', '2026-12-30T09:40:00+10:00', 'surv-water');
select is(pg_temp.today('2026-12-30T09:45:00+10:00') -> 'now_card' ->> 'url', '/timeline', 'water done, the walk is next');
select app.record('plan.block_done', '{"block_id":"3-1600-walk"}', '2026-12-30T16:30:00+10:00');
select app.record('clean.status', '{"substance":"weed","clean":true,"date":"2026-12-30"}', '2026-12-30T17:00:00+10:00');
select app.record('clean.status', '{"substance":"vape","clean":true,"date":"2026-12-30"}', '2026-12-30T17:00:00+10:00');
select is(pg_temp.today('2026-12-30T17:05:00+10:00') -> 'now_card' ->> 'title', 'Survival day kept.', 'all of the minimum done: the day is kept');
select is(pg_temp.today('2026-12-16T09:30:00+10:00') -> 'now_card' ->> 'kind', 'block', 'a Peak day at the same hour is the current block');

-- App sessions: a reopen with no close is open now while it counts; the day's end caps it.
reset role;
select pg_temp.phone('app.opened', '2026-12-31T09:10:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed', '2026-12-31T09:18:38+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.opened', '2026-12-31T09:19:09+10:00', '{"app":"tiktok"}') as reopen \gset
select pg_temp.phone('app.opened', '2027-01-01T03:50:00+10:00', '{"app":"instagram"}');
select is((select minutes from app._app_sessions('2026-12-31', '2027-01-01T05:00:00+10:00') where app = 'instagram'), 10,
          'an open at 3:50am with no close stops at the day''s 4am end, not at 20 minutes');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2026-12-31T09:25:00+10:00') -> 'apps' -> 'open_now' -> 0 ->> 'event_id', :'reopen', 'TikTok reopened at 9:19 is open now at 9:25');
select is(pg_temp.today('2026-12-31T09:25:00+10:00') -> 'apps' -> 'tiktok_minutes', '15'::jsonb, 'nine closed minutes and six still counting');
select is(pg_temp.today('2026-12-31T09:45:00+10:00') -> 'apps' -> 'open_now', '[]'::jsonb, 'past the 20-minute cap it is no longer open now');
select is(pg_temp.today('2026-12-31T09:45:00+10:00') -> 'apps' -> 'flagged_sessions', '1'::jsonb, 'it is flagged: no close seen');
reset role;
select is((select count(*) from ledger.event_kind where kind = 'water.corrected' and sources = '{app}' and default_tier = 'self_reported'), 1::bigint,
          'water.corrected is registered, from the app, self-reported');

-- ---------------------------------------------------------------------------
-- Second fix round of 9 December.

-- 1. A missed morning disconnect. Docked 11:30pm on 10 January, never
-- unplugged in the ledger; docked again 10:20pm on 11 January, alarm 7:31,
-- unplugged 7:33. The later connect proves the earlier charge ended.
select pg_temp.phone('charger.connected',    '2027-01-10T23:30:00+10:00');
select pg_temp.phone('charger.connected',    '2027-01-11T22:20:00+10:00') as s5_dock \gset
select pg_temp.phone('alarm.stopped',        '2027-01-12T07:31:00+10:00') as s5_wake \gset
select pg_temp.phone('charger.disconnected', '2027-01-12T07:33:00+10:00');
-- Known-bad: only an unplugged-never connect at 12:30am the night before, no dock tonight.
select pg_temp.phone('charger.connected',    '2027-01-14T00:30:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-01-15T07:31:00+10:00');
select is(ledger.reply(:'s5_wake', '2027-01-12T07:31:20+10:00') ->> 'body', 'Water, then the walk. 9 h 11 min off the charger and off TikTok and Instagram.',
          'the wake reply counts from 10:20pm (it said 32 h 1 min)');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((pg_temp.today('2027-01-12T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-01-11T22:20:00+10:00',
          'a later connect ends the charge whose disconnect was missed: docked 10:20pm (it said 11:30pm the night before)');
select is(pg_temp.today('2027-01-12T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '551'::jsonb, 'off the phone 551 minutes (it said 1921)');
select is(pg_temp.today('2027-01-12T12:00:00+10:00') -> 'night' -> 'event_ids' -> 0,
          (select s -> 'event_ids' -> 0 from jsonb_array_elements(pg_temp.tl('2027-01-12', '2027-01-12T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone'),
          'Today and the Timeline name the same dock line');
select is(pg_temp.today('2027-01-12T12:00:00+10:00') -> 'night' -> 'event_ids' -> 0, to_jsonb(:'s5_dock'::text), 'and it is the 10:20pm connect');
select is(pg_temp.today('2027-01-15T12:00:00+10:00') -> 'night' ->> 'tier', 'unmeasured',
          'a charge that began before 6am the morning before is that night''s, not this one''s: unmeasured (it said 1861 minutes)');
select ok(coalesce((pg_temp.today('2027-01-15T12:00:00+10:00') -> 'night' ->> 'off_phone_minutes')::int, 0) <= 29 * 60,
          'no night is longer than the day it is judged in');
select is((select s ->> 'label' from jsonb_array_elements(pg_temp.tl('2027-01-11', '2027-01-12T12:00:00+10:00') -> 'segments') s
            where (s ->> 'start_at')::timestamptz = timestamptz '2027-01-11T04:00:00+10:00'),
          'On the charger (no unplug logged)',
          'the Timeline says a charge ended by a later connect had no unplug logged; that night has no wake end, so it is unmeasured and not drawn off the phone (it said Off the phone)');

-- 2. Open place segments hide no gap. Gym at 11:00 with no departure, a note at 2pm.
reset role;
select pg_temp.phone('alarm.stopped', '2027-01-16T07:31:00+10:00');
select pg_temp.phone('place.arrived', '2027-01-16T11:00:00+10:00', '{"place":"gym"}');
select pg_temp.phone('note.captured', '2027-01-16T14:00:00+10:00', '{"text":"x","via":"lock_screen"}');
select pg_temp.phone('alarm.stopped', '2027-01-17T07:31:00+10:00');
select pg_temp.phone('place.left',    '2027-01-17T08:00:00+10:00', '{"place":"home"}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2027-01-16', '2027-01-16T20:00:00+10:00') -> 'unknown_gaps') g
            where (g ->> 'start_at')::timestamptz = timestamptz '2027-01-16T11:00:00+10:00'
              and (g ->> 'end_at')::timestamptz = timestamptz '2027-01-16T14:00:00+10:00'), 1::bigint,
          'an arrival with no departure hides nothing: 11:00 to 2pm is unknown (it hid 11:00 to 8pm)');
select is(jsonb_array_length(pg_temp.tl('2027-01-16', '2027-01-16T20:00:00+10:00') -> 'unknown_gaps'), 3, 'three unknown gaps that day');
select is((select (s ->> 'end_at')::timestamptz from jsonb_array_elements(pg_temp.tl('2027-01-16', '2027-01-16T20:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'gym'), timestamptz '2027-01-16T14:00:00+10:00', 'the open gym visit is drawn for three hours at most');
select is((select s ->> 'label' || '|' || (s ->> 'open') from jsonb_array_elements(pg_temp.tl('2027-01-16', '2027-01-16T20:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'gym'), 'At the gym (no departure logged)|true', 'and says so');
select is((select string_agg((g ->> 'start_at')::timestamptz::text || '/' || (g ->> 'end_at')::timestamptz::text, ',')
             from jsonb_array_elements(pg_temp.tl('2027-01-17', '2027-01-17T20:00:00+10:00') -> 'unknown_gaps') g),
          timestamptz '2027-01-17T08:00:00+10:00'::text || '/' || timestamptz '2027-01-17T20:00:00+10:00'::text,
          'left home with no return logged: 8am to 8pm is unknown (the known-bad fixture: it said none)');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2026-12-27', '2026-12-27T16:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'gym' and (s ->> 'open')::boolean), 0::bigint, 'a gym visit with both ends is closed');

-- 4. The pause re-fire. Instagram opened 8pm, closed 8:00:05, re-fired 8:00:09.
reset role;
select pg_temp.phone('app.opened', '2027-01-18T20:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-18T20:00:05+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2027-01-18T20:00:09+10:00', '{"app":"instagram"}') as refire \gset
select pg_temp.phone('app.closed', '2027-01-18T20:04:00+10:00', '{"app":"instagram"}');
-- Known-bad: a real second open 25 seconds after the close.
select pg_temp.phone('app.opened', '2027-01-19T20:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-19T20:00:05+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2027-01-19T20:00:30+10:00', '{"app":"instagram"}') as second_open \gset
select is(ledger.reply(:'refire', '2027-01-18T20:00:12+10:00') ->> 'body', '0 of 60 minutes used today. 1st open since 8pm.',
          'the re-fire''s reply names the same open (it said 2nd)');
select is(ledger.reply(:'second_open', '2027-01-19T20:00:35+10:00') ->> 'body', '0 of 60 minutes used today. 2nd open since 8pm.',
          'an open 25 seconds after the close is a new open (the known-bad fixture)');
select is((select count(*) from app._app_sessions('2027-01-18', '2027-01-18T21:00:00+10:00')), 1::bigint, 'the re-fire continues the session');
select is((select minutes from app._app_sessions('2027-01-18', '2027-01-18T21:00:00+10:00')), 4, 'one session, 8pm to 8:04');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2027-01-18T20:00:20+10:00') -> 'apps' -> 'opens_since_8pm', '1'::jsonb, 'Today counts one open (it counted 2)');
select is(pg_temp.today('2027-01-18T21:00:00+10:00') -> 'apps' -> 'orphan_closes', '0'::jsonb, 'the close the re-fire bridged is not an orphan');
select is(pg_temp.today('2027-01-18T21:00:00+10:00') -> 'apps' -> 'sessions', '1'::jsonb, 'Today shows one session');
select is(pg_temp.today('2027-01-19T20:01:00+10:00') -> 'apps' -> 'opens_since_8pm', '2'::jsonb, 'two real opens count two');

-- 5. Unreadable sightings are kept, listed and never a purchase.
reset role;
select is(ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'pay.tapped', 'occurred_at', pg_temp.local(now() - interval '2 hours'), 'idem', 'blank-amount',
            'payload', '{"raw":"Woolworths","merchant":"Woolworths","amount":"","card":"","name":""}'::jsonb))), now() - interval '2 hours') -> 'accepted',
          '1'::jsonb, 'a tap with a blank amount is kept: the line is evidence the automation ran');
select is(ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'bank.notified', 'occurred_at', pg_temp.local(now() - interval '2 hours'), 'idem', 'empty-raw',
            'payload', '{"raw":"","app":"nab"}'::jsonb))), now() - interval '2 hours') -> 'accepted',
          '1'::jsonb, 'a bank alert with empty text is kept');
select (select id from ledger.event where idem = 'blank-amount')::text as blank_tap \gset
select (select id from ledger.event where idem = 'empty-raw')::text as empty_alert \gset
select is((select count(*) from money.txn(app._day_key(now()) - 1, app._day_key(now()), now()) t
            where (:'blank_tap'::uuid = any (t.sources) or :'empty_alert'::uuid = any (t.sources)) and t.amount is not null), 0::bigint,
          'neither adds a dollar to spending');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select u ->> 'reason' from jsonb_array_elements(app.feeds() -> 'unreadable') u where u ->> 'id' = :'blank_tap'), 'no_amount',
          'Feeds lists the blank-amount tap as unreadable (it counted 0: the key was present)');
select is((select u ->> 'reason' from jsonb_array_elements(app.feeds() -> 'unreadable') u where u ->> 'id' = :'empty_alert'), 'not_parsed',
          'and the empty alert');
select ok((select bool_and(u ? 'tier') from jsonb_array_elements(app.feeds() -> 'unreadable') u), 'every unreadable line carries its tier');

-- 6. Per-bank rows and refused bank rows. Two accounts: one delivered an hour
-- ago, one with no rows and a balance date five days old (one dead bank).
reset role;
insert into ops.setting (key, value) values
  ('pocketsmith_accounts', '[{"id":101,"name":"Spend account"},{"id":102,"name":"Credit Card #7693"}]'),
  ('pocketsmith_balance_dates', jsonb_build_object('101', (now() at time zone 'Australia/Brisbane')::date::text,
                                                   '102', ((now() at time zone 'Australia/Brisbane')::date - 5)::text)::text);
select pg_temp.bank((now() at time zone 'Australia/Brisbane')::date, now() - interval '1 hour',
                    '{"pocketsmith_id":951,"amount":-4.5,"payee":"CAFE","account":"Spend account","account_id":101}') as bank_row \gset
insert into ops.ingest_error (device_id, received_at, reason) values
  ('00000000-0000-0000-0000-000000000002', now() - interval '1 hour', 'payload_does_not_match_schema'),
  ('00000000-0000-0000-0000-000000000002', now() - interval '30 minutes', 'payload_does_not_match_schema'),
  ('00000000-0000-0000-0000-000000000001', now() - interval '30 minutes', 'unknown_kind');
select is((ops.verify_feeds(now()) -> 'detail' -> 'stale_banks' -> 0 ->> 'name'), 'Credit Card #7693',
          'verify:feeds names the dead bank (the known-bad fixture)');
select is(ops.verify_feeds(now()) ->> 'verdict', 'FAIL', 'and fails');
select is(ops.verify_feeds(now()) -> 'detail' -> 'rejected_bank_rows', '2'::jsonb, 'refused bank rows are counted in the check; the phone''s are not');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select string_agg(b ->> 'name' || ':' || (b ->> 'status'), ',' order by b ->> 'name') from jsonb_array_elements(app.feeds() -> 'banks') b),
          'Credit Card #7693:stale,Spend account:ok', 'Feeds shows one row per bank, the dead one red');
select is((select b ->> 'last_event_id' from jsonb_array_elements(app.feeds() -> 'banks') b where b ->> 'name' = 'Spend account'), :'bank_row',
          'a bank row opens its newest ledger line');
select is(app.feeds() -> 'rejected' -> 'count', '2'::jsonb, 'Feeds counts the refused bank rows of the last 7 days');
select is(app.feeds() -> 'rejected' -> 'reasons' -> 0 ->> 'reason', 'payload_does_not_match_schema', 'with the reason');
select ok(not (app.feeds() -> 'rejected')::text like '%CAFE%', 'and never the payee or amount');
select is(pg_temp.feed('txn.synced'), 'ok', 'the kind-level bank feed stays green while one bank is dead');
reset role;
update ops.setting set value = jsonb_build_object('101', (now() at time zone 'Australia/Brisbane')::date::text,
                                                  '102', ((now() at time zone 'Australia/Brisbane')::date - 1)::text)::text
 where key = 'pocketsmith_balance_dates';
select is(ops.verify_feeds(now()) -> 'detail' -> 'stale_banks', '[]'::jsonb, 'a quiet account whose balance date moves is not stale');
update ops.setting set value = jsonb_build_object('101', (now() at time zone 'Australia/Brisbane')::date::text,
                                                  '102', ((now() at time zone 'Australia/Brisbane')::date - 5)::text)::text
 where key = 'pocketsmith_balance_dates';
insert into ops.setting (key, value) values
  ('pocketsmith_delivery', jsonb_build_object('102', to_char((now() - interval '2 hours') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI"Z"'))::text);
select is(ops.verify_feeds(now()) -> 'detail' -> 'stale_banks', '[]'::jsonb, 'a bank the pull says delivered new rows two hours ago is not stale');
insert into ops.setting (key, value) values ('pocketsmith_skipped',
  '{"total":1,"dropped":0,"rows":[{"id":4242,"updated_at":"2026-12-09T09:58:00Z","reason":"payload_does_not_match_schema","first_seen":"2026-12-09T13:00Z"}]}');
select is(jsonb_array_length(ops.verify_feeds(now()) -> 'detail' -> 'skipped_rows'), 1, 'verify:feeds names a bank row the pull skipped (the known-bad fixture)');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.feeds() -> 'skipped' -> 'open', 'true'::jsonb, 'Feeds shows the skipped row as open');
reset role;
update ops.setting set value = '{"total":1,"dropped":0,"rows":[]}' where key = 'pocketsmith_skipped';
delete from ops.ingest_error where device_id = '00000000-0000-0000-0000-000000000002';
select is(ops.verify_feeds(now()) -> 'detail' -> 'skipped_rows', '[]'::jsonb, 'once the row is in the ledger nothing is listed');

-- 3. Setup, setup_evidence and Feeds agree. A heartbeat and steps 30 hours
-- old are behaviour (no expected gap): proven on all three. The charger was
-- red above while its feed was stale; a fresh dock turns it green everywhere.
select pg_temp.phone('heartbeat', pg_temp.local(now() - interval '30 hours'), '{"pack":"1"}');
select pg_temp.phone('health.steps', pg_temp.local(now() - interval '30 hours'),
                     jsonb_build_object('date', app._day_key(now() - interval '30 hours')::text, 'steps', 5000));
select pg_temp.phone('charger.connected', pg_temp.local(now() - interval '1 hour'));
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select app.setup_status()::text as setup_json \gset
select app.feeds()::text as feeds_json \gset
reset role;
select is((select string_agg(s ->> 'key' || ':' || (s ->> 'state'), ',' order by s ->> 'key') from jsonb_array_elements(:'setup_json'::jsonb -> 'steps') s
            where s ->> 'key' in ('heartbeat', 'steps', 'apps', 'charger')),
          'apps:proven,charger:proven,heartbeat:proven,steps:proven', 'a 30-hour-old heartbeat and steps are proven on Setup (they went red at 26 hours)');
select is((select count(*) from jsonb_array_elements(:'setup_json'::jsonb -> 'steps') s
            where s ->> 'key' not in ('app', 'action_button', 'checks')
              and (s ->> 'state' = 'proven') is distinct from (ops.setup_evidence(now()) ->> case s ->> 'key' when 'n6' then 'n6_acted' else s ->> 'key' end)::boolean),
          0::bigint, 'every Setup step agrees with ops.setup_evidence, the source of verify:setup');
select is((select count(*) from jsonb_array_elements(:'setup_json'::jsonb -> 'steps') s
            where s ->> 'state' <> 'waiting' and jsonb_array_length(s -> 'feeds') > 0
              and (s ->> 'state' = 'stale') is distinct from exists (
                    select 1 from jsonb_array_elements(:'feeds_json'::jsonb -> 'feeds') f
                     where f ->> 'status' = 'stale' and (s -> 'feeds') ? (f ->> 'kind'))),
          0::bigint, 'every proven or red Setup step agrees with its Feeds rows');
select is((select f ->> 'status' from jsonb_array_elements(:'feeds_json'::jsonb -> 'feeds') f where f ->> 'kind' = 'heartbeat'), 'ok',
          'and Feeds shows the heartbeat ok');
select is(ops.setup_evidence('2026-01-02T12:00:00+10:00') -> 'phone_key', 'false'::jsonb, 'a key is not evidence before it was made');

-- ---------------------------------------------------------------------------
-- Third fix round of 9 December.

-- 1. A missed pick-up. Docked 10:20pm on 20 January, the unplug of a 2am
-- pick-up never logged, back on at 2:10am, alarm 7:31, unplugged 7:33,
-- morning check-in energy 3. The reconnect continues the night.
reset role;
select pg_temp.phone('charger.connected',    '2027-01-20T22:20:00+10:00') as r1_dock \gset
select pg_temp.phone('charger.connected',    '2027-01-21T02:10:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-01-21T07:31:00+10:00') as r1_wake \gset
select pg_temp.phone('charger.disconnected', '2027-01-21T07:33:00+10:00');
select pg_temp.phone('checkin.morning',      '2027-01-21T07:40:00+10:00', '{"energy":3}') as r1_checkin \gset
-- The same with the reconnect at 11pm, 40 minutes after the dock.
select pg_temp.phone('charger.connected',    '2027-01-22T22:20:00+10:00') as r1b_dock \gset
select pg_temp.phone('charger.connected',    '2027-01-22T23:00:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-01-23T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-01-23T07:33:00+10:00');
-- Known-bad: a desk charge at 3pm never unplugged in the ledger, then the dock at 10:20pm.
select pg_temp.phone('charger.connected',    '2027-01-24T15:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-01-24T22:20:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-01-25T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-01-25T07:33:00+10:00');
-- Known-bad: the automation firing twice a minute apart is no pick-up.
select pg_temp.phone('charger.connected',    '2027-01-26T22:20:00+10:00');
select pg_temp.phone('charger.connected',    '2027-01-26T22:21:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-01-27T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-01-27T07:33:00+10:00');
select is(ledger.reply(:'r1_wake', '2027-01-21T07:31:20+10:00') ->> 'body',
          'Water, then the walk. Estimated 9 h 11 min off the charger and off TikTok and Instagram: reconnected at 02:10, unplug not logged.',
          'a missed pick-up does not split the night: 9 h 11 min (it said 5 h 21 min), and since its unplug was never logged the reply says estimated (night rule 14; it said measured)');
select is(ledger.reply(:'r1_checkin', '2027-01-21T07:40:20+10:00') ->> 'title', 'Normal day.',
          'energy 3 after 9 h 11 min off the phone is a Normal day (it said Survival day)');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((pg_temp.today('2027-01-21T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-01-20T22:20:00+10:00',
          'Today: docked 10:20pm (it said 2:10am)');
select is(pg_temp.today('2027-01-21T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '551'::jsonb, 'Today: 551 minutes off the phone (it said 321)');
select is(pg_temp.today('2027-01-21T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'the missed unplug is counted as the pick-up it was (it said 0)');
select is(pg_temp.today('2027-01-21T12:00:00+10:00') -> 'morning' ->> 'mode', 'normal', 'Today''s mode agrees with the check-in reply');
select is((select s -> 'event_ids' -> 0 from jsonb_array_elements(pg_temp.tl('2027-01-20', '2027-01-21T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone' order by s ->> 'start_at' limit 1),
          to_jsonb(:'r1_dock'::text), 'the Timeline starts the night at the same 10:20pm line');
select is((pg_temp.today('2027-01-23T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-01-22T22:20:00+10:00',
          'a reconnect at 11pm with no unplug logged continues the dock from 10:20pm (it said 11pm, 511 minutes)');
select is((select s ->> 'type' from jsonb_array_elements(pg_temp.tl('2027-01-22', '2027-01-23T12:00:00+10:00') -> 'segments') s
            where s -> 'event_ids' -> 0 = to_jsonb(:'r1b_dock'::text)),
          'off_phone', 'and the Timeline draws 10:20pm to 11pm off the phone, as Today counts it (it said on the charger)');
select is((pg_temp.today('2027-01-25T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-01-24T22:20:00+10:00',
          'a desk charge never unplugged before a 10:20pm dock is not the night: docked 10:20pm, not 3pm (the known-bad fixture)');
select is(pg_temp.today('2027-01-25T12:00:00+10:00') -> 'night' -> 'pickups', '0'::jsonb, 'and it is no pick-up');
select is(pg_temp.today('2027-01-27T12:00:00+10:00') -> 'night' -> 'pickups', '0'::jsonb,
          'a connect a minute after the dock is the automation firing twice, not a pick-up (the known-bad fixture)');
select is(pg_temp.today('2027-01-27T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '551'::jsonb, 'and the dock is the first of the two (it said 550)');

-- 2. A close with no app name is never bridged. Instagram 8pm, a nameless
-- close at 8:10, Instagram again at 8:10:05, closed 8:12.
reset role;
select pg_temp.phone('app.opened', '2027-01-28T20:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-28T20:10:00+10:00', '{}') as r2_close \gset
select pg_temp.phone('app.opened', '2027-01-28T20:10:05+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-28T20:12:00+10:00', '{"app":"instagram"}');
select is((select string_agg(to_char(end_at at time zone 'Australia/Brisbane', 'HH24:MI:SS') || ':' || flagged, ',' order by start_at)
             from app._app_sessions('2027-01-28', '2027-01-28T20:40:00+10:00')),
          '20:10:00:false,20:12:00:false', 'the nameless close ends the first session; nothing is flagged (it flagged the first: no close)');
select is((select close_id::text from app._app_sessions('2027-01-28', '2027-01-28T20:40:00+10:00') order by start_at limit 1), :'r2_close',
          'and the first session opens that close');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(pg_temp.today('2027-01-28T20:40:00+10:00') -> 'apps' -> 'flagged_sessions', '0'::jsonb, 'Today flags no session');
select is(pg_temp.today('2027-01-28T20:40:00+10:00') -> 'apps' -> 'orphan_closes', '0'::jsonb, 'and counts no orphan close');

-- 3. The wake step names no feed that can turn it red: a sleep-in is behaviour.
select is(pg_temp.step('wake') -> 'feeds', '[]'::jsonb, 'DOS Wake depends on no feed''s gap (it named alarm.stopped)');
reset role;

-- ---------------------------------------------------------------------------
-- Fourth pass: the night rule (one helper, app._charges, read by app._night;
-- Today, the morning mode, the Timeline and the reply channel read app._night).
reset role;
-- REG5 A: a TV charge at 9pm whose unplug was missed, TikTok 11:50pm to
-- 12:20am (in-hand evidence), bed at 12:30am. Known-bad for chaining across
-- in-hand evidence: it said docked 9pm, 10 h 31 min.
select pg_temp.phone('charger.connected',    '2027-02-02T21:00:00+10:00') as n5a_tv \gset
select pg_temp.phone('app.opened',           '2027-02-02T23:50:00+10:00', '{"app":"tiktok"}') as n5a_open \gset
select pg_temp.phone('app.closed',           '2027-02-03T00:20:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('charger.connected',    '2027-02-03T00:30:00+10:00') as n5a_dock \gset
select pg_temp.phone('alarm.stopped',        '2027-02-03T07:31:00+10:00') as n5a_wake \gset
select pg_temp.phone('charger.disconnected', '2027-02-03T07:33:00+10:00');
-- REG5 B: a desk charge at 3pm never unplugged, bed at 11:30pm. Known-bad for
-- the 8pm dock: it said docked 3pm, 16 h 31 min.
select pg_temp.phone('charger.connected',    '2027-02-05T15:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-02-05T23:30:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-02-06T07:31:00+10:00') as n5b_wake \gset
select pg_temp.phone('charger.disconnected', '2027-02-06T07:33:00+10:00');
-- REG5 C: a 6:30am charge, left home at 7:30 (in-hand), bed at 11:15pm. It said 25 h 1 min.
select pg_temp.phone('charger.connected',    '2027-02-08T06:30:00+10:00');
select pg_temp.phone('place.left',           '2027-02-08T07:30:00+10:00', '{"place":"home"}');
select pg_temp.phone('charger.connected',    '2027-02-08T23:15:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-02-09T07:31:00+10:00') as n5c_wake \gset
select pg_temp.phone('charger.disconnected', '2027-02-09T07:33:00+10:00');
-- REG5 D: night one docked 10pm, its morning unplug missed, a re-plug at
-- 10:30am, bed at 11:30pm. Known-bad for the 6am-the-morning-before limit:
-- it said 21 h 1 min.
select pg_temp.phone('charger.connected',    '2027-02-10T22:00:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-02-11T07:30:00+10:00');
select pg_temp.phone('charger.connected',    '2027-02-11T10:30:00+10:00');
select pg_temp.phone('charger.connected',    '2027-02-11T23:30:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-02-12T07:31:00+10:00') as n5d_wake \gset
select pg_temp.phone('charger.disconnected', '2027-02-12T07:33:00+10:00');
-- V3-N4: docked 9:45pm, a pick-up whose unplug was missed, reconnect 10:40pm.
-- A heartbeat and a bank alert between are not in-hand evidence (known-bad
-- for an over-wide list). It said 531 minutes, 0 pick-ups.
select pg_temp.phone('charger.connected',    '2027-02-14T21:45:00+10:00') as n4_dock \gset
select pg_temp.phone('heartbeat',            '2027-02-14T22:00:00+10:00', '{"battery":80}');
select pg_temp.phone('bank.notified',        '2027-02-14T22:10:00+10:00', '{"app":"NAB","body":"x"}');
select pg_temp.phone('charger.connected',    '2027-02-14T22:40:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-02-15T07:31:00+10:00') as n4_wake \gset
select pg_temp.phone('charger.disconnected', '2027-02-15T07:33:00+10:00');
-- Rule 6: no alarm stop; the first unplug after 5am is the wake end.
select pg_temp.phone('charger.connected',    '2027-02-17T22:30:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-02-18T06:45:00+10:00');
-- In-hand evidence inside the night with no unplug logged is a pick-up.
select pg_temp.phone('charger.connected',    '2027-02-20T22:20:00+10:00');
select pg_temp.phone('app.opened',           '2027-02-21T02:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-02-21T02:10:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-02-21T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-02-21T07:33:00+10:00');

select is(ledger.reply(:'n5a_wake', '2027-02-03T07:31:20+10:00') ->> 'body', 'Water, then the walk. 7 h 1 min off the charger and off TikTok and Instagram.',
          'REG5 A: the alarm reply counts from the 12:30am bed connect (it said 10 h 31 min)');
select is(ledger.reply(:'n5b_wake', '2027-02-06T07:31:20+10:00') ->> 'body', 'Water, then the walk. 8 h 1 min off the charger and off TikTok and Instagram.',
          'REG5 B: the alarm reply counts from 11:30pm (it said 16 h 31 min)');
select is(ledger.reply(:'n5c_wake', '2027-02-09T07:31:20+10:00') ->> 'body', 'Water, then the walk. 8 h 16 min off the charger and off TikTok and Instagram.',
          'REG5 C: the alarm reply counts from 11:15pm (it said 25 h 1 min)');
select is(ledger.reply(:'n5d_wake', '2027-02-12T07:31:20+10:00') ->> 'body', 'Water, then the walk. 8 h 1 min off the charger and off TikTok and Instagram.',
          'REG5 D: the alarm reply counts from 11:30pm (it said 21 h 1 min)');
select is(ledger.reply(:'n4_wake', '2027-02-15T07:31:20+10:00') ->> 'body',
          'Water, then the walk. Estimated 9 h 46 min off the charger and off TikTok and Instagram: reconnected at 22:40, unplug not logged.',
          'V3-N4: the alarm reply counts from 9:45pm (it said 8 h 51 min), estimated: the missed unplug has no length (night rule 14; it said measured)');
select is(ledger.reply(:'s2_wake', '2026-12-23T07:31:20+10:00') ->> 'body',
          'Water, then the walk. Estimated 14 h 1 min off the charger and off TikTok and Instagram: plugged in since 17:30, no unplug logged.',
          'S2: the alarm reply states the night as estimated, with why (it stated 14 h 1 min as measured)');
select is((select string_agg(link || ':' || end_kind, ',' order by start_at) from app._charges('2027-02-02T06:00:00+10:00', '2027-02-03T12:00:00+10:00')
            where start_at >= '2027-02-02T06:00:00+10:00'),
          'start:in_hand,start:unplug', 'REG5 A in the helper: the TV charge ends at the TikTok open, and the bed connect starts its own chain');
select is((select string_agg(link, ',' order by start_at) from app._charges('2027-02-14T06:00:00+10:00', '2027-02-15T12:00:00+10:00')
            where start_at >= '2027-02-14T06:00:00+10:00'),
          'start,missed_pickup', 'V3-N4 in the helper: the 10:40pm connect continues the chain as a missed pick-up');
select is((select string_agg(link, ',' order by start_at) from app._charges('2027-02-11T06:00:00+10:00', '2027-02-12T12:00:00+10:00')
            where start_at >= '2027-02-11T06:00:00+10:00'),
          'start,missed_pickup', 'REG5 D in the helper: the 10:30am re-plug starts a chain (the 10pm connect is before 6am the morning before)');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((pg_temp.today('2027-02-03T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-02-03T00:30:00+10:00',
          'REG5 A: docked 12:30am, not the 9pm TV charge');
select is(pg_temp.today('2027-02-03T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '421'::jsonb, 'REG5 A: about 7 h off the phone');
select is(pg_temp.today('2027-02-03T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'REG5 A: measured');
select is(pg_temp.today('2027-02-03T12:00:00+10:00') -> 'night' -> 'pickups', '0'::jsonb, 'REG5 A: TikTok before the dock is no overnight pick-up');
select is((select (s ->> 'type') || '|' || (s ->> 'end_at')::timestamptz || '|' || (s ->> 'label')
             from jsonb_array_elements(pg_temp.tl('2027-02-02', '2027-02-03T12:00:00+10:00') -> 'segments') s
            where s -> 'event_ids' -> 0 = to_jsonb(:'n5a_tv'::text)),
          'charger|' || timestamptz '2027-02-02T23:50:00+10:00' || '|On the charger (no unplug logged)',
          'REG5 A on the Timeline: the TV charge is on the charger and ends at the TikTok open, not off the phone');
select is((select s -> 'event_ids' from jsonb_array_elements(pg_temp.tl('2027-02-02', '2027-02-03T12:00:00+10:00') -> 'segments') s
            where s -> 'event_ids' -> 0 = to_jsonb(:'n5a_tv'::text)),
          jsonb_build_array(:'n5a_tv'::text, :'n5a_open'::text), 'and it opens the TikTok line that ended it');
select is((select string_agg(s ->> 'type', ',' order by s ->> 'start_at') from jsonb_array_elements(pg_temp.tl('2027-02-03', '2027-02-03T12:00:00+10:00') -> 'segments') s
            where s -> 'event_ids' -> 0 = to_jsonb(:'n5a_dock'::text)),
          'off_phone,charger', 'REG5 A on the Timeline: the 12:30am dock is off the phone to the alarm, where Today ends the night, then on the charger to the unplug');
select is((pg_temp.today('2027-02-06T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-02-05T23:30:00+10:00',
          'REG5 B: docked 11:30pm, the first connect after 8pm in the chain');
select is(pg_temp.today('2027-02-06T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '481'::jsonb, 'REG5 B: about 8 h');
select is(pg_temp.today('2027-02-06T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'REG5 B: measured');
select is(pg_temp.today('2027-02-06T12:00:00+10:00') -> 'night' -> 'pickups', '0'::jsonb, 'REG5 B: the missed desk unplug is before the dock, no pick-up');
select is((pg_temp.today('2027-02-09T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-02-08T23:15:00+10:00',
          'REG5 C: docked 11:15pm; leaving home ended the morning charge');
select is(pg_temp.today('2027-02-09T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '496'::jsonb, 'REG5 C: 8 h 16 min');
select is((pg_temp.today('2027-02-12T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-02-11T23:30:00+10:00',
          'REG5 D: docked 11:30pm, not the 10:30am re-plug');
select is(pg_temp.today('2027-02-12T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '481'::jsonb, 'REG5 D: about 8 h');
select is(pg_temp.today('2027-02-11T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '570'::jsonb,
          'REG5 D: night one still reads 10pm to the 7:30 alarm');
select is((pg_temp.today('2027-02-15T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-02-14T21:45:00+10:00',
          'V3-N4: docked 9:45pm');
select is(pg_temp.today('2027-02-15T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'V3-N4: the missed unplug is one pick-up (it said 0)');
select is(pg_temp.today('2027-02-15T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '586'::jsonb, 'V3-N4: 586 minutes (it said 531)');
select is((select string_agg(s ->> 'type', ',' order by s ->> 'start_at') from jsonb_array_elements(pg_temp.tl('2027-02-14', '2027-02-15T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' in ('charger', 'off_phone')),
          'off_phone,off_phone', 'V3-N4 on the Timeline: both charges are off the phone from 9:45pm');
select is(pg_temp.today('2026-12-23T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '841'::jsonb, 'S2: the number stays, marked estimated');
select is((select (s ->> 'tier') || '|' || (s ->> 'label') from jsonb_array_elements(pg_temp.tl('2026-12-22', '2026-12-23T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone'),
          'estimated|Off the charger and off TikTok and Instagram, estimated: plugged in since 17:30, no unplug logged', 'S2 on the Timeline: the dock is drawn estimated, with why');
select is(pg_temp.today('2027-02-18T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '495'::jsonb,
          'rule 6: with no alarm stop, the first unplug after 5am ends the night (10:30pm to 6:45am)');
select is(pg_temp.today('2027-02-18T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'and both ends are logged: measured');
select is(pg_temp.today('2027-02-18T12:00:00+10:00') -> 'night' -> 'wake_at', 'null'::jsonb, 'the wake stays the alarm stop: none logged');
select is(pg_temp.today('2027-02-21T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb,
          'TikTok at 2am on the charger is a pick-up though no unplug was logged');
select is((pg_temp.today('2027-02-21T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-02-20T22:20:00+10:00',
          'and the night is still the 10:20pm dock');
reset role;

-- ---------------------------------------------------------------------------
-- Fifth pass: the phone used in bed on the cable (night rule, points 8 to
-- 11). In-hand evidence with no reconnect that night does not end the
-- night; app sessions with both ends are taken off, merged with unplugs so
-- nothing counts twice; a pick-up of unknown length makes the night
-- estimated; Today, the replies and the Timeline read the same night.
reset role;
-- X6: docked 10pm, TikTok on the cable 12:10am to 2:40am, alarm 7:00.
-- Known-bad: it said 9 h 0 min, measured.
select pg_temp.phone('charger.connected',    '2027-03-01T22:00:00+10:00') as x6_dock \gset
select pg_temp.phone('app.opened',           '2027-03-02T00:10:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-03-02T02:40:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-03-02T07:00:00+10:00') as x6_wake \gset
select pg_temp.phone('charger.disconnected', '2027-03-02T07:05:00+10:00');
select pg_temp.phone('checkin.morning',      '2027-03-02T07:20:00+10:00', '{"energy":3}') as x6_checkin \gset
-- X1: docked 10pm, TikTok 11:30pm to 12:45am on the cable, alarm 7:00. Known-bad: it said 540.
select pg_temp.phone('charger.connected',    '2027-03-03T22:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-03-03T23:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-03-04T00:45:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-03-04T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-04T07:05:00+10:00');
-- X7: docked 11pm, Instagram 11:05pm to 12:30am on the cable, alarm 7:00. Known-bad: it said 480.
select pg_temp.phone('charger.connected',    '2027-03-05T23:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-03-05T23:05:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed',           '2027-03-06T00:30:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('alarm.stopped',        '2027-03-06T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-06T07:05:00+10:00');
-- X8: docked 10pm, a note from the Lock Screen at 2am, nothing else, alarm 7:00.
-- Known-bad: it said 540 measured.
select pg_temp.phone('charger.connected',    '2027-03-07T22:00:00+10:00');
select pg_temp.phone('note.captured',        '2027-03-08T02:00:00+10:00', '{"text":"idea","via":"lock_screen"}');
select pg_temp.phone('alarm.stopped',        '2027-03-08T07:00:00+10:00') as x8_wake \gset
select pg_temp.phone('charger.disconnected', '2027-03-08T07:05:00+10:00');
-- X9: docked 10:20pm, TikTok opened 11pm and never closed, alarm 7:00.
-- Known-bad: the open ended the charge and the night read unmeasured.
select pg_temp.phone('charger.connected',    '2027-03-09T22:20:00+10:00');
select pg_temp.phone('app.opened',           '2027-03-09T23:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-03-10T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-10T07:05:00+10:00');
-- The 3am toilet on the cable: docked 10:20pm, Instagram 3:00 to 3:10, alarm 7:31.
-- Known-bad: it said 551.
select pg_temp.phone('charger.connected',    '2027-03-11T22:20:00+10:00');
select pg_temp.phone('app.opened',           '2027-03-12T03:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed',           '2027-03-12T03:10:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('alarm.stopped',        '2027-03-12T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-12T07:33:00+10:00');
-- The 3am toilet off the cable: unplug 2:58, Instagram 3:00 to 3:10 inside it,
-- reconnect 3:12. Known-bad for taking both off: 24 minutes.
select pg_temp.phone('charger.connected',    '2027-03-13T22:20:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-14T02:58:00+10:00') as tg_unplug \gset
select pg_temp.phone('app.opened',           '2027-03-14T03:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed',           '2027-03-14T03:10:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('charger.connected',    '2027-03-14T03:12:00+10:00') as tg_back \gset
select pg_temp.phone('alarm.stopped',        '2027-03-14T07:31:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-14T07:33:00+10:00');
-- Before 11pm on the cable, the morning unplug missed, the next connect the
-- next evening: docked 10pm, TikTok 10:30 to 11:30pm, alarm 7:00, left home
-- 7:30. Known-bad: TikTok ended the charge at 10:30pm and no chain covered
-- the night (unmeasured).
select pg_temp.phone('charger.connected',    '2027-03-15T22:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-03-15T22:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-03-15T23:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-03-16T07:00:00+10:00');
select pg_temp.phone('place.left',           '2027-03-16T07:30:00+10:00', '{"place":"home"}');
select pg_temp.phone('charger.connected',    '2027-03-16T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-16T23:00:00+10:00');
-- An unplug at 3am with no reconnect: docked 10pm, alarm 7:00. Known-bad: it said 540 measured;
-- the fifth pass said 540 estimated. Seventh pass (B): measured to the unplug, 300.
select pg_temp.phone('charger.connected',    '2027-03-17T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-18T03:00:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-03-18T07:00:00+10:00');
-- Clustering: a note at 2:00 and water at 2:05 are one pick-up; a craving
-- at 3:00 is another. Known-bad for one per event: 3.
select pg_temp.phone('charger.connected',    '2027-03-19T22:00:00+10:00');
select pg_temp.phone('note.captured',        '2027-03-20T02:00:00+10:00', '{"text":"x","via":"lock_screen"}');
select pg_temp.phone('water.logged',         '2027-03-20T02:05:00+10:00', '{"bottles":1}');
select pg_temp.phone('craving.logged',       '2027-03-20T03:00:00+10:00', '{"need":"calm","intensity":2}');
select pg_temp.phone('alarm.stopped',        '2027-03-20T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-20T07:05:00+10:00');
-- A long scroll on the cable: docked 10pm, Instagram 10:30pm to 2:00am,
-- alarm 7:00, check-in at energy 4. Known-bad: it said 540 and a Peak day.
select pg_temp.phone('charger.connected',    '2027-03-21T22:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-03-21T22:30:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed',           '2027-03-22T02:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('alarm.stopped',        '2027-03-22T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-03-22T07:05:00+10:00');
select pg_temp.phone('checkin.morning',      '2027-03-22T07:20:00+10:00', '{"energy":4}') as ls_checkin \gset

-- The replies read the same night.
select is(ledger.reply(:'x6_wake', '2027-03-02T07:00:20+10:00') ->> 'body', 'Water, then the walk. 6 h 30 min off the charger and off TikTok and Instagram.',
          'X6: the alarm reply takes the 150-minute TikTok session off (it said 9 h 0 min)');
select is(ledger.reply(:'x6_checkin', '2027-03-02T07:20:20+10:00') ->> 'title', 'Normal day.', 'X6: energy 3 after 6 h 30 min is a Normal day');
select is(ledger.reply(:'x8_wake', '2027-03-08T07:00:20+10:00') ->> 'body',
          'Water, then the walk. Estimated 9 h 0 min off the charger and off TikTok and Instagram: picked up at 02:00 on the charger, length unknown.',
          'X8: the alarm reply states the night as estimated, with why (it stated 9 h 0 min as measured)');
select is(ledger.reply(:'ls_checkin', '2027-03-22T07:20:20+10:00') ->> 'title', 'Survival day.',
          'a long scroll on the cable leaves 5 h 30 min: energy 4 is forced to Survival (it said Peak day)');
-- The helper: TikTok on the cable ends no charge; with a reconnect that night it does (REG5 A, above).
select is((select string_agg(end_kind, ',' order by start_at) from app._charges('2027-03-01T06:00:00+10:00', '2027-03-02T12:00:00+10:00')
            where start_at >= '2027-03-01T06:00:00+10:00'),
          'unplug', 'X6 in the helper: TikTok on the cable does not end the charge; its unplug does (it said in_hand)');
select is((select string_agg(end_kind || '@' || to_char(end_at at time zone 'Australia/Brisbane', 'HH24:MI'), ',' order by start_at)
             from app._charges('2027-03-15T06:00:00+10:00', '2027-03-17T12:00:00+10:00')
            where start_at >= '2027-03-15T06:00:00+10:00'),
          'in_hand@07:30,unplug@23:00', 'with the morning unplug missed, leaving home at 7:30 ends the charge, not TikTok in bed at 10:30pm (it said in_hand@22:30)');
select is(array[(app._night('2027-03-16', '2027-03-16T07:10:00+10:00') ->> 'off_phone_minutes')::int,
                (app._night('2027-03-16', '2027-03-17T12:00:00+10:00') ->> 'off_phone_minutes')::int],
          array[480, 480], 'and the morning reads the same 480 as the next day, whatever is logged after (it read unmeasured both times)');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
-- X6
select is((pg_temp.today('2027-03-02T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-03-01T22:00:00+10:00', 'X6: docked 10pm');
select is(pg_temp.today('2027-03-02T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '390'::jsonb, 'X6: 540 less the 150-minute session is 390 (it said 540)');
select is(pg_temp.today('2027-03-02T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'X6: both ends of the session are logged, so the night stays measured');
select is(pg_temp.today('2027-03-02T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'X6: one pick-up');
select is(pg_temp.today('2027-03-02T12:00:00+10:00') -> 'night' -> 'pickup_minutes', '150'::jsonb, 'X6: 150 minutes taken off');
select is((select string_agg((k ->> 'kind') || ':' || (k ->> 'app') || ':' || (k ->> 'minutes'), ',')
             from jsonb_array_elements(pg_temp.today('2027-03-02T12:00:00+10:00') -> 'night' -> 'subtracted') k),
          'app:tiktok:150', 'X6: Today lists the piece taken off, the TikTok session');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-03-01', '2027-03-02T12:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-03-02', '2027-03-02T12:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          390, 'X6: the Timeline''s off-phone pieces over both days add up to Today''s 390 (it drew the night blank after 12:10am)');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2027-03-01', '2027-03-02T12:00:00+10:00') -> 'segments') o,
                                jsonb_array_elements(pg_temp.tl('2027-03-01', '2027-03-02T12:00:00+10:00') -> 'segments') a
            where o ->> 'type' = 'off_phone' and a ->> 'type' = 'app_session'
              and (o ->> 'start_at')::timestamptz < (a ->> 'end_at')::timestamptz
              and (o ->> 'end_at')::timestamptz > (a ->> 'start_at')::timestamptz),
          0::bigint, 'X6: the Timeline draws the session inside the night and no off-phone time over it');
select is((select s -> 'event_ids' -> 0 from jsonb_array_elements(pg_temp.tl('2027-03-01', '2027-03-02T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone' order by s ->> 'start_at' limit 1),
          to_jsonb(:'x6_dock'::text), 'X6: the first piece opens the dock line');
-- X1, X7
select is(pg_temp.today('2027-03-04T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '465'::jsonb, 'X1: 540 less 75 is 465 (it said 540)');
select is(pg_temp.today('2027-03-04T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'X1: measured');
select is(pg_temp.today('2027-03-04T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'X1: one pick-up');
select is(pg_temp.today('2027-03-06T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '395'::jsonb, 'X7: 480 less 85 is 395 (it said 480)');
select is(pg_temp.today('2027-03-06T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'X7: measured');
select is(pg_temp.today('2027-03-06T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'X7: one pick-up');
-- X8
select is(pg_temp.today('2027-03-08T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '540'::jsonb, 'X8: the length is unknown, so nothing is taken off: 540');
select is(pg_temp.today('2027-03-08T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated', 'X8: estimated, not measured (it said measured)');
select is(pg_temp.today('2027-03-08T12:00:00+10:00') -> 'night' ->> 'label', 'picked up at 02:00 on the charger, length unknown', 'X8: and says why');
select is(pg_temp.today('2027-03-08T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'X8: one pick-up');
select is((select (s ->> 'tier') || '|' || (s ->> 'label') from jsonb_array_elements(pg_temp.tl('2027-03-08', '2027-03-08T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone'),
          'estimated|Off the charger and off TikTok and Instagram, estimated: picked up at 02:00 on the charger, length unknown', 'X8: the Timeline draws the night estimated, with why');
-- X9
select is(pg_temp.today('2027-03-10T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated', 'X9: an open with no close on the cable makes the night estimated (it said unmeasured)');
select is(pg_temp.today('2027-03-10T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'X9: one pick-up');
select is(pg_temp.today('2027-03-10T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '520'::jsonb, 'X9: nothing of unknown length is taken off: 10:20pm to 7:00');
select is(pg_temp.today('2027-03-10T12:00:00+10:00') -> 'night' ->> 'label', 'picked up at 23:00 on the charger, length unknown', 'X9: and says why');
-- The 3am toilet, on the cable and off it
select is(pg_temp.today('2027-03-12T12:00:00+10:00') -> 'night' -> 'pickup_minutes', '10'::jsonb, 'the 3am Instagram on the cable: 10 minutes taken off');
select is(pg_temp.today('2027-03-12T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '541'::jsonb, 'and 541 off the phone (it said 551)');
select is(pg_temp.today('2027-03-12T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'and it stays measured');
select is(pg_temp.today('2027-03-14T12:00:00+10:00') -> 'night' -> 'pickup_minutes', '14'::jsonb,
          'unplug 2:58, Instagram 3:00 to 3:10, reconnect 3:12: 14 minutes taken off, not 24');
select is(pg_temp.today('2027-03-14T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '537'::jsonb, 'and 537 off the phone');
select is(pg_temp.today('2027-03-14T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'and one pick-up');
select is(pg_temp.today('2027-03-14T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'and measured');
select is((select string_agg((s ->> 'label') || '|' || (s -> 'event_ids')::text, ',')
             from jsonb_array_elements(pg_temp.tl('2027-03-13', '2027-03-14T12:00:00+10:00') -> 'segments') s where s ->> 'type' = 'pickup'),
          'Picked up, off the charger 14 min|' || jsonb_build_array(:'tg_unplug'::text, :'tg_back'::text)::text,
          'the Timeline draws the unplug it took off, opening both lines');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-03-13', '2027-03-14T12:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-03-14', '2027-03-14T12:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          537, 'and its off-phone pieces add up to Today''s 537');
-- On the cable before 11pm, morning unplug missed
select is(pg_temp.today('2027-03-16T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '480'::jsonb,
          'TikTok on the cable at 10:30pm with the morning unplug missed: 540 less 60 is 480 (it said unmeasured)');
select is(pg_temp.today('2027-03-16T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'and measured');
-- An unplug with no reconnect
select is(pg_temp.today('2027-03-18T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '300'::jsonb,
          'an unplug at 3am with no reconnect before the alarm ends the night there: 10pm to 3:00 is 300 (it said 540, measured then estimated)');
select is(pg_temp.today('2027-03-18T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'and both ends are logged: measured (seventh pass B; it said estimated)');
select is((pg_temp.today('2027-03-18T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-03-18T03:00:00+10:00',
          'and the night ends at the unplug, never stretched to the alarm');
-- Clustering
select is(pg_temp.today('2027-03-20T12:00:00+10:00') -> 'night' -> 'pickups', '2'::jsonb,
          'a note at 2:00 and water at 2:05 are one pick-up, a craving at 3:00 another: 2 (one per event would say 3)');
select is(pg_temp.today('2027-03-20T12:00:00+10:00') -> 'night' ->> 'label', 'picked up at 02:00 on the charger, length unknown', 'the label names the first');
-- The long scroll
select is(pg_temp.today('2027-03-22T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '330'::jsonb, 'a long scroll on the cable: 540 less 210 is 330 (it said 540)');
select is(pg_temp.today('2027-03-22T12:00:00+10:00') -> 'morning' ->> 'mode', 'survival', 'and Today''s mode agrees with the check-in reply');
reset role;

-- ---------------------------------------------------------------------------
-- Sixth pass: the night rule, points 12 to 17. A logged unplug and
-- reconnect inside the night is a pick-up whatever its length and never
-- moves the dock; the wake end is the alarm stop, and an unplug and
-- reconnect before it is a pick-up; a missed unplug is a pick-up of unknown
-- length (estimated); an early dock used before 11pm with no reconnect is
-- estimated; app lines count as in-hand only from the iPhone; the words
-- are "off the charger and off TikTok and Instagram".
reset role;
-- An app line as /api/record writes it, with its client key (point 16).
create function pg_temp.app_line(kind text, at text, payload jsonb) returns uuid language sql as $$
  insert into ledger.event (kind, occurred_at, received_at, tz, utc_offset, day_key, source, device_id, tier, payload, idem)
  values (kind, at::timestamptz, at::timestamptz, 'Australia/Brisbane', interval '10 hours',
          ((at::timestamptz at time zone 'Australia/Brisbane') - interval '4 hours')::date, 'app',
          (select d.id from ops.device d where d.name = 'app' and d.source = 'app' limit 1), 'self_reported', payload,
          gen_random_uuid()::text)
  returning id $$;
-- G1 (point 12): docked 10pm, unplugged 2:00am, TikTok, back on 2:31, alarm
-- 7:00, check-in energy 3. Known-bad: "docked at 02:31", 269 minutes, Survival.
select pg_temp.phone('charger.connected',    '2027-04-01T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-02T02:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-02T02:05:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-04-02T02:25:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('charger.connected',    '2027-04-02T02:31:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-04-02T07:00:00+10:00') as g1_wake \gset
select pg_temp.phone('charger.disconnected', '2027-04-02T07:05:00+10:00');
select pg_temp.phone('checkin.morning',      '2027-04-02T07:20:00+10:00', '{"energy":3}') as g1_checkin \gset
-- G2: unplugged 1:00 to 1:40, no app. Known-bad: "docked at 01:40", 320, Survival.
select pg_temp.phone('charger.connected',    '2027-04-03T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-04T01:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-04T01:40:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-04-04T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-04T07:05:00+10:00');
-- G3: unplugged 12:30 to 1:01. Known-bad: 359.
select pg_temp.phone('charger.connected',    '2027-04-05T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-06T00:30:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-06T01:01:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-04-06T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-06T07:05:00+10:00');
-- G4 (point 13): unplugged 5:10, back on 5:15, alarm 7:00. Known-bad: the
-- 5:10 unplug was the wake end, 430 (7 h 10).
select pg_temp.phone('charger.connected',    '2027-04-07T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-08T05:10:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-08T05:15:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-04-08T07:00:00+10:00') as g4_wake \gset
select pg_temp.phone('charger.disconnected', '2027-04-08T07:05:00+10:00');
-- G5: unplugged 5:40, back on 5:45, alarm 7:00. Known-bad: 460 (7 h 40).
select pg_temp.phone('charger.connected',    '2027-04-09T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-10T05:40:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-10T05:45:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-04-10T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-10T07:05:00+10:00');
-- G6: no alarm. Unplugged 5:40, back on 5:45, unplugged 8:00. Known-bad: 460.
select pg_temp.phone('charger.connected',    '2027-04-11T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-12T05:40:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-12T05:45:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-12T08:00:00+10:00');
-- G7: no alarm. Unplugged 5:40, back on 6:20 (40 minutes), unplugged 8:00:
-- 5:40 is the wake end. Known-bad for a reconnect window with no bound: 595.
select pg_temp.phone('charger.connected',    '2027-04-13T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-14T05:40:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-14T06:20:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-14T08:00:00+10:00');
-- G8 (point 15): charged at 7pm, unplug missed, TikTok 11:00 to 11:30pm,
-- alarm 7:00. Known-bad: 690 (11 h 30) measured.
select pg_temp.phone('charger.connected',    '2027-04-15T19:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-15T23:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-04-15T23:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-04-16T07:00:00+10:00') as g8_wake \gset
select pg_temp.phone('charger.disconnected', '2027-04-16T07:05:00+10:00');
-- G9: the same docked at 9pm, TikTok 10:00 to 10:30pm: a dock at or after
-- 9pm keeps the subtraction rule. Known-bad for a 9pm bound that is too wide.
select pg_temp.phone('charger.connected',    '2027-04-17T21:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-17T22:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-04-17T22:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-04-18T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-18T07:05:00+10:00');
-- G10: docked at 7pm, Instagram 10:00 to 10:10pm, unplugged 11:30pm, back
-- on 11:45pm, alarm 7:00. The logged unplug and reconnect after the use say
-- the phone was on the cable. Known-bad: the reconnect moved the dock to 11:45pm.
select pg_temp.phone('charger.connected',    '2027-04-19T19:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-19T22:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed',           '2027-04-19T22:10:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('charger.disconnected', '2027-04-19T23:30:00+10:00');
select pg_temp.phone('charger.connected',    '2027-04-19T23:45:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-04-20T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-20T07:05:00+10:00');
-- G11 (point 16): docked 10pm, a clean tap in the app on the iPhone at 11:30pm.
-- Known-bad: app lines were not in-hand, 540 measured, 0 pick-ups.
select pg_temp.phone('charger.connected',    '2027-04-21T22:00:00+10:00');
select pg_temp.app_line('clean.status',      '2027-04-21T23:30:00+10:00', '{"substance":"weed","clean":true,"date":"2027-04-21","client":"iphone"}');
select pg_temp.phone('alarm.stopped',        '2027-04-22T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-22T07:05:00+10:00');
-- G12: the same tap from the Mac, and a clean tap written before the client
-- key existed. Known-bad: source app counted from the Mac too.
select pg_temp.phone('charger.connected',    '2027-04-23T22:00:00+10:00');
select pg_temp.app_line('clean.status',      '2027-04-23T23:30:00+10:00', '{"substance":"weed","clean":true,"date":"2027-04-23","client":"mac"}');
select pg_temp.app_line('clean.status',      '2027-04-24T01:00:00+10:00', '{"substance":"vape","clean":true,"date":"2027-04-23"}');
select pg_temp.phone('alarm.stopped',        '2027-04-24T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-24T07:05:00+10:00');

-- Seventh pass (B): an unplug in the night the phone did not come back from
-- that night ends the span there. K1: docked 10pm, unplugged 1:00 (the couch),
-- TikTok 1:05 to 1:50, alarm 7:00, plugged in 7:30, unplugged 8:15. Known-bad:
-- "Estimated 8 h 15 min" (true 3 h).
select pg_temp.phone('charger.connected',    '2027-04-25T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-26T01:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-26T01:05:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-04-26T01:50:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-04-26T07:00:00+10:00') as k1_wake \gset
select pg_temp.phone('charger.connected',    '2027-04-26T07:30:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-26T08:15:00+10:00');
-- K2: the same with no alarm. Known-bad: 225 measured, "docked at 22:00" (true 180).
select pg_temp.phone('charger.connected',    '2027-04-27T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-28T01:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-28T01:05:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-04-28T01:50:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('charger.connected',    '2027-04-28T07:30:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-28T08:15:00+10:00');
-- D1: the phone at 3% dies at 4am off the charger; the plug-in at 7:30 is
-- logged on boot, unplugged 9:00. Known-bad: 270 measured (true 180).
select pg_temp.phone('charger.connected',    '2027-04-29T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-30T01:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-04-30T01:05:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('charger.connected',    '2027-04-30T07:30:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-04-30T09:00:00+10:00');
-- D2: the same, no connect logged on boot; the first line after is the 9:00
-- unplug. The second unplug with no connect between is the missed-reconnect
-- ledger of B2, so it stays estimated (eighth pass, decided 9 December).
-- Known-bad: measured 180 (the seventh pass).
select pg_temp.phone('charger.connected',    '2027-05-01T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-02T01:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-05-02T01:05:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('charger.disconnected', '2027-05-02T09:00:00+10:00');
-- D4: unplugged 1:00, the phone dies, plugged in 8:45, still charging at
-- 10:00. Known-bad: the Timeline drew 255 minutes while Today said unmeasured.
select pg_temp.phone('charger.connected',    '2027-05-03T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-04T01:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-05-04T08:45:00+10:00');
-- O1: an open night: docked 10pm, unplugged 6:10, back on 6:25 (a snooze),
-- nothing more by 9:00. Today says unmeasured until it ends; so does the
-- Timeline. Known-bad: the Timeline drew the open night off the charger.
select pg_temp.phone('charger.connected',    '2027-05-05T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-06T06:10:00+10:00');
select pg_temp.phone('charger.connected',    '2027-05-06T06:25:00+10:00');
-- P1 (control): unplugged 1:00, back on 5:50, alarm 7:00: a reconnect inside
-- the night is still a pick-up, taken off. Known-bad for ending the night at
-- every unplug: 180.
select pg_temp.phone('charger.connected',    '2027-05-07T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-08T01:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-05-08T05:50:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-05-08T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-08T07:05:00+10:00');
-- W4b: up at 5:00, back on the charger at 6:20 (a new chain), alarm 7:00:
-- measured to the 5:00 unplug, as G7 is with no alarm (it said 460).
select pg_temp.phone('charger.connected',    '2027-05-09T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-10T05:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-05-10T06:20:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-05-10T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-10T07:05:00+10:00');
-- Eighth pass (B): a second unplug with no plug-in between says a reconnect
-- was missed, so "no reconnect before the alarm" (or none at all) is not
-- proof he stayed off the charger: the night stays estimated. Known-bad for
-- each (the seventh pass): measured 180, ending at the 1:00 unplug.
-- B1: docked 10pm, unplugged 1:00, [back on, connect not logged], alarm 7:00,
-- unplugged 7:05.
select pg_temp.phone('charger.connected',    '2027-05-11T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-12T01:00:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-05-12T07:00:00+10:00') as b1_wake \gset
select pg_temp.phone('charger.disconnected', '2027-05-12T07:05:00+10:00');
-- B1b: unplugged 1:00, [reconnect missed], unplugged 3:20, alarm 7:00, plugged in 7:30.
select pg_temp.phone('charger.connected',    '2027-05-13T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-14T01:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-14T03:20:00+10:00');
select pg_temp.phone('alarm.stopped',        '2027-05-14T07:00:00+10:00');
select pg_temp.phone('charger.connected',    '2027-05-14T07:30:00+10:00');
-- B1c: B1 with TikTok 1:02 to 1:30 before the missed reconnect (truth about 512).
select pg_temp.phone('charger.connected',    '2027-05-15T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-16T01:00:00+10:00');
select pg_temp.phone('app.opened',           '2027-05-16T01:02:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed',           '2027-05-16T01:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('alarm.stopped',        '2027-05-16T07:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-16T07:05:00+10:00');
-- B2: B1 with no alarm. D2 above has the same ledger (a dead phone booted on
-- the cable with no connect logged): the ledger cannot tell them apart.
select pg_temp.phone('charger.connected',    '2027-05-17T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-18T01:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-18T07:05:00+10:00');
-- Ninth pass, N4: a couch night whose unplug fires twice, 1:00:00 and
-- 1:00:20, no plug-in between, alarm 7:00. The repeat is the automation
-- firing twice, ignored as a double connect is. Known-bad (eighth pass):
-- estimated 180, "unplugged at 01:00, no reconnect logged".
select pg_temp.phone('charger.connected',    '2027-05-19T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-05-20T01:00:00+10:00') as n4_first \gset
select pg_temp.phone('charger.disconnected', '2027-05-20T01:00:20+10:00') as n4_repeat \gset
select pg_temp.phone('alarm.stopped',        '2027-05-20T07:00:00+10:00');

-- Point 16 in the helper.
select is(app._in_hand('clean.status', 'app', '{"client":"iphone"}'), true, 'point 16: an app line from the iPhone is in-hand');
select is(array[app._in_hand('clean.status', 'app', '{"client":"mac"}'), app._in_hand('clean.status', 'app', '{}'),
                app._in_hand('note.captured', 'mac', '{}')],
          array[false, false, false], 'point 16: from the Mac, with no client key, or from the Mac CLI it is not (known-bad: source app always counted)');
-- The helper and the replies.
select is((select string_agg(link, ',' order by start_at) from app._charges('2027-04-01T06:00:00+10:00', '2027-04-02T12:00:00+10:00')
            where start_at >= '2027-04-01T06:00:00+10:00'),
          'start,pickup', 'G1 in the helper: a 31-minute unplug inside the night is a pick-up, not a new chain (it said start,start)');
select is(ledger.reply(:'g1_wake', '2027-04-02T07:00:20+10:00') ->> 'body', 'Water, then the walk. 8 h 29 min off the charger and off TikTok and Instagram.',
          'G1: the alarm reply counts from 10pm less the 31 minutes off the charger (it said 4 h 29 min from 2:31am)');
select is(ledger.reply(:'g1_checkin', '2027-04-02T07:20:20+10:00') ->> 'title', 'Normal day.', 'G1: energy 3 after 8 h 29 min is a Normal day (it said Survival day)');
select is(ledger.reply(:'g4_wake', '2027-04-08T07:00:20+10:00') ->> 'body', 'Water, then the walk. 8 h 55 min off the charger and off TikTok and Instagram.',
          'G4: the alarm reply runs to the alarm, less the 5-minute pick-up (it said 7 h 10 min)');
select is(ledger.reply(:'g8_wake', '2027-04-16T07:00:20+10:00') ->> 'body',
          'Water, then the walk. Estimated 11 h 30 min off the charger and off TikTok and Instagram: docked at 19:00, used at 23:00, no reconnect logged.',
          'G8: the alarm reply states the early dock used before 11pm as estimated, with why (it stated 11 h 30 min as measured)');
select is(ledger.reply(:'k1_wake', '2027-04-26T07:00:20+10:00') ->> 'body', 'Water, then the walk. 3 h 0 min off the charger and off TikTok and Instagram.',
          'K1: the alarm reply counts to the 1:00 unplug, measured (it said "Estimated 8 h 15 min")');
-- At the alarm stop nothing yet says a reconnect was missed: the reply reads
-- the ledger it has, the couch night K1. Today and the Timeline turn the
-- night estimated once the 7:05 unplug is in (below).
select is(ledger.reply(:'b1_wake', '2027-05-12T07:00:20+10:00') ->> 'body',
          'Water, then the walk. 3 h 0 min off the charger and off TikTok and Instagram.',
          'B1: at 7:00, before the second unplug, the reply can only read the ledger as K1');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
-- G1
select is((pg_temp.today('2027-04-02T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-04-01T22:00:00+10:00',
          'G1: the 2am gap never moves the dock: docked 10pm (it said 2:31am)');
select is(pg_temp.today('2027-04-02T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '509'::jsonb, 'G1: 540 less 31 is 509 (it said 269)');
select is(pg_temp.today('2027-04-02T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G1: both ends of the gap are logged: measured');
select is(pg_temp.today('2027-04-02T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'G1: the gap and TikTok inside it are one pick-up');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-04-01', '2027-04-02T12:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-04-02', '2027-04-02T12:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          509, 'G1: the Timeline''s pieces over both days add up to Today''s 509');
-- G2, G3
select is((pg_temp.today('2027-04-04T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-04-03T22:00:00+10:00',
          'G2: unplugged 1:00 to 1:40: docked 10pm (it said 1:40am)');
select is(pg_temp.today('2027-04-04T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '500'::jsonb, 'G2: 540 less 40 is 500 (it said 320)');
select is(pg_temp.today('2027-04-04T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G2: measured');
select is((pg_temp.today('2027-04-06T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-04-05T22:00:00+10:00',
          'G3: unplugged 12:30 to 1:01: docked 10pm');
select is(pg_temp.today('2027-04-06T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '509'::jsonb, 'G3: 540 less 31 is 509 (it said 359)');
-- G4, G5
select is(pg_temp.today('2027-04-08T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '535'::jsonb, 'G4: unplug 5:10 to 5:15 before the alarm: 540 less 5 is 535 (it said 430)');
select is(pg_temp.today('2027-04-08T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G4: measured');
select is(pg_temp.today('2027-04-08T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'G4: one pick-up');
select is((pg_temp.today('2027-04-08T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-04-08T07:00:00+10:00',
          'G4: the wake end is the alarm stop, not the 5:10 unplug');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-04-07', '2027-04-08T12:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-04-08', '2027-04-08T12:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          535, 'G4: the Timeline''s pieces add up to Today''s 535');
select is(pg_temp.today('2027-04-10T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '535'::jsonb, 'G5: unplug 5:40 to 5:45 before the alarm: 535 (it said 460)');
-- G6, G7
select is((pg_temp.today('2027-04-12T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-04-12T08:00:00+10:00',
          'G6: with no alarm, the unplug at 5:40 is followed by a reconnect inside 30 minutes, so the wake end is the 8:00 unplug (it said 5:40)');
select is(pg_temp.today('2027-04-12T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '595'::jsonb, 'G6: 600 less 5 is 595 (it said 460)');
select is(pg_temp.today('2027-04-12T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G6: measured');
select is((pg_temp.today('2027-04-14T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-04-14T05:40:00+10:00',
          'G7: with no alarm, an unplug with no reconnect inside 30 minutes is the wake end (the known-bad fixture for an unbounded window)');
select is(pg_temp.today('2027-04-14T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '460'::jsonb, 'G7: 10pm to 5:40 is 460');
-- Point 14: a missed unplug has no length
select is(pg_temp.today('2027-01-21T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated',
          'REG1: the reconnect at 2:10 with no unplug logged makes the night estimated at 551 (night rule 14; it said measured)');
select is(pg_temp.today('2027-01-21T12:00:00+10:00') -> 'night' ->> 'label', 'reconnected at 02:10, unplug not logged', 'REG1: and says why');
select is(pg_temp.today('2027-02-15T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated',
          'V3-N4: the reconnect at 10:40pm with no unplug logged is estimated too (night rule 14; it said measured)');
select is(pg_temp.today('2027-02-15T12:00:00+10:00') -> 'night' ->> 'label', 'reconnected at 22:40, unplug not logged', 'V3-N4: and says why');
-- G8, G9, G10
select is(pg_temp.today('2027-04-16T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated', 'G8: a 7pm dock used at 11pm with no reconnect is estimated (it said measured)');
select is(pg_temp.today('2027-04-16T12:00:00+10:00') -> 'night' ->> 'label', 'docked at 19:00, used at 23:00, no reconnect logged', 'G8: and says why');
select is(pg_temp.today('2027-04-16T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '690'::jsonb, 'G8: the number stays, 720 less the 30-minute session, marked estimated');
select is((select (s ->> 'tier') || '|' || (s ->> 'label') from jsonb_array_elements(pg_temp.tl('2027-04-15', '2027-04-16T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone' order by s ->> 'start_at' limit 1),
          'estimated|Off the charger and off TikTok and Instagram, estimated: docked at 19:00, used at 23:00, no reconnect logged',
          'G8: the Timeline draws the night estimated, with why');
select is(pg_temp.today('2027-04-18T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G9: a 9pm dock keeps the subtraction rule: measured');
select is(pg_temp.today('2027-04-18T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '570'::jsonb, 'G9: 600 less 30 is 570');
select is((pg_temp.today('2027-04-20T12:00:00+10:00') -> 'night' ->> 'docked_at')::timestamptz, timestamptz '2027-04-19T19:00:00+10:00',
          'G10: the reconnect after a logged unplug never becomes the dock: docked 7pm (it said 11:45pm)');
select is(pg_temp.today('2027-04-20T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G10: a reconnect after the use keeps it measured');
select is(pg_temp.today('2027-04-20T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '695'::jsonb, 'G10: 720 less 10 of Instagram and 15 off the charger is 695');
-- G11, G12
select is(pg_temp.today('2027-04-22T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'G11: a clean tap in the app on the iPhone at 11:30pm is a pick-up (it said 0)');
select is(pg_temp.today('2027-04-22T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated', 'G11: of unknown length: estimated (it said measured)');
select is(pg_temp.today('2027-04-22T12:00:00+10:00') -> 'night' ->> 'label', 'picked up at 23:30 on the charger, length unknown', 'G11: and says why');
select is(pg_temp.today('2027-04-24T12:00:00+10:00') -> 'night' -> 'pickups', '0'::jsonb, 'G12: the same tap from the Mac, and one with no client key, are no pick-up');
select is(pg_temp.today('2027-04-24T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'G12: measured');
select is(pg_temp.today('2027-04-24T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '540'::jsonb, 'G12: 540');
-- Seventh pass (B)
select is((pg_temp.today('2027-04-26T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-04-26T01:00:00+10:00',
          'K1: no reconnect before the alarm: the night ends at the 1:00 unplug (it ran to the 7:00 alarm)');
select is(pg_temp.today('2027-04-26T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '180'::jsonb, 'K1: 10pm to 1:00 is 180 (it said 495)');
select is(pg_temp.today('2027-04-26T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'K1: both ends logged: measured (it said estimated)');
select is(pg_temp.today('2027-04-28T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '180'::jsonb,
          'K2: the 7:30 plug-in starts a new chain, so the night ends at the 1:00 unplug: 180 (it said 225 measured)');
select is((pg_temp.today('2027-04-28T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-04-28T01:00:00+10:00',
          'K2: never stretched to the 8:15 unplug');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-04-27', '2027-04-28T12:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-04-28', '2027-04-28T12:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          180, 'K2: the Timeline''s pieces add up to Today''s 180');
select is(pg_temp.today('2027-04-30T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '180'::jsonb, 'D1: the dead phone plugged in at 7:30: 180 (it said 270)');
select is(pg_temp.today('2027-04-30T12:00:00+10:00') -> 'night' ->> 'tier', 'measured', 'D1: measured to the unplug');
select is(pg_temp.today('2027-05-02T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated',
          'D2: no connect logged on boot, then a second unplug: estimated, as B2 (known-bad: measured 180)');
select is(pg_temp.today('2027-05-02T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '660'::jsonb, 'D2: to the 9:00 unplug, 660, marked estimated');
select is(pg_temp.today('2027-05-02T12:00:00+10:00') -> 'night' ->> 'label', 'unplugged at 01:00, no reconnect logged', 'D2: and says why');
select is(pg_temp.today('2027-05-04T10:00:00+10:00') -> 'night' -> 'off_phone_minutes', '180'::jsonb,
          'D4: at 10:00, still charging since 8:45: the night ended at 1:00, 180 (it said unmeasured)');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-05-03', '2027-05-04T10:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-05-04', '2027-05-04T10:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          180, 'D4: the Timeline agrees with Today at 10:00 (it drew 255)');
select is(pg_temp.today('2027-05-06T09:00:00+10:00') -> 'night' ->> 'tier', 'unmeasured', 'O1: a night still open at 9:00 is unmeasured on Today');
select is((select count(*) from (select s from jsonb_array_elements(pg_temp.tl('2027-05-05', '2027-05-06T09:00:00+10:00') -> 'segments') s
                                 union all
                                 select s from jsonb_array_elements(pg_temp.tl('2027-05-06', '2027-05-06T09:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'), 0::bigint,
          'O1: and the Timeline draws no minutes off the charger for it until it ends (it drew them)');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2027-05-06', '2027-05-06T09:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'charger' and (s ->> 'start_at')::timestamptz = timestamptz '2027-05-06T06:25:00+10:00'), 1::bigint,
          'O1: the charge since 6:25 is drawn as on the charger');
select is(pg_temp.today('2027-05-08T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '250'::jsonb,
          'P1: back on at 5:50, inside the night, is a pick-up: 540 less 290 is 250 (known-bad for ending at every unplug: 180)');
select is(pg_temp.today('2027-05-08T12:00:00+10:00') -> 'night' -> 'pickups', '1'::jsonb, 'P1: one pick-up');
select is(pg_temp.today('2027-05-10T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '420'::jsonb,
          'W4b: back on at 6:20 is a new chain, so the night is measured to the 5:00 unplug: 420 (it said 460)');
-- Eighth pass (B)
select is(pg_temp.today('2027-05-12T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated',
          'B1: an unplug at 7:05 with no plug-in after the 1:00 unplug: a missed reconnect, estimated (known-bad: measured)');
select is(pg_temp.today('2027-05-12T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '540'::jsonb,
          'B1: to the alarm, 540, marked estimated (known-bad: 180, ending at 1:00)');
select is(pg_temp.today('2027-05-12T12:00:00+10:00') -> 'night' ->> 'label', 'unplugged at 01:00, no reconnect logged', 'B1: and says why');
select is((select sum(extract(epoch from (s ->> 'end_at')::timestamptz - (s ->> 'start_at')::timestamptz) / 60)::int
             from (select s from jsonb_array_elements(pg_temp.tl('2027-05-11', '2027-05-12T12:00:00+10:00') -> 'segments') s
                   union all
                   select s from jsonb_array_elements(pg_temp.tl('2027-05-12', '2027-05-12T12:00:00+10:00') -> 'segments') s) x
            where s ->> 'type' = 'off_phone'),
          540, 'B1: the Timeline agrees with Today');
select is(pg_temp.today('2027-05-14T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated',
          'B1b: a second unplug at 3:20 with no plug-in between: estimated (known-bad: measured)');
select isnt((pg_temp.today('2027-05-14T12:00:00+10:00') -> 'night' ->> 'off_end_at')::timestamptz, timestamptz '2027-05-14T01:00:00+10:00',
            'B1b: the night does not end at the 1:00 unplug (known-bad: it did)');
select is(pg_temp.today('2027-05-16T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated', 'B1c: TikTok, then a missed reconnect: estimated (known-bad: measured)');
select is(pg_temp.today('2027-05-16T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '512'::jsonb,
          'B1c: 540 less the 28 minutes of TikTok, 512, near the truth (known-bad: 180)');
select is(pg_temp.today('2027-05-18T12:00:00+10:00') -> 'night' ->> 'tier', 'estimated', 'B2: no alarm, a second unplug at 7:05: estimated (known-bad: measured)');
select is(pg_temp.today('2027-05-18T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '545'::jsonb, 'B2: to the 7:05 unplug, 545, marked estimated (known-bad: 180)');
select is(pg_temp.today('2027-05-20T12:00:00+10:00') -> 'night' ->> 'tier', 'measured',
          'N4: a double-fired unplug is not a missed reconnect: measured (known-bad: estimated)');
select is(pg_temp.today('2027-05-20T12:00:00+10:00') -> 'night' -> 'off_phone_minutes', '180'::jsonb, 'N4: 10pm to the 1:00 unplug, 180');
-- Point 17: the words
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2027-03-01', '2027-03-02T12:00:00+10:00') -> 'segments') s
            where s ->> 'label' ilike '%off the phone%'), 0::bigint,
          'point 17: no Timeline label says "off the phone" (it said Off the phone)');
select is((select count(*) from jsonb_array_elements(pg_temp.tl('2027-03-01', '2027-03-02T12:00:00+10:00') -> 'segments') s
            where s ->> 'type' = 'off_phone' and s ->> 'label' like 'Off the charger and off TikTok and Instagram%'), 2::bigint,
          'point 17: the night''s pieces say "Off the charger and off TikTok and Instagram"');
reset role;
-- N4 in the helper (it reads the ledger, so as the owner of the schema).
select is((select array[app._repeat_unplug(e.occurred_at, e.received_at, e.id)] from ledger.event e where e.id = :'n4_first')
          || (select array[app._repeat_unplug(e.occurred_at, e.received_at, e.id)] from ledger.event e where e.id = :'n4_repeat'),
          array[false, true], 'N4: the unplug 20 seconds after an unplug, no plug-in between, is a repeat; the first is not');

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
select throws_ok($$select * from app._charges(now(), now())$$, '42501', null, 'the public key cannot call the charge helper');
reset role;

select * from finish();
rollback;
