-- The day layer (20261209230000_day_layer.sql): the day's plan, the 9:00
-- card, the 9pm line, the window warnings, the night out, the push cap, the
-- craving card's lines and sleep out of the score. Case B: the last use is
-- Thursday 10 December at 9:30pm, so Day 1 is Friday 11.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(122);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-00000000d0d0', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'test@example.com', '', now(), now(), now());
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'test-iphone', 'iphone', repeat('a', 64));
insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a1', repeat('k', 40), repeat('a', 16));
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';

create function pg_temp.phone(kind text, at text, payload jsonb default '{}') returns uuid language sql as $$
  select (ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.tick(at text) returns jsonb language sql as $$ select nudge.tick(at::timestamptz) $$;
create function pg_temp.sent(rule text, slot_like text default '%') returns bigint language sql as $$
  select count(*) from nudge.sent where rule_key = rule and coalesce(slot, '') like slot_like $$;
create function pg_temp.body(rule text, slot_like text) returns text language sql as $$
  select body from nudge.sent where rule_key = rule and slot like slot_like order by sent_at limit 1 $$;
create function pg_temp.td(at text) returns jsonb language sql as $$ select app.today_summary(at::timestamptz) $$;
-- Planned alerts on a day: everything but the exempt keys, one per cause.
create function pg_temp.planned(d date) returns bigint language sql as $$
  select count(distinct (n.rule_key, coalesce(n.slot, n.about_event_id::text))) from nudge.sent n
   where not (n.rule_key = any (array['canary','N1','N2','N6','N9','going_out','out_tonight','taringa_dwell','chain','slip_evening']))
     and ((n.sent_at at time zone 'Australia/Brisbane') - interval '4 hours')::date = d $$;
create function pg_temp.reply_at(need text, at text) returns text language plpgsql as $$
declare v uuid;
begin
  v := pg_temp.phone('craving.logged', at, jsonb_build_object('need', need, 'intensity', 3));
  return ledger.reply(v, at::timestamptz + interval '20 seconds') ->> 'body';
end $$;

-- ---------------------------------------------------------------------------
-- The rows and settings.
select is((select value from ops.setting where key = 'push_cap'), '4', 'the push cap is 4 planned alerts a day');
select ok((select value::jsonb ?& array['N1', 'N2', 'N6', 'going_out'] from ops.setting where key = 'push_exempt'),
          'the dock alerts, the craving follow-up and the night-out alert are outside the cap');
select is((select count(*) from nudge.rule where key in ('morning_card', 'night_plan', 'going_out', 'window_lunch',
                                                          'window_afternoon', 'window_after_work', 'window_evening') and enabled),
          7::bigint, 'the seven new rules are rows, switched on');
select is((select enabled from nudge.rule where key = 'N13'), false, 'N13, the old 9pm clean-so-far alert, is off');
select throws_ok($$update nudge.window set warn_at = time '22:30' where rule_key = 'window_evening'$$, '23514', null,
                 'a window warning can never be set inside quiet hours');

-- ---------------------------------------------------------------------------
-- The quit line, stated at 9:40pm on Thursday 10.
select ops.record_quit_start('2026-12-10T21:30:00+10:00', '2026-12-10T21:40:00+10:00');
select is(app._quit_day('2026-12-10', '2026-12-10T22:00:00+10:00'), null, 'the last-use day is no quit day');
select is(app._quit_day('2026-12-11', '2026-12-11T09:00:00+10:00'), 1, 'Friday 11 is Day 1, timed from the quit.started line');

-- The plans for Saturday 12 and Sunday 13: default rows.
select is(app._day_plan('2026-12-12', '2026-12-11T12:00:00+10:00') ->> 'source', 'default', 'Saturday 12 has its default plan');
select is(app._day_plan('2026-12-12', '2026-12-11T12:00:00+10:00') ->> 'tier', 'derived', 'a default plan is derived, not his word');
select ok(exists (select 1 from jsonb_array_elements(app._day_plan('2026-12-12') -> 'blocks') b
                   where b ->> 'short' = 'sauna' and b ->> 'start_local' = '08:30'), 'the sauna is at 8:30');
select ok(exists (select 1 from jsonb_array_elements(app._day_plan('2026-12-13') -> 'blocks') b
                   where b ->> 'kind' = 'winddown' and b ->> 'start_local' = '22:15'), 'dock at 10:15 on Sunday too');
select is((select count(*) from jsonb_array_elements(app._day_plan('2026-12-12') -> 'blocks') b where b ->> 'kind' = 'learning'),
          3::bigint, 'three learning blocks on Saturday');
select ok(exists (select 1 from jsonb_array_elements(app._day_plan('2026-12-12') -> 'blocks') b
                   where b ->> 'kind' = 'gym' and b ->> 'title' like '%walk%'), 'the gym or a long walk');
select is((select b ->> 'title' from jsonb_array_elements(app._day_plan('2026-12-13') -> 'blocks') b where b ->> 'start_local' = '19:30'),
          'Ellie call, then the book', 'the Ellie call on Sunday, and no show (a show is Friday and Saturday only)');
select is((select b ->> 'start_local' from jsonb_array_elements(app._day_plan('2026-12-12') -> 'blocks') b order by b ->> 'start_local' limit 1),
          '07:30', 'up at 7:30 on the weekend in the first two weeks');
select is(app._day_plan('2026-12-19') ->> 'source', 'timetable', 'known-bad: a date with no default rows reads the weekly timetable');
select is(app._short('Ellie (two or three evenings a week), family, sport or free time', 'other'), 'Ellie', 'a timetable block''s short name keeps a name capitalised');
select is(app._short('Dinner with family', 'other'), 'dinner with family', 'and reads as part of a sentence otherwise');

-- A plan changed in chat: a plan.day line from Claude for Sunday 20.
select ops.record_plan_day('2026-12-20', '[{"start":"09:00","end":"10:00","what":"Tax module","kind":"learning","short":"tax"}]',
                           'changed', '2026-12-12T10:00:00+10:00');
select is(app._day_plan('2026-12-20', '2026-12-12T11:00:00+10:00') ->> 'source', 'ledger', 'a plan.day line decides its date');
select is(app._day_plan('2026-12-20', '2026-12-12T11:00:00+10:00') ->> 'tier', 'self_reported', 'and it is his word');
select is(app._day_plan('2026-12-20', '2026-12-12T09:00:00+10:00') ->> 'source', 'timetable', 'a line stated later does not count earlier');
select ops.record_plan_day('2026-12-20', '[{"start":"10:00","end":"11:00","what":"Pickleball","kind":"walk"}]',
                           'changed', '2026-12-12T12:00:00+10:00');
select is(app._day_plan('2026-12-20', '2026-12-12T13:00:00+10:00') -> 'blocks' -> 0 ->> 'title', 'Pickleball', 'the latest line for a date wins');
select is(app._day_plan('2026-12-20', '2026-12-12T13:00:00+10:00') -> 'blocks' -> 0 ->> 'id', '0-1000-walk', 'its blocks keep the weekday-HHMM-kind id');
select is(ledger.ingest(repeat('a', 64), '{"events":[{"kind":"plan.day","occurred_at":"2026-12-12T12:00:00+10:00","payload":{"date":"2026-12-21","blocks":[{"start":"25:00","end":"26:00","what":"x","kind":"other"}]}}]}'::jsonb,
                        '2026-12-12T12:00:00+10:00') -> 'rejected' -> 0 ->> 'reason', 'source_not_allowed_for_kind',
          'the phone cannot write a plan (the app and Claude can)');
select is((select ops.record_plan_day('2026-12-21', '[{"start":"25:00","end":"26:00","what":"x","kind":"other"}]', 'changed', '2026-12-12T12:00:00+10:00'))
            -> 'rejected' -> 0 ->> 'reason', 'payload_does_not_match_schema', 'a plan with a time that is not a time is rejected');

-- ---------------------------------------------------------------------------
-- Thursday 10, the last-use night: no outing, so N1 fires as built.
select pg_temp.tick('2026-12-10T22:16:00+10:00');
select is(pg_temp.sent('N1', '2026-12-10 22:15'), 1::bigint, 'known-bad for the hold: with no outing N1 fires at 10:15');

-- ---------------------------------------------------------------------------
-- Friday 11, Day 1: the dinner (outing_once: it starts at 7:45pm, DECISIONS 9 Dec).
select pg_temp.tick('2026-12-11T09:00:30+10:00');
select is(pg_temp.sent('morning_card'), 0::bigint, 'the 9:00 card is not live before Saturday 12');
select pg_temp.tick('2026-12-11T18:00:30+10:00');
select is(pg_temp.sent('going_out'), 0::bigint, 'known-bad for the start time: nothing at 6pm (the seed said 7pm, so it fired at 6pm)');
select pg_temp.tick('2026-12-11T18:44:00+10:00');
select is(pg_temp.sent('going_out'), 0::bigint, 'no night-out alert before its time');
select is(pg_temp.tick('2026-12-11T18:45:30+10:00') -> 'budget_left', '4'::jsonb, 'the night-out alert is outside the cap');
select is(pg_temp.sent('going_out', '2026-12-11 going_out'), 1::bigint, 'one alert at 6:45pm, 60 minutes before the 7:45pm dinner');
select is(pg_temp.body('going_out', '2026-12-11 %'), 'Day 1 (D). After dinner, home. "Nah, I''m good."',
          'his line and the plan after it; no leave time on a dinner (blueprint B04; known-bad: it said "Leave by 10:30pm")');
select is((select title from nudge.sent where rule_key = 'going_out'), 'Dinner tonight', 'titled plainly');
select pg_temp.tick('2026-12-11T18:47:00+10:00');
select is(pg_temp.sent('going_out'), 1::bigint, 'once');
select is(pg_temp.td('2026-12-11T18:30:00+10:00') -> 'outing' ->> 'starts_at', '19:45', 'Today knows the night out');
select is(pg_temp.td('2026-12-11T21:30:00+10:00') -> 'night_plan' ->> 'note', 'Night 1. Sleep comes slower this week (research).',
          'night 1''s fact shows on Today on the night out, before the 9pm line is live (known-bad: it could never show)');
select pg_temp.tick('2026-12-11T22:16:00+10:00');
select pg_temp.tick('2026-12-11T22:46:00+10:00');
select is(pg_temp.sent('N1', '2026-12-11 22:%'), 0::bigint, 'that night the 10:15 and 10:45 dock alerts are held');
select pg_temp.tick('2026-12-11T23:31:00+10:00');
select is(pg_temp.sent('N1', '2026-12-11 23:30'), 1::bigint, 'and the dock alert comes at 11:30pm instead');
select is(pg_temp.body('N1', '2026-12-11 23:30'), '11:30pm. When you''re home, dock the phone.', 'in plain words');
select pg_temp.phone('charger.connected', '2026-12-11T23:45:00+10:00');
select pg_temp.tick('2026-12-11T23:46:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'N1' and slot = '2026-12-11 23:30'), timestamptz '2026-12-11T23:45:00+10:00',
          'the held dock alert is acted on when he docks');
select is((select acted_at from nudge.sent where rule_key = 'going_out'), null, 'docked after 11:30pm: the night out is not acted on');

-- ---------------------------------------------------------------------------
-- Saturday 12, Day 2. Friday is unanswered.
select pg_temp.phone('alarm.stopped', '2026-12-12T07:30:00+10:00', '{"label":"Wake"}') as wake12 \gset
select is(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'first_line' ->> 'kind', 'morning', 'after the wake Today has a first line');
select is(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'first_line' -> 'ask' ->> 'day', '2026-12-11', 'it asks last night first, while it is unanswered');
select alike(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'first_line' ->> 'body', 'Day 2 (D). Now: walk, until 8:30am. Docked 11:45pm%',
             'then the block on now and the night: the walk at 7:45 (known-bad: before 9:00 it skipped to "First: learning at 9am")');
select is(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'first_line' ->> 'tier', 'derived', 'the first line carries the plan''s tier');
select is(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'plan' ->> 'source', 'default', 'Today says where the plan came from');
select is(jsonb_array_length(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'blocks'), 14, 'Today''s blocks are Saturday''s plan');
select is(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'night' ->> 'not_sleep', 'true', 'the docked night is labelled not sleep');
select is(pg_temp.td('2026-12-12T07:45:00+10:00') -> 'night' -> 'sleep_score' ->> 'in_score', 'false', 'sleep is out of the score on Day 2');
select alike(ledger.reply(:'wake12', '2026-12-12T07:30:20+10:00') ->> 'not_sleep', '%not sleep%', 'the alarm reply says the night is not sleep');

select pg_temp.tick('2026-12-12T09:00:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-12 09:00'), 1::bigint, 'the 9:00 card from Saturday 12');
select is(pg_temp.body('morning_card', '2026-12-12 %'), pg_temp.td('2026-12-12T09:00:30+10:00') -> 'first_line' ->> 'body',
          'the card and Today''s first line say the same thing');
