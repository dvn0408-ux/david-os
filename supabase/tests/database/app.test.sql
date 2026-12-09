-- The app schema and push tables. Brief sections 7, 11 and 14.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(40);

-- A signed-in user, as Supabase Auth would create one.
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-00000000d0d0', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'test@example.com', '', now(), now(), now());

-- The owner. Every app.* screen is his alone; with no owner recorded, nobody's.
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');

insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'test-iphone', 'iphone', repeat('a', 64));

-- Two real events today and one test ping, which must not count.
select ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
  jsonb_build_object('kind', 'water.logged', 'occurred_at', to_char(now() at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00'),
  jsonb_build_object('kind', 'heartbeat',    'occurred_at', to_char((now() + interval '1 second') at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00', 'payload', '{"battery":80}'::jsonb),
  jsonb_build_object('kind', 'test.ping',    'occurred_at', to_char(now() at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00'))));

insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth)
values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a1', repeat('k', 40), repeat('a', 16));
insert into nudge.sent (id, rule_key, title, body, url, subscription_id, delivered)
values ('00000000-0000-0000-0000-0000000000b1', 'canary', 'Hello', 'Body', '/setup', '00000000-0000-0000-0000-0000000000a1', true);

select is(app.today_summary(), null, 'without a signed-in user the summary is null');
select is(app.setup_status(), null, 'without a signed-in user the setup status is null');
select is(app.mark_opened('00000000-0000-0000-0000-0000000000b1'), false, 'without a signed-in user a tap is not recorded');
select is(app.clean_summary(), null, 'without a signed-in user the Clean screen is null');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.today_summary() -> 'events_today', '2'::jsonb, 'events today excludes test pings');
select is(app.today_summary() -> 'days_on_system', '1'::jsonb, 'days on the system counts distinct days with real events');
select is(app.today_summary() ->> 'last_kind', 'heartbeat', 'the last real event is named');
select is(app.setup_status() -> 'phone' ->> 'name', 'test-iphone', 'setup status names the phone');
select is(app.setup_status() -> 'phone' -> 'events', '2'::jsonb, 'setup status counts the phone''s real events');
select isnt(app.setup_status() -> 'phone' ->> 'last_heartbeat_at', null, 'setup status carries the last heartbeat');
select is(app.setup_status() -> 'push' -> 'subscriptions', '1'::jsonb, 'setup status counts the active subscriptions');
select is(app.mark_opened('00000000-0000-0000-0000-0000000000b1'), true, 'the first tap on an alert is recorded');
select is(app.mark_opened('00000000-0000-0000-0000-0000000000b1'), false, 'a second tap on the same alert is not recorded again');
select isnt(app.setup_status() -> 'push' ->> 'last_opened_at', null, 'setup status shows the tap');
select is(app.mark_opened('00000000-0000-0000-0000-0000000000ff'), false, 'an unknown alert id is refused');
select is((select s ->> 'state' from jsonb_array_elements(app.setup_status() -> 'steps') s where s ->> 'key' = 'heartbeat'), 'proven',
          'the heartbeat proves the logging step, as ops.setup_evidence says');
reset role;
update ops.device set revoked_at = now() where id = '00000000-0000-0000-0000-000000000001';
set local role authenticated;
select is((select s ->> 'state' from jsonb_array_elements(app.setup_status() -> 'steps') s where s ->> 'key' = 'phone_key'), 'waiting',
          'a revoked phone key proves nothing (the known-bad fixture)');
reset role;
update ops.device set revoked_at = null where id = '00000000-0000-0000-0000-000000000001';
-- A sleep-in (third fix round): the last alarm stop and the last dock were 30
-- hours ago. A day without an alarm is behaviour: the wake step stays proven
-- on Setup and in ops.setup_evidence. The known-bad fixture: the charger,
-- the phone's daily proof of life, still goes red past its 26-hour gap.
select ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
  jsonb_build_object('kind', 'alarm.stopped',        'occurred_at', to_char((now() - interval '30 hours') at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00'),
  jsonb_build_object('kind', 'charger.connected',    'occurred_at', to_char((now() - interval '31 hours') at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00'),
  jsonb_build_object('kind', 'charger.disconnected', 'occurred_at', to_char((now() - interval '30 hours') at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00'))));
select is(ops.setup_evidence(now()) -> 'wake', 'true'::jsonb, 'a day without an alarm leaves verify:setup''s wake proven (it went false at 26 hours)');
select is(ops.setup_evidence(now()) -> 'charger', 'false'::jsonb, 'a charger silent past its gap is still red (the known-bad fixture)');
set local role authenticated;
select is((select s ->> 'state' || '|' || (s ->> 'evidence') from jsonb_array_elements(app.setup_status() -> 'steps') s where s ->> 'key' = 'wake'),
          'proven|Alarm stop logged', 'Setup shows DOS Wake proven after a sleep-in (it showed red)');
select is((select s ->> 'state' from jsonb_array_elements(app.setup_status() -> 'steps') s where s ->> 'key' = 'charger'), 'stale',
          'and Setup shows the silent charger red');
reset role;
set local role authenticated;
select throws_ok($$select count(*) from ledger.event$$, '42501', null, 'a signed-in user cannot read the ledger directly');
select throws_ok($$select count(*) from ops.push_subscription$$, '42501', null, 'a signed-in user cannot read push subscriptions directly');
select throws_ok($$select count(*) from nudge.sent$$, '42501', null, 'a signed-in user cannot read the nudge log directly');
reset role;

set local role anon;
select throws_ok($$select app.today_summary()$$, '42501', null, 'the public key cannot call the summary');
select throws_ok($$select app.mark_opened('00000000-0000-0000-0000-0000000000b1')$$, '42501', null, 'the public key cannot record a tap');
reset role;

-- Another signed-in user cannot touch David's alerts (signups are closed, but the function must not rely on it).
insert into nudge.sent (id, rule_key, title, body, url, subscription_id, delivered)
values ('00000000-0000-0000-0000-0000000000b2', 'canary', 'Hello', 'Body', '/setup', '00000000-0000-0000-0000-0000000000a1', true);
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000beef","role":"authenticated"}';
select is(app.mark_opened('00000000-0000-0000-0000-0000000000b2'), false, 'a stranger cannot record a tap on David''s alert');
select is(app.clean_summary(), null, 'a stranger gets no Clean screen: no streak, cravings or why line (it was signed-in-gated)');
select is(app.today_summary(), null, 'a stranger gets no Today');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.clean_summary() ->> 'why_line', 'Remember your potential. God''s watching.', 'the owner gets the Clean screen');
select is(app.clean_summary() -> 'quit' ->> 'source', 'default', 'with no quit line the Clean screen reads the default quit date from the helper');
reset role;
set local role anon;
select throws_ok($$select app.clean_summary()$$, '42501', null, 'the public key cannot call the Clean screen');
select throws_ok($$select app.clean_summary(null, now())$$, '42501', null, 'nor with a clock');
reset role;

-- No owner recorded means nobody is the owner: a lost setting opens nothing (the known-bad fixture).
delete from ops.setting where key = 'owner_user_id';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.today_summary(), null, 'with no owner recorded Today is null, even for a signed-in user');
select is(app.clean_summary(), null, 'and the Clean screen');
select is(app.setup_status(), null, 'and Setup');
select throws_ok($$select app.record('note.captured', '{"text":"x"}')$$, '42501', null, 'and nothing can be written through the app');
reset role;
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');

-- One Clean screen function, so the app's call is never ambiguous.
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'app' and p.proname = 'clean_summary'), 1::bigint, 'one app.clean_summary, with a clock that defaults to now');

-- Subscriptions are validated
select throws_ok($$insert into ops.push_subscription (user_id, endpoint, p256dh, auth)
                   values ('00000000-0000-0000-0000-00000000d0d0', 'http://insecure', repeat('k', 40), repeat('a', 16))$$,
                 '23514', null, 'a non-https push endpoint is refused');
select lives_ok($$insert into ops.push_subscription (user_id, endpoint, p256dh, auth)
                  values ('00000000-0000-0000-0000-00000000d0d0', 'https://push.example/x', repeat('k', 40), repeat('a', 16))$$,
                'a valid subscription is stored');

select * from finish();
rollback;
