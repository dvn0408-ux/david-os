-- Rules as rows, the tick, the app's writes, the craving reply and the Clean screen.
-- Brief sections 7, 11 and 14. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(135);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-00000000d0d0', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'test@example.com', '', now(), now(), now());
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'test-iphone', 'iphone', repeat('a', 64));
insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a1', repeat('k', 40), repeat('a', 16)),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a2', repeat('k', 40), repeat('a', 16));
update ops.push_subscription set revoked_at = now() where id = '00000000-0000-0000-0000-0000000000a2';
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');
-- A stranger with a live subscription (signups are closed, but the tick must not rely on it).
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-00000000beef', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'stranger@example.com', '', now(), now(), now());
insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth) values
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-00000000beef', 'https://push.example/a3', repeat('k', 40), repeat('a', 16));

-- The rules added on 9 December (N2, N3, N7, N9, N13, N14) are switched off
-- for the N1 and N6 checks above their own section, so a silent feed in these
-- fixtures does not queue an N14 into their counts. They are tested below.
select is((select enabled from nudge.rule where key = 'N13'), false,
          'N13, the old 9pm "clean so far?" alert, ships switched off (the 9pm line is the plan, nothing to tap)');
update nudge.rule set enabled = false where key in ('N2', 'N3', 'N7', 'N9', 'N13', 'N14');