select ok(pg_temp.body('morning_card', '2026-12-12 %') not like '%Last night%' and pg_temp.body('morning_card', '2026-12-12 %') not like '%?%',
          'the 9:00 card never asks: the alarm asked and 11:00 reminds once');
select app.record('plan.block_done', '{"block_id":"6-0900-learning"}', '2026-12-12T10:00:00+10:00');
select pg_temp.tick('2026-12-12T10:01:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'morning_card' and slot = '2026-12-12 09:00'), timestamptz '2026-12-12T10:00:00+10:00',
          'the 9:00 card is acted on when a block is done');
select pg_temp.tick('2026-12-12T11:00:30+10:00');
select is(pg_temp.sent('clean_ask', '2026-12-12 11:00'), 1::bigint, 'clean_ask at 11:00: Friday is still unanswered');
select pg_temp.tick('2026-12-12T12:40:30+10:00');
select is(pg_temp.sent('window_lunch', '2026-12-12 %'), 0::bigint, 'two sends left: lunch leaves them for the afternoon and the 9pm line');
select pg_temp.tick('2026-12-12T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-12 %'), 1::bigint,
          'the afternoon window keeps its send on a day with the 11:00 reminder (blueprint B20; known-bad: it was always skipped)');
select pg_temp.phone('craving.logged', '2026-12-12T14:40:00+10:00', '{"need":"bored","intensity":3}') as sat_craving \gset
select pg_temp.phone('craving.resolved', '2026-12-12T14:49:00+10:00', jsonb_build_object('craving_id', :'sat_craving', 'passed', true));
select pg_temp.tick('2026-12-12T16:00:30+10:00');
select is(pg_temp.sent('window_after_work', '2026-12-12 %'), 0::bigint, 'after work waits');
select pg_temp.tick('2026-12-12T19:30:30+10:00');
select is(pg_temp.sent('window_evening', '2026-12-12 %'), 0::bigint, 'the evening waits too: the last send is the 9pm line''s');
select is(pg_temp.td('2026-12-12T20:00:00+10:00') -> 'night_plan', 'null'::jsonb, 'no 9pm line on Today before 9pm');
select pg_temp.tick('2026-12-12T21:00:30+10:00');
select is(pg_temp.sent('night_plan', '2026-12-12 21:00'), 1::bigint, 'the 9pm line');
select is(pg_temp.body('night_plan', '2026-12-12 %'), 'Dock 10:15pm, then the book. Tomorrow: sauna 8:30am, learning 9am.',
          'tonight and tomorrow''s plan in one line');
