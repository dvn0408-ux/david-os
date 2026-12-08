-- Rules as rows, the tick, the app's writes, the craving reply and the Clean screen.
-- Brief sections 7, 11 and 14. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(60);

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
select alike(ledger.reply(:'fresh', '2026-12-18T20:00:20+10:00') ->> 'body', 'Calm: a walk%', 'the reply lists the replacements for the need');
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
select is(app.clean_summary() -> 'days_clean', '1'::jsonb, 'one day with both substances clean is a streak of one');
-- Yesterday clean too: a streak of two. The day before, only weed: the run stops.
select app.record('clean.status', jsonb_build_object('substance', 'weed', 'clean', true,
         'date', to_char((now() at time zone 'Australia/Brisbane') - interval '28 hours', 'YYYY-MM-DD')));
select app.record('clean.status', jsonb_build_object('substance', 'vape', 'clean', true,
         'date', to_char((now() at time zone 'Australia/Brisbane') - interval '28 hours', 'YYYY-MM-DD')));
select app.record('clean.status', '{"substance":"weed","clean":true}', now() - interval '2 days');
select is(app.clean_summary() -> 'days_clean', '2'::jsonb, 'a mark names its day; a day with one substance unmarked ends the streak');
select app.record('clean.status', '{"substance":"weed","clean":false}', now() + interval '1 second');
select is(app.clean_summary() -> 'days_clean', '0'::jsonb, 'a slip today ends the run today, not at 4am');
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

select * from finish();
rollback;