-- The phone writes one event at a Brisbane time; the server clock is the same moment.
create function pg_temp.phone(kind text, at text, payload jsonb default '{}') returns uuid language sql as $$
  select (ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.tick(at text) returns jsonb language sql as $$ select nudge.tick(at::timestamptz) $$;
create function pg_temp.queued(rule text) returns bigint language sql as $$
  select count(*) from nudge.sent where rule_key = rule and attempted_at is null $$;

-- ---------------------------------------------------------------------------
-- N1: the dock alert. Night of Wednesday 16 December, no charger events at all.
select is(pg_temp.tick('2026-12-16T22:14:59+10:00') -> 'queued', '0'::jsonb, 'N1 does not fire before 10:15pm');
select is(pg_temp.tick('2026-12-16T22:16:00+10:00') -> 'queued', '1'::jsonb, 'N1 fires at 10:15pm when no charger event has been seen (unmeasured is not a pass)');
select is((select slot from nudge.sent where rule_key = 'N1'), '2026-12-16 22:15', 'the N1 alert carries its night and slot');
select is((select subscription_id from nudge.sent where rule_key = 'N1'), '00000000-0000-0000-0000-0000000000a1', 'N1 goes to the active subscription only, not the revoked one');
select is(pg_temp.tick('2026-12-16T22:17:00+10:00') -> 'queued', '0'::jsonb, 'a second tick in the same slot queues nothing');
select is(pg_temp.tick('2026-12-16T22:30:00+10:00') -> 'queued', '0'::jsonb, 'nothing fires between the two slots');
select is(pg_temp.tick('2026-12-16T22:46:00+10:00') -> 'queued', '1'::jsonb, 'N1 fires again at 10:45pm');
select alike((select body from nudge.sent where rule_key = 'N1' and slot like '% 22:45'), '10:45.%', 'the 10:45 alert says 10:45');
select is((select count(*) from nudge.sent where rule_key = 'N1'), 2::bigint, 'two N1 alerts are queued for the night');
select is((select delivered from nudge.sent where rule_key = 'N1' and slot like '% 22:15'), false,
          'an alert not sent within 20 minutes is retired, never sent late');

-- Docked at 10:10pm on Thursday 17 December: no alert.
select pg_temp.phone('charger.connected', '2026-12-17T22:10:00+10:00', '{"battery":41}');
select is(pg_temp.tick('2026-12-17T22:16:00+10:00') -> 'queued', '0'::jsonb, 'N1 stays quiet when the phone is on the charger');
-- Picked up again at 10:12pm: alert.
select pg_temp.phone('charger.disconnected', '2026-12-17T22:12:00+10:00', '{"battery":42}');
select is(pg_temp.tick('2026-12-17T22:16:30+10:00') -> 'queued', '1'::jsonb, 'N1 fires when the latest charger event is a pick-up');
-- Docked eight minutes after the alert: acted on.
select pg_temp.phone('charger.connected', '2026-12-17T22:24:00+10:00', '{"battery":43}');
select pg_temp.tick('2026-12-17T22:25:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'N1' and slot = '2026-12-17 22:15'),
          timestamptz '2026-12-17T22:24:00+10:00', 'N1 is acted on when the charger connects within 20 minutes');
select is((select acted_at from nudge.sent where rule_key = 'N1' and slot = '2026-12-16 22:15'), null,
          'an N1 with no dock after it stays not acted on');
select is(pg_temp.tick('2026-12-17T22:46:00+10:00') -> 'queued', '0'::jsonb, 'no 10:45 alert once docked');

select is((select count(*) from nudge.sent where subscription_id = '00000000-0000-0000-0000-0000000000a3'), 0::bigint,
          'a stranger''s subscription receives no alert');

-- Docked at 8:30pm on Saturday 19 December and left there: docked.
select pg_temp.phone('charger.connected', '2026-12-19T20:30:00+10:00', '{"battery":60}');
select is(pg_temp.tick('2026-12-19T22:16:00+10:00') -> 'queued', '0'::jsonb, 'a phone docked before 9pm is docked');
select is(pg_temp.tick('2026-12-20T22:16:00+10:00') -> 'queued', '1'::jsonb, 'a charger event older than 24 hours no longer counts as docked');

-- The known-bad fixture: the rule switched off must stop the alert.
update nudge.rule set enabled = false where key = 'N1';
select is(pg_temp.tick('2026-12-21T22:16:00+10:00') -> 'queued', '0'::jsonb, 'a disabled N1 does not fire');
update nudge.rule set enabled = true where key = 'N1';
select isnt((select value from ops.setting where key = 'rules_last_tick'), null, 'the tick records when it last ran');
select throws_ok($$select ops.call_rules()$$, 'P0001', null, 'the cron tick fails loudly when functions_url is not set');

-- ---------------------------------------------------------------------------
-- N6: ten minutes after a craving.
select pg_temp.phone('craving.logged', '2026-12-16T20:00:00+10:00', '{"need":"calm","intensity":4}') as id \gset
select is(pg_temp.tick('2026-12-16T20:09:59+10:00') -> 'queued', '0'::jsonb, 'N6 does not fire before ten minutes');
select is(pg_temp.tick('2026-12-16T20:10:30+10:00') -> 'queued', '1'::jsonb, 'N6 fires ten minutes after the craving');
select is((select url from nudge.sent where rule_key = 'N6'), '/clean?craving=' || :'id', 'N6 opens the Clean screen at that craving');
select is((select about_event_id::text from nudge.sent where rule_key = 'N6'), :'id', 'N6 records which craving it is about');
select is(pg_temp.tick('2026-12-16T20:11:30+10:00') -> 'queued', '0'::jsonb, 'N6 fires once per craving');

-- Resolved in the app: acted on.
select pg_temp.phone('craving.resolved', '2026-12-16T20:12:00+10:00', jsonb_build_object('craving_id', :'id', 'passed', true, 'replacement', 'walk'));
select pg_temp.tick('2026-12-16T20:13:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'N6'), timestamptz '2026-12-16T20:12:00+10:00', 'N6 is acted on when the craving is resolved');

-- A craving resolved inside ten minutes gets no follow-up.
select pg_temp.phone('craving.logged', '2026-12-16T21:00:00+10:00', '{"need":"bored","intensity":2}') as id2 \gset
select pg_temp.phone('craving.resolved', '2026-12-16T21:04:00+10:00', jsonb_build_object('craving_id', :'id2', 'passed', true));
select is(pg_temp.tick('2026-12-16T21:11:00+10:00') -> 'queued', '0'::jsonb, 'no N6 for a craving already resolved');

-- A craving from 50 minutes ago is left alone.
select pg_temp.phone('craving.logged', '2026-12-16T18:00:00+10:00', '{"need":"escape","intensity":3}');
select is(pg_temp.tick('2026-12-16T18:50:00+10:00') -> 'queued', '0'::jsonb, 'no late N6 after 40 minutes');

-- Quiet hours do not stop N6.
select pg_temp.phone('craving.logged', '2026-12-16T23:30:00+10:00', '{"need":"calm","intensity":5}');
select is(pg_temp.tick('2026-12-16T23:41:00+10:00') -> 'queued', '1'::jsonb, 'N6 fires inside quiet hours');
select is(pg_temp.tick('2026-12-16T23:41:00+10:00') -> 'quiet', 'true'::jsonb, 'the tick knows it is quiet hours');

-- The known-bad fixture for N6.
update nudge.rule set enabled = false where key = 'N6';
select pg_temp.phone('craving.logged', '2026-12-17T20:00:00+10:00', '{"need":"calm","intensity":1}');
select is(pg_temp.tick('2026-12-17T20:11:00+10:00') -> 'queued', '0'::jsonb, 'a disabled N6 does not fire');
update nudge.rule set enabled = true where key = 'N6';

-- ---------------------------------------------------------------------------
-- The craving reply.
select pg_temp.phone('craving.logged', '2026-12-18T20:00:00+10:00', '{"need":"calm","intensity":3}') as fresh \gset
select is(ledger.reply(:'fresh', '2026-12-18T20:00:20+10:00') ->> 'title', 'Remember your potential. God''s watching.', 'the reply leads with his why line');
select alike(ledger.reply(:'fresh', '2026-12-18T20:00:20+10:00') ->> 'body', 'Calm: two breaths in, one long breath out, five times. Then Mac Miller or country, and a walk.%',
             'the reply lists the replacements for the need, word for word as DOS Craving shows them (phone/make.py NEEDS)');
select alike(ledger.reply(:'fresh', '2026-12-18T20:00:20+10:00') ->> 'body', '%2 of 2 passed.%', 'the reply carries his record');
select pg_temp.phone('craving.resolved', '2026-12-16T20:30:00+10:00', jsonb_build_object('craving_id', :'id', 'passed', false));
select alike(ledger.reply(:'fresh', '2026-12-18T20:00:20+10:00') ->> 'body', '%1 of 2 passed.%', 'a second verdict on a craving replaces the first in the record');
select is(ledger.reply(:'fresh', '2026-12-18T20:01:30+10:00'), null, 'a craving over 60 seconds old gets no reply');
select is(ledger.reply((select id from ledger.event where kind = 'charger.connected' limit 1), '2026-12-17T22:10:10+10:00'), null,
          'only a craving gets a reply');

-- ---------------------------------------------------------------------------
-- The app writes as the signed-in user.
select throws_ok($$select app.record('clean.status', '{"substance":"weed","clean":true}')$$, '42501', null,
                 'without a signed-in user the app cannot write');
select is(app.clean_summary(), null, 'without a signed-in user the Clean summary is null');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.record('clean.status', '{"substance":"weed","clean":true}', now(), 'tap-1') -> 'accepted', '1'::jsonb, 'the clean tap is written');
select is(app.record('clean.status', '{"substance":"weed","clean":true}', now(), 'tap-1') -> 'duplicates', '1'::jsonb, 'the same tap twice counts once');
select is(app.record('clean.status', '{"substance":"weed"}') -> 'rejected' -> 0 ->> 'reason', 'payload_does_not_match_schema', 'a bad payload is rejected, not stored');
select is(app.record('clean.status', '{"substance":"vape","clean":true}') -> 'accepted', '1'::jsonb, 'the second substance is written');
select is(app.clean_summary() -> 'today', '{"weed": true, "vape": true}'::jsonb, 'the Clean summary shows today''s marks');
select is(app.clean_summary() -> 'confirmed_total', '0'::jsonb,
          'marks made today are "clean so far": a day is confirmed only by an answer after it ends (CLEAN_MODEL 3; it counted today as a streak of one)');
-- Yesterday clean too: a streak of two. The day before, only weed: the run stops.
select app.record('clean.status', jsonb_build_object('substance', 'weed', 'clean', true,
         'date', to_char((now() at time zone 'Australia/Brisbane') - interval '28 hours', 'YYYY-MM-DD')));
select app.record('clean.status', jsonb_build_object('substance', 'vape', 'clean', true,
         'date', to_char((now() at time zone 'Australia/Brisbane') - interval '28 hours', 'YYYY-MM-DD')));
select app.record('clean.status', '{"substance":"weed","clean":true}', now() - interval '2 days');
select is(app.clean_summary() -> 'confirmed_total',
          (select case when (s ->> 'day_key')::date - 1 >= (s ->> 'day1')::date then '1' else '0' end::jsonb from (select app.clean_summary() as s) x),
          'a mark names its day: yesterday answered this morning confirms yesterday from Day 1 on; a weed mark made during its own day confirms nothing');
select app.record('clean.status', '{"substance":"weed","clean":false}', now() + interval '1 second');
select is(app.clean_summary() -> 'slipped_today',
          (select to_jsonb(not (s ->> 'pre_quit')::boolean) from (select app.clean_summary() as s) x),
          'a slipped mark today makes today a slip day at once, not at 4am (before Day 1 nothing counts)');
select is(app.clean_summary() -> 'today' -> 'weed', 'false'::jsonb, 'the latest mark of the day decides');
select is(app.clean_summary() -> 'record' -> 'logged', '6'::jsonb, 'the Clean summary counts every craving logged');
select is(app.clean_summary(:'id') -> 'craving' -> 'passed', 'false'::jsonb, 'the Clean summary answers for the craving an alert points at, with its latest verdict');
select is(app.clean_summary('00000000-0000-0000-0000-00000000beef') -> 'craving', 'null'::jsonb, 'an unknown craving id gives null, not an error');
select is(app.record('craving.logged', '{"need":"calm","intensity":2}', '2026-12-20T12:00:00+10:00') -> 'accepted', '1'::jsonb, 'a craving can be logged from the app');
select is(app.today_summary('2026-12-20T12:30:00+10:00') -> 'cravings_today', '1'::jsonb, 'Today counts cravings for the day');
select is(app.today_summary('2026-12-20T12:30:00+10:00') -> 'open_craving' ->> 'need', 'calm', 'Today carries the open craving');
select is(app.today_summary('2026-12-20T16:00:00+10:00') -> 'open_craving', 'null'::jsonb, 'a craving three hours old is no longer open on Today');
select throws_ok($$select nudge.tick()$$, '42501', null, 'a signed-in user cannot run the tick');
reset role;

set local role anon;
select throws_ok($$select app.record('clean.status', '{"substance":"weed","clean":true}')$$, '42501', null, 'the public key cannot write');
select throws_ok($$select app.clean_summary()$$, '42501', null, 'the public key cannot read the Clean summary');
reset role;

-- The event written by the app carries the app source and the self-reported tier.
select is((select source || '/' || tier from ledger.event where kind = 'clean.status' limit 1), 'app/self_reported',
          'an app write is marked app and self-reported');

-- ---------------------------------------------------------------------------
-- The rules added on 9 December. Fixtures live in January 2027, after the
-- N1 and N6 fixtures above, with the owner's one live subscription.
update nudge.rule set enabled = true where key in ('N2', 'N3', 'N7', 'N9', 'N13', 'N14');
create function pg_temp.sent(rule text, slot_like text default '%') returns bigint language sql as $$
  select count(*) from nudge.sent where rule_key = rule and coalesce(slot, '') like slot_like $$;
create function pg_temp.acted(rule text, slot_like text) returns timestamptz language sql as $$
  select acted_at from nudge.sent where rule_key = rule and slot like slot_like $$;

-- N2: off the dock in the night. Docked 10pm on 5 January, picked up 1:12am.
select pg_temp.phone('charger.connected', '2027-01-05T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-01-06T01:12:00+10:00');
select pg_temp.tick('2027-01-06T01:15:00+10:00');
select is(pg_temp.sent('N2'), 0::bigint, 'N2 waits ten minutes for the phone to come back');
select pg_temp.tick('2027-01-06T01:23:00+10:00');
select is(pg_temp.sent('N2'), 1::bigint, 'N2 fires ten minutes after a night pick-up, inside quiet hours');
select is((select body from nudge.sent where rule_key = 'N2'), 'Phone is off the dock at 1:12am. Dock it.', 'N2 names the time of the pick-up');
select is((select slot from nudge.sent where rule_key = 'N2'), '2027-01-05 night', 'N2 belongs to the night it happened (the 4am rule)');
select pg_temp.tick('2027-01-06T01:24:00+10:00');
select is(pg_temp.sent('N2'), 1::bigint, 'N2 fires once a night');
select pg_temp.phone('charger.connected', '2027-01-06T01:30:00+10:00');
select pg_temp.tick('2027-01-06T01:31:00+10:00');
select is(pg_temp.acted('N2', '2027-01-05 night'), timestamptz '2027-01-06T01:30:00+10:00', 'N2 is acted on when the charger connects within 10 minutes');
-- A second pick-up the same night, docked again inside ten minutes: nothing.
select pg_temp.phone('charger.disconnected', '2027-01-06T02:40:00+10:00');
select pg_temp.phone('charger.connected', '2027-01-06T02:45:00+10:00');
select pg_temp.tick('2027-01-06T02:51:00+10:00');
select is(pg_temp.sent('N2'), 1::bigint, 'a pick-up docked again inside ten minutes does not fire N2');
-- Must not fire: an evening pick-up, and a night pick-up with no dock before it.
select pg_temp.phone('charger.connected', '2027-01-06T19:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-01-06T20:00:00+10:00');
select pg_temp.tick('2027-01-06T20:12:00+10:00');
select is(pg_temp.sent('N2'), 1::bigint, 'a pick-up at 8pm is not a night pick-up');
select pg_temp.phone('charger.disconnected', '2027-01-07T23:30:00+10:00');
select pg_temp.tick('2027-01-07T23:42:00+10:00');
select is(pg_temp.sent('N2'), 1::bigint, 'a night pick-up with no dock that night does not fire N2');

-- N3: no alarm stopped by 7:45am on 8 January.
select pg_temp.tick('2027-01-08T07:44:00+10:00');
select is(pg_temp.sent('N3'), 0::bigint, 'N3 does not fire before 7:45');
select pg_temp.tick('2027-01-08T07:46:00+10:00');
select is(pg_temp.sent('N3', '2027-01-08 07:45'), 1::bigint, 'N3 fires at 7:45 when no alarm has been stopped since 5am');
select pg_temp.tick('2027-01-08T07:47:00+10:00');
select is(pg_temp.sent('N3'), 1::bigint, 'N3 fires once a morning');
select pg_temp.phone('alarm.stopped', '2027-01-08T08:05:00+10:00', '{"label":"Wake"}');
select pg_temp.tick('2027-01-08T08:06:00+10:00');
select is(pg_temp.acted('N3', '2027-01-08 07:45'), timestamptz '2027-01-08T08:05:00+10:00', 'N3 is acted on when the alarm stops within 30 minutes');
select pg_temp.phone('alarm.stopped', '2027-01-09T07:20:00+10:00', '{"label":"Wake"}');
select pg_temp.tick('2027-01-09T07:46:00+10:00');
select is(pg_temp.sent('N3'), 1::bigint, 'N3 stays quiet when the alarm was stopped');

-- N13: 9pm.
select pg_temp.tick('2027-01-08T20:59:00+10:00');
select is(pg_temp.sent('N13'), 0::bigint, 'N13 does not fire before 9pm');
select pg_temp.tick('2027-01-08T21:01:00+10:00');
select is(pg_temp.sent('N13', '2027-01-08 21:00'), 1::bigint, 'N13 fires at 9pm');
select pg_temp.tick('2027-01-08T21:02:00+10:00');
select is(pg_temp.sent('N13'), 1::bigint, 'N13 fires once a night');
select pg_temp.phone('clean.status', '2027-01-08T21:30:00+10:00', '{"substance":"weed","clean":true,"date":"2027-01-08"}');
select pg_temp.tick('2027-01-08T21:31:00+10:00');
select is(pg_temp.acted('N13', '2027-01-08 21:00'), timestamptz '2027-01-08T21:30:00+10:00', 'N13 is acted on by a clean mark that night');
select pg_temp.phone('checkin.evening', '2027-01-09T20:30:00+10:00', '{"text":"ok"}');
select pg_temp.tick('2027-01-09T21:01:00+10:00');
select is(pg_temp.sent('N13'), 1::bigint, 'N13 stays quiet when the evening check-in is already in');

-- N7: Instagram plus TikTok at 45, then 60 minutes. 10 January.
select pg_temp.phone('app.opened', '2027-01-10T10:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-10T10:30:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2027-01-10T12:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed', '2027-01-10T12:10:00+10:00', '{"app":"tiktok"}');
select pg_temp.tick('2027-01-10T12:11:00+10:00');
select is(pg_temp.sent('N7'), 0::bigint, 'N7 is quiet at 40 minutes');
select pg_temp.phone('app.opened', '2027-01-10T13:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.tick('2027-01-10T13:06:00+10:00');
select is(pg_temp.sent('N7', '2027-01-10 45'), 1::bigint, 'N7 fires when the open session carries the total past 45');
select is((select body from nudge.sent where rule_key = 'N7' and slot = '2027-01-10 45'), '45 of 60 minutes used.', 'N7 says 45 of 60');
select pg_temp.tick('2027-01-10T13:07:00+10:00');
select is(pg_temp.sent('N7'), 1::bigint, 'N7 fires once per slot');
select pg_temp.tick('2027-01-10T13:30:00+10:00');
select is(pg_temp.sent('N7', '2027-01-10 60'), 1::bigint, 'an open with no close is capped at 20 minutes; N7 fires at 60');
select alike((select body from nudge.sent where rule_key = 'N7' and slot = '2027-01-10 60'), '60 of 60 minutes used.%', 'N7 says the allowance is used');
select pg_temp.phone('app.opened', '2027-01-10T14:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-10T14:10:00+10:00', '{"app":"instagram"}');
select pg_temp.tick('2027-01-11T04:01:00+10:00');
select is(pg_temp.acted('N7', '2027-01-10 60'), null, 'a later session over 5 minutes means N7 was not acted on');
select pg_temp.phone('app.opened', '2027-01-12T09:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-12T09:46:00+10:00', '{"app":"instagram"}');
select pg_temp.tick('2027-01-12T09:47:00+10:00');
select is(pg_temp.sent('N7', '2027-01-12 45'), 1::bigint, 'N7 fires on a closed session past 45');
select pg_temp.phone('app.opened', '2027-01-12T10:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-01-12T10:03:00+10:00', '{"app":"instagram"}');
select pg_temp.tick('2027-01-13T04:01:00+10:00');
select is(pg_temp.acted('N7', '2027-01-12 45'), timestamptz '2027-01-13T04:00:00+10:00', 'N7 is acted on at the day''s end when no later session passed 5 minutes');

-- N9: a tobacco or vaping purchase.
select pg_temp.phone('pay.tapped', '2027-01-14T15:00:00+10:00', '{"merchant":"FREECHOICE TOBACCONIST","amount":"$32.00","card":"NAB"}') as vape_tap \gset
select pg_temp.tick('2027-01-14T15:03:00+10:00');
select is(pg_temp.sent('N9'), 1::bigint, 'N9 fires within 10 minutes of a vaping purchase');
select is((select url || '|' || about_event_id::text from nudge.sent where rule_key = 'N9'), '/clean?slip=1|' || :'vape_tap', 'N9 opens the slip form and names the purchase');
select pg_temp.phone('bank.notified', '2027-01-14T15:01:00+10:00', '{"app":"NAB","raw":"You spent $32.00 at FREECHOICE TOBACCONIST on your NAB card ending 5678"}');
select pg_temp.tick('2027-01-14T15:04:00+10:00');
select is(pg_temp.sent('N9'), 1::bigint, 'the bank alert for the same purchase does not fire N9 again');
select pg_temp.phone('pay.tapped', '2027-01-14T23:30:00+10:00', '{"merchant":"VAPE KING","amount":"$25.00","card":"NAB"}');
select pg_temp.tick('2027-01-14T23:35:00+10:00');
select is(pg_temp.sent('N9'), 2::bigint, 'N9 fires inside quiet hours');
select pg_temp.phone('slip.logged', '2027-01-14T23:50:00+10:00', '{"substance":"vape","what":"bought one"}');
select pg_temp.tick('2027-01-14T23:51:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'N9' and sent_at = '2027-01-14T23:35:00+10:00'), timestamptz '2027-01-14T23:50:00+10:00',
          'N9 is acted on when a slip is logged within 2 hours');
select pg_temp.phone('pay.tapped', '2027-01-15T10:00:00+10:00', '{"merchant":"Woolworths","amount":"$40.00","card":"NAB"}');
select pg_temp.tick('2027-01-15T10:02:00+10:00');
select is(pg_temp.sent('N9'), 2::bigint, 'groceries do not fire N9');
select pg_temp.phone('pay.tapped', '2027-01-15T11:00:00+10:00', '{"merchant":"TSG Jindalee","amount":"$30.00","card":"NAB"}');
select pg_temp.tick('2027-01-15T11:20:00+10:00');
select is(pg_temp.sent('N9'), 2::bigint, 'a vaping purchase first seen after 10 minutes is not nudged late');
-- Known-bad for the substring match: a smokehouse is dinner, not a slip.
select pg_temp.phone('pay.tapped', '2027-01-15T19:00:00+10:00', '{"merchant":"SMOKEHOUSE BBQ BRISBANE","amount":"$48.00","card":"NAB"}');
select pg_temp.tick('2027-01-15T19:03:00+10:00');
select is(pg_temp.sent('N9'), 2::bigint, 'a tap at a smokehouse restaurant does not fire N9');

-- N13 and the clean tap. Both marks for the day in at 8:30pm: N13 stays
-- quiet (the Clean screen is the evening path in the quit week).
select pg_temp.phone('clean.status', '2027-01-16T20:30:00+10:00', '{"substance":"weed","clean":true,"date":"2027-01-16"}');
select pg_temp.phone('clean.status', '2027-01-16T20:30:05+10:00', '{"substance":"vape","clean":true,"date":"2027-01-16"}');
select pg_temp.tick('2027-01-16T21:01:00+10:00');
select is(pg_temp.sent('N13', '2027-01-16 21:00'), 0::bigint, 'N13 stays quiet when both clean marks for the day are in (known-bad for the check-in-only test)');
-- One mark of two is not the evening tap.
select pg_temp.phone('clean.status', '2027-01-17T20:30:00+10:00', '{"substance":"weed","clean":true,"date":"2027-01-17"}');
select pg_temp.tick('2027-01-17T21:01:00+10:00');
select is(pg_temp.sent('N13', '2027-01-17 21:00'), 1::bigint, 'one mark of two does not silence N13');
-- This morning's marks name yesterday, so they do not silence tonight.
select pg_temp.phone('clean.status', '2027-01-18T07:40:00+10:00', '{"substance":"weed","clean":true,"date":"2027-01-17"}');
select pg_temp.phone('clean.status', '2027-01-18T07:40:05+10:00', '{"substance":"vape","clean":true,"date":"2027-01-17"}');
select pg_temp.tick('2027-01-18T21:01:00+10:00');
select is(pg_temp.sent('N13', '2027-01-18 21:00'), 1::bigint, 'marks for yesterday made this morning do not silence tonight''s N13');

-- N14: a feed silent past its gap. The charger expects a dock every 26 hours.
-- The heartbeat and the step count come from shortcuts run by hand, and
-- silence from Instagram and TikTok is the point: none of the three has a gap.
select pg_temp.phone('charger.connected', '2027-01-20T08:00:00+10:00');
select pg_temp.phone('heartbeat', '2027-01-20T08:00:00+10:00', '{"battery":70}');
select pg_temp.phone('health.steps', '2027-01-20T08:00:00+10:00', '{"date":"2027-01-20","steps":4200}');
select pg_temp.tick('2027-01-21T09:00:00+10:00');
select is(pg_temp.sent('N14', '2027-01-21 charger.connected'), 0::bigint, 'N14 is quiet inside the gap');
select pg_temp.tick('2027-01-21T10:30:00+10:00');
select is(pg_temp.sent('N14', '2027-01-21 charger.connected'), 1::bigint, 'N14 fires when the charger is silent past 26 hours');
select alike((select body from nudge.sent where slot = '2027-01-21 charger.connected'), 'No charger events for 26 hours.%', 'N14 names the kind and the hours');
select pg_temp.tick('2027-01-21T10:31:00+10:00');
select is(pg_temp.sent('N14', '2027-01-21 charger.connected'), 1::bigint, 'N14 fires once per kind per day');
select pg_temp.phone('charger.connected', '2027-01-21T11:00:00+10:00');
select pg_temp.tick('2027-01-21T11:01:00+10:00');
select is(pg_temp.acted('N14', '2027-01-21 charger.connected'), timestamptz '2027-01-21T11:00:00+10:00', 'N14 is acted on when the kind reports again');
select is(pg_temp.sent('N14', '% txn.synced'), 0::bigint, 'a kind that has never reported does not fire N14');
select is(pg_temp.sent('N14', '% water.logged'), 0::bigint, 'a kind with no expected gap does not fire N14');
select pg_temp.tick('2027-01-22T23:00:00+10:00');
select is(pg_temp.sent('N14', '2027-01-22 charger.connected'), 0::bigint, 'N14 keeps quiet hours');
select pg_temp.tick('2027-01-23T08:00:00+10:00');
select is(pg_temp.sent('N14', '2027-01-23 charger.connected'), 1::bigint, 'N14 fires once quiet hours end');
select is(pg_temp.sent('N14', '% heartbeat'), 0::bigint, 'a heartbeat silent for three days does not fire N14 (known-bad for the 26-hour gap)');
select is(pg_temp.sent('N14', '% health.steps'), 0::bigint, 'a step count silent for three days does not fire N14');
select is(pg_temp.sent('N14', '% app.opened'), 0::bigint, 'eleven days off Instagram and TikTok never fire N14 (known-bad for the 3-day gap)');

-- The push cap: 4 planned alerts a day (ops.setting push_cap), not counting
-- the exempt keys (ops.setting push_exempt: the dock alerts, the craving
-- follow-up, a watched purchase, a night out).
insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
select 'N14', 'x', 'x', '/setup', '00000000-0000-0000-0000-0000000000a1', '2027-02-01 k' || i, '2027-02-01T10:00:00+10:00' from generate_series(1, 4) i;
insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
select r, 'x', 'x', '/', '00000000-0000-0000-0000-0000000000a1', '2027-02-01 x' || r, '2027-02-01T11:00:00+10:00'
  from unnest(array['N1', 'N2', 'N6', 'N9', 'going_out']) r;
select is(pg_temp.tick('2027-02-01T21:01:00+10:00') -> 'budget_left', '0'::jsonb,
          'four planned sends use the day''s cap of 4; the dock alerts, the follow-up, a purchase and a night out do not count (it was 8)');
select is(pg_temp.sent('N13', '2027-02-01 21:00'), 0::bigint, 'N13 does not fire when the cap is spent');
-- The exempt rows were only there to be left out of the count.
delete from nudge.sent where slot like '2027-02-01 x%';
select is(pg_temp.sent('night_plan', '2027-02-01 %'), 0::bigint, 'nor does the 9pm line: a fifth planned alert is never sent');
select pg_temp.phone('pay.tapped', '2027-02-01T21:02:00+10:00', '{"merchant":"VAPE KING","amount":"$25.00","card":"NAB"}');
select pg_temp.tick('2027-02-01T21:03:00+10:00');
select is(pg_temp.sent('N9'), 3::bigint, 'N9 is exempt from the budget');
insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
select 'N14', 'x', 'x', '/setup', '00000000-0000-0000-0000-0000000000a1', '2027-02-02 k' || i, '2027-02-02T10:00:00+10:00' from generate_series(1, 2) i;
select pg_temp.tick('2027-02-02T21:01:00+10:00');
select is(pg_temp.sent('N13', '2027-02-02 21:00'), 1::bigint, 'with two sends left N13 (switched on here) still fires');
select is(pg_temp.sent('N14', '2027-02-02 charger.connected'), 0::bigint, 'N14 leaves the last send of the cap');
select is(pg_temp.sent('night_plan', '2027-02-02 %'), 1::bigint, 'and the 9pm line takes it: four planned, no more');
-- The known-bad fixture for the cap: raised back to 8, the fifth goes out.
update ops.setting set value = '8' where key = 'push_cap';
insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
select 'N14', 'x', 'x', '/setup', '00000000-0000-0000-0000-0000000000a1', '2027-02-03 k' || i, '2027-02-03T10:00:00+10:00' from generate_series(1, 4) i;
select pg_temp.tick('2027-02-03T21:01:00+10:00');
select is(pg_temp.sent('night_plan', '2027-02-03 %'), 1::bigint, 'known-bad: with the cap at 8 a fifth planned alert goes out');
update ops.setting set value = '4' where key = 'push_cap';

-- The known-bad fixture for each new rule: switched off, it must not fire.
update nudge.rule set enabled = false where key in ('N2', 'N3', 'N7', 'N9', 'N13', 'N14');
select pg_temp.phone('charger.connected', '2027-02-10T22:00:00+10:00');
select pg_temp.phone('charger.disconnected', '2027-02-11T01:00:00+10:00');
select pg_temp.tick('2027-02-11T01:12:00+10:00');
select is(pg_temp.sent('N2'), 1::bigint, 'a disabled N2 does not fire');
select pg_temp.tick('2027-02-11T07:46:00+10:00');
select is(pg_temp.sent('N3'), 1::bigint, 'a disabled N3 does not fire');
select pg_temp.phone('app.opened', '2027-02-11T09:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-02-11T10:10:00+10:00', '{"app":"instagram"}');
select pg_temp.tick('2027-02-11T10:11:00+10:00');
select is(pg_temp.sent('N7', '2027-02-11 %'), 0::bigint, 'a disabled N7 does not fire');
select pg_temp.phone('pay.tapped', '2027-02-11T12:00:00+10:00', '{"merchant":"VAPE KING","amount":"$25.00","card":"NAB"}');
select pg_temp.tick('2027-02-11T12:01:00+10:00');
select is(pg_temp.sent('N9'), 3::bigint, 'a disabled N9 does not fire');
select pg_temp.tick('2027-02-11T21:01:00+10:00');
select is(pg_temp.sent('N13', '2027-02-11 21:00'), 0::bigint, 'a disabled N13 does not fire');
select is(pg_temp.sent('N14', '2027-02-11 %'), 0::bigint, 'a disabled N14 does not fire');
update nudge.rule set enabled = true where key in ('N2', 'N3', 'N7', 'N9', 'N13', 'N14');

-- ---------------------------------------------------------------------------
-- The fourth fix pass. Fixtures live in March 2027.

-- N14 and the alarm: a sleep-in is behaviour. Alarm Tuesday 2 March 7:30,
-- none on Wednesday.
select pg_temp.phone('alarm.stopped', '2027-03-02T07:30:00+10:00', '{"label":"Wake"}');
select pg_temp.tick('2027-03-03T20:00:00+10:00');
select is(pg_temp.sent('N14', '2027-03-03 alarm.stopped'), 0::bigint, 'one sleep-in does not fire N14 (known-bad for the 26-hour gap)');
select pg_temp.tick('2027-03-04T10:00:00+10:00');
select is(pg_temp.sent('N14', '2027-03-04 alarm.stopped'), 1::bigint, 'two weekday mornings without an alarm stop fire N14');
select alike((select body from nudge.sent where slot = '2027-03-04 alarm.stopped'), 'No alarm events for 50 hours.%', 'N14 says the real silence');
-- Alarm Friday 5 March, none on the weekend.
select pg_temp.phone('alarm.stopped', '2027-03-05T07:30:00+10:00', '{"label":"Wake"}');
select pg_temp.tick('2027-03-07T12:00:00+10:00');
select is(pg_temp.sent('N14', '2027-03-07 alarm.stopped'), 0::bigint, 'a weekend without an alarm does not fire N14 (known-bad for a gap without rest days)');
select pg_temp.tick('2027-03-08T09:00:00+10:00');
select is(pg_temp.sent('N14', '2027-03-08 alarm.stopped'), 0::bigint, 'nor does Monday morning after it');

-- N7 counts sessions as Today does. Monday 15 March: a pause re-fire
-- (open, close 5 s later, the shortcut's own re-fire 9 s after the open,
-- close at 20:10) is one session, and a re-open at 20:30 is the second.
select pg_temp.phone('app.opened', '2027-03-15T20:00:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-03-15T20:00:05+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2027-03-15T20:00:09+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-03-15T20:10:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2027-03-15T20:30:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-03-15T20:35:00+10:00', '{"app":"instagram"}');
select is((select count(*) || '/' || sum(minutes) from nudge.app_sessions('2027-03-15', '2027-03-15T20:40:00+10:00')), '2/15.0',
          'a pause re-fire continues its session: 2 sessions, 15 minutes (known-bad: the old helper gave 3)');
select is((select count(*) || '/' || sum(minutes) from nudge.app_sessions('2027-03-15', '2027-03-15T20:40:00+10:00')),
          (select count(*) || '/' || sum(minutes) || '.0' from app._app_sessions('2027-03-15', '2027-03-15T20:40:00+10:00') where app in ('instagram', 'tiktok')),
          'N7''s sessions are Today''s sessions');
-- A re-fire after N7 is not a new session. Tuesday 16 March: TikTok 8:00 to
-- 8:30, Instagram from 9:00; N7 fires at 9:16 (46 minutes). The 9:20 pause
-- and its re-fire continue the 9:00 session to 9:30, so no session started
-- after the alert and N7 is acted on at the day's end.
select pg_temp.phone('app.opened', '2027-03-16T08:00:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.closed', '2027-03-16T08:30:00+10:00', '{"app":"tiktok"}');
select pg_temp.phone('app.opened', '2027-03-16T09:00:00+10:00', '{"app":"instagram"}');
select pg_temp.tick('2027-03-16T09:16:00+10:00');
select is(pg_temp.sent('N7', '2027-03-16 45'), 1::bigint, 'N7 fires at 46 minutes');
select pg_temp.phone('app.closed', '2027-03-16T09:20:00+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.opened', '2027-03-16T09:20:09+10:00', '{"app":"instagram"}');
select pg_temp.phone('app.closed', '2027-03-16T09:30:00+10:00', '{"app":"instagram"}');
select pg_temp.tick('2027-03-17T04:01:00+10:00');
select is(pg_temp.acted('N7', '2027-03-16 45'), timestamptz '2027-03-17T04:00:00+10:00',
          'a pause re-fire after the alert is not a new session; N7 is acted on (known-bad: the old helper saw a 10-minute session)');

select * from finish();
rollback;