select ok(pg_temp.body('night_plan', '2026-12-12 %') not like '%?%', 'nothing to tap, nothing asked');
select is(pg_temp.sent('N13', '2026-12-12 %'), 0::bigint, 'and no "clean so far?" at 9pm');
select is(pg_temp.td('2026-12-12T21:30:00+10:00') -> 'night_plan' ->> 'body', pg_temp.body('night_plan', '2026-12-12 %'), 'Today carries the 9pm line');
select is(pg_temp.planned('2026-12-12'), 4::bigint, 'four planned alerts on Saturday: 9:00, 11:00, 2:30, 9pm');
select pg_temp.phone('charger.connected', '2026-12-12T22:10:00+10:00');
select pg_temp.tick('2026-12-12T22:31:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'night_plan' and slot = '2026-12-12 21:00'), timestamptz '2026-12-12T22:10:00+10:00',
          'the 9pm line is acted on: docked by 10:30 and still docked');

-- ---------------------------------------------------------------------------
-- Sunday 13, Day 3. Saturday answered at the wake; a craving at 8:45.
select pg_temp.phone('clean.status', '2026-12-13T07:40:00+10:00', '{"substance":"both","clean":true,"date":"2026-12-12"}');
select pg_temp.phone('craving.logged', '2026-12-13T08:45:00+10:00', '{"need":"escape","intensity":2}') as sun_craving \gset
select pg_temp.phone('craving.resolved', '2026-12-13T08:50:00+10:00', jsonb_build_object('craving_id', :'sun_craving', 'passed', true));
select pg_temp.tick('2026-12-13T09:00:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-13 %'), 0::bigint, 'nothing planned 30 minutes after a craving: the 9:00 card is held');
select pg_temp.tick('2026-12-13T09:14:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-13 %'), 0::bigint, 'still held at 9:14');
select pg_temp.tick('2026-12-13T09:15:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-13 09:00'), 1::bigint,
          'and sent at 9:15, the minute the 30 minutes end (known-bad: the slot closed at 9:05 and the card was lost)');
