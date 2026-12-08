-- The app schema and push tables. Brief sections 7, 11 and 14.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(22);

-- A signed-in user, as Supabase Auth would create one.
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-00000000d0d0', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'test@example.com', '', now(), now(), now());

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
reset role;

-- Subscriptions are validated
select throws_ok($$insert into ops.push_subscription (user_id, endpoint, p256dh, auth)
                   values ('00000000-0000-0000-0000-00000000d0d0', 'http://insecure', repeat('k', 40), repeat('a', 16))$$,
                 '23514', null, 'a non-https push endpoint is refused');
select lives_ok($$insert into ops.push_subscription (user_id, endpoint, p256dh, auth)
                  values ('00000000-0000-0000-0000-00000000d0d0', 'https://push.example/x', repeat('k', 40), repeat('a', 16))$$,
                'a valid subscription is stored');

select * from finish();
rollback;