select pg_temp.tick('2026-12-13T09:16:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-13 %'), 1::bigint, 'once');
select pg_temp.tick('2026-12-13T11:00:30+10:00');
select is(pg_temp.sent('clean_ask', '2026-12-13 %'), 0::bigint, 'Saturday answered: no 11:00 reminder');
select pg_temp.tick('2026-12-13T12:40:30+10:00');
select is(pg_temp.sent('window_lunch', '2026-12-13 %'), 0::bigint, 'lunch leaves its send for the afternoon, the evening and 9pm');
select is(app._window_line('window_lunch', '2026-12-13', '2026-12-13T12:40:30+10:00') ->> 'body',
          'No craving logged yesterday at lunchtime (S). Now: lunch, until 1pm.', 'the lunch line in his plan''s words');
select pg_temp.tick('2026-12-13T14:30:30+10:00');
select is(pg_temp.body('window_afternoon', '2026-12-13 %'), 'Yesterday 2:40pm: craving, passed in 9 min (S). Now: walk, until 3:15pm.',
          'the afternoon line names yesterday''s craving that passed');
select pg_temp.tick('2026-12-13T16:00:30+10:00');
select is(pg_temp.sent('window_after_work', '2026-12-13 %'), 0::bigint, 'after work leaves its send for the evening and 9pm');
select pg_temp.tick('2026-12-13T19:30:30+10:00');
select is(pg_temp.body('window_evening', '2026-12-13 %'), 'No craving logged yesterday evening (S). Now: Ellie call, until 9pm.',
          'the evening window, built from yesterday, with the plan line');
select pg_temp.tick('2026-12-13T21:00:30+10:00');
select is(pg_temp.planned('2026-12-13'), 4::bigint, 'four planned on Sunday: 9:15, afternoon, evening, 9pm');
select is(pg_temp.sent('night_plan', '2026-12-13 %'), 1::bigint, 'the 9pm line always keeps its send');
select app.record('plan.block_done', '{"block_id":"0-1430-walk"}', '2026-12-13T14:50:00+10:00');
select pg_temp.tick('2026-12-13T21:01:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'window_afternoon' and slot like '2026-12-13 %'), timestamptz '2026-12-13T14:50:00+10:00',
          'a window is acted on when the block it named is done');
select is((select acted_at from nudge.sent where rule_key = 'window_evening' and slot like '2026-12-13 %'), null,
          'a window with nothing done after it is not acted on');

-- ---------------------------------------------------------------------------
-- Monday 14 to Friday 25: the windows' limits, each with its known-bad.
select pg_temp.phone('craving.logged', '2026-12-14T14:10:00+10:00', '{"need":"bored","intensity":2}');
select pg_temp.tick('2026-12-14T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-14 %'), 0::bigint, 'no window 30 minutes after a craving');
select pg_temp.tick('2026-12-14T14:40:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-14 %'), 1::bigint, 'the held window goes at 2:40, when the 30 minutes end');
-- Monday night: a craving at 8:50pm holds the 9pm line to 9:20 (the walk's Saturday, review finding 3).
select pg_temp.phone('craving.logged', '2026-12-14T20:50:00+10:00', '{"need":"escape","intensity":3}');
select pg_temp.tick('2026-12-14T21:00:30+10:00');
select is(pg_temp.sent('night_plan', '2026-12-14 %'), 0::bigint, 'a craving at 8:50pm holds the 9pm line');
select pg_temp.tick('2026-12-14T21:20:30+10:00');
select is(pg_temp.sent('night_plan', '2026-12-14 %'), 1::bigint,
          'and it goes at 9:20pm when the 30 minutes end (known-bad: it was dropped for the night)');
-- Thursday 17: cravings at 8:59am and 9:20am hold the 9:00 card past its 45 minutes: retired, never sent late.
select pg_temp.phone('craving.logged', '2026-12-17T08:59:00+10:00', '{"need":"bored","intensity":2}');
select pg_temp.phone('craving.logged', '2026-12-17T09:20:00+10:00', '{"need":"bored","intensity":2}');
select pg_temp.tick('2026-12-17T09:00:30+10:00');
select pg_temp.tick('2026-12-17T09:29:30+10:00');
select pg_temp.tick('2026-12-17T09:44:30+10:00');
select pg_temp.tick('2026-12-17T09:50:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-17 %'), 0::bigint, 'known-bad for the hold: past 45 minutes the 9:00 card is not sent');
select pg_temp.tick('2026-12-15T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-15 %'), 1::bigint, 'known-bad for the hold: with no craving it fires');
select alike(pg_temp.body('window_afternoon', '2026-12-15 %'), 'Yesterday 2:10pm: a craving, bored (S). %',
             'yesterday''s craving with no verdict is its time and its need');
select ok(pg_temp.body('window_afternoon', '2026-12-15 %') !~ 'did not pass|no verdict',
          'never a verdict (known-bad: it said "did not pass")');
update ops.setting set value = '1' where key = 'window_max_per_day';
select pg_temp.tick('2026-12-15T19:30:30+10:00');
select is(pg_temp.sent('window_evening', '2026-12-15 %'), 0::bigint, 'window_max_per_day caps the windows (set to 1 here)');
update ops.setting set value = '4' where key = 'window_max_per_day';
update nudge.rule set enabled = false where key = 'window_afternoon';
select pg_temp.tick('2026-12-16T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-16 %'), 0::bigint, 'known-bad: a disabled window rule does not fire');
update nudge.rule set enabled = true where key = 'window_afternoon';
update nudge.rule set enabled = false where key in ('morning_card', 'night_plan');
select pg_temp.tick('2026-12-16T09:00:30+10:00');
select pg_temp.tick('2026-12-16T21:00:30+10:00');
select is(pg_temp.sent('morning_card', '2026-12-16 %') + pg_temp.sent('night_plan', '2026-12-16 %'), 0::bigint,
          'known-bad: a disabled 9:00 card or 9pm line does not fire');
update nudge.rule set enabled = true where key in ('morning_card', 'night_plan');
select pg_temp.tick('2026-12-24T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-24 %'), 1::bigint, 'day 14 still has its windows');
select pg_temp.tick('2026-12-25T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-25 %'), 0::bigint, 'day 15 has none: weeks 1 and 2 only');

-- A night out moved in chat: Saturday 19, 6:30pm.
update ops.setting set value = '{"date":"2026-12-19","type":"dinner","starts_at":"18:30","alert_before_min":60,"leave_at":"22:00","dock_by":"23:00","line":"Nah, I''m good."}'
 where key = 'outing_once';
select is((app._outing('2026-12-19') ->> 'alert_at')::timestamptz, timestamptz '2026-12-19T17:30:00+10:00', 'a new start time moves the alert');
select is(app._outing('2026-12-11'), null, 'and Friday is no longer a night out');
select pg_temp.tick('2026-12-19T14:30:30+10:00');
select is(pg_temp.sent('window_afternoon', '2026-12-19 %'), 1::bigint, 'windows before the night out still come');
select pg_temp.tick('2026-12-19T17:30:30+10:00');
select is(pg_temp.body('going_out', '2026-12-19 %'), 'Day 9 (D). After dinner, home. "Nah, I''m good."', 'the alert before it');
select pg_temp.tick('2026-12-19T19:30:30+10:00');
select is(pg_temp.sent('window_evening', '2026-12-19 %'), 0::bigint, 'no window after the night-out alert');
select pg_temp.tick('2026-12-19T21:00:30+10:00');
select is(pg_temp.sent('night_plan', '2026-12-19 %'), 0::bigint, 'no 9pm line on a night out');
select is(pg_temp.td('2026-12-19T21:30:00+10:00') -> 'night_plan', 'null'::jsonb, 'nor on Today');
select pg_temp.tick('2026-12-19T22:16:00+10:00');
select is(pg_temp.sent('N1', '2026-12-19 %'), 0::bigint, 'the dock alert is held to 11pm');
select pg_temp.phone('charger.connected', '2026-12-19T22:50:00+10:00');
select pg_temp.tick('2026-12-19T23:01:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'going_out' and slot = '2026-12-19 going_out'), timestamptz '2026-12-19T22:50:00+10:00',
          'docked by 11pm: the night out is acted on');
select is(pg_temp.sent('N1', '2026-12-19 %'), 0::bigint, 'docked before 11pm: no dock alert at all');
update ops.setting set value = '{"date":"2026-12-21","type":"someones_place","starts_at":"18:00","leave_at":"21:45","dock_by":"22:30"}' where key = 'outing_once';
select is(app._going_out_line('2026-12-21', '2026-12-21T17:00:00+10:00') ->> 'body', 'Day 11 (D). After, home. Leave by 9:45pm (E). "Nah, I''m good."',
          'a night at someone''s place carries its leave time (E): staying is the risk there');
update ops.setting set value = '{"date":"2026-12-20","type":"dinner","starts_at":"19:00"}' where key = 'outing_once';
update nudge.rule set enabled = false where key = 'going_out';
select pg_temp.tick('2026-12-20T18:00:30+10:00');
select is(pg_temp.sent('going_out', '2026-12-20 %'), 0::bigint, 'known-bad: a disabled night-out rule does not fire');
update nudge.rule set enabled = true where key = 'going_out';

-- ---------------------------------------------------------------------------
-- The cap on a heavy morning (review finding 2). Tuesday 22, day 12: no alarm
-- line, TikTok 9:30 to 10:25, Monday unanswered. N3, the 9:00 card and N7
-- all want a send before the windows and the 9pm line.
select pg_temp.phone('app.opened', '2026-12-22T09:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed', '2026-12-22T10:25:00+10:00', '{"app":"tiktok"}');
select pg_temp.tick('2026-12-22T07:45:30+10:00');
select pg_temp.tick('2026-12-22T09:00:30+10:00');
select pg_temp.tick('2026-12-22T10:25:30+10:00');
select pg_temp.tick('2026-12-22T11:00:30+10:00');
select pg_temp.tick('2026-12-22T14:30:30+10:00');
select pg_temp.tick('2026-12-22T19:30:30+10:00');
select pg_temp.tick('2026-12-22T21:00:30+10:00');
select is(pg_temp.sent('night_plan', '2026-12-22 %'), 1::bigint,
          'the 9pm line keeps its send on a heavy morning (known-bad: N3, 9:00, N7 and 11:00 spent the cap and it never went)');
select is(pg_temp.sent('window_afternoon', '2026-12-22 %'), 1::bigint, 'and so does the afternoon window');
select is(pg_temp.sent('clean_ask', '2026-12-22 %'), 1::bigint, 'and the one reminder about Monday');
select is(pg_temp.sent('N7', '2026-12-22 %') + pg_temp.sent('morning_card', '2026-12-22 %'), 0::bigint,
          'N7 and the 9:00 card wait behind them');
select is(pg_temp.planned('2026-12-22'), 4::bigint, 'four planned, never five');

-- ---------------------------------------------------------------------------
-- Sleep out of the score for days 1 to 21, from the quit line.
select is(app._sleep_score('2026-12-12', '2026-12-12T09:00:00+10:00') ->> 'words', 'Sleep stays out of the score until day 22, Fri 1 Jan (D).',
          'Day 2: out of the score, with the day it comes back');
select is(app._sleep_score('2026-12-31', '2026-12-31T09:00:00+10:00') ->> 'in_score', 'false', 'day 21 is still out');
select is(app._sleep_score('2027-01-01', '2027-01-01T09:00:00+10:00') ->> 'in_score', 'true', 'known-bad for the hold: day 22 counts');
select is(app._sleep_score('2026-12-10', '2026-12-10T23:00:00+10:00') ->> 'reason', 'before_day_1', 'before Day 1 nothing scores');
select is(app._night_plan_line('2026-12-11', '2026-12-11T21:00:00+10:00') ->> 'note', 'Night 1. Sleep comes slower this week (research).',
          'night 1 carries one fact on Today');

-- ---------------------------------------------------------------------------
-- The craving card: the pack's lines by day, out of bed at night.
select is(pg_temp.reply_at('bored', '2027-01-05T15:00:00+10:00'),
          'Bored: pick one now. Walk, sauna, Atomic Habits, build something. 2 of 2 passed. Ten minutes.', 'by day, the pack''s Bored line');
select is(left(pg_temp.reply_at('calm', '2027-01-05T22:14:00+10:00'), 5), 'Calm:', 'at 10:14pm it is still day');
select alike(pg_temp.reply_at('calm', '2027-01-05T22:15:00+10:00'), 'Night: out of bed, lamp, book. Back to bed when sleepy.%',
             'from 10:15pm: out of bed, lamp, book');
select alike(pg_temp.reply_at('escape', '2027-01-06T02:00:00+10:00'), 'Night: out of bed, lamp, Atomic Habits.%', 'escape at night: the book by name');
select alike(pg_temp.reply_at('reward', '2027-01-06T06:00:00+10:00'), 'Reward: you train because that''s who you are now.%', 'from 6am it is day again');
select ok(pg_temp.reply_at('reward', '2027-01-06T12:00:00+10:00') not like '%gym was the win%', 'never "the gym was the win"');


select * from finish();
rollback;
