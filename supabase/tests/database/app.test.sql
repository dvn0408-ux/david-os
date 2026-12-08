-- The app schema and push tables. Brief sections 7, 11 and 14.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(10);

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

select is(app.today_summary(), null, 'without a signed-in user the summary is null');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.today_summary() -> 'events_today', '2'::jsonb, 'events today excludes test pings');
select is(app.today_summary() -> 'days_on_system', '1'::jsonb, 'days on the system counts distinct days with real events');
select is(app.today_summary() ->> 'last_kind', 'heartbeat', 'the last real event is named');
select throws_ok($$select count(*) from ledger.event$$, '42501', null, 'a signed-in user cannot read the ledger directly');
select throws_ok($$select count(*) from ops.push_subscription$$, '42501', null, 'a signed-in user cannot read push subscriptions directly');
select throws_ok($$select count(*) from nudge.sent$$, '42501', null, 'a signed-in user cannot read the nudge log directly');
reset role;

set local role anon;
select throws_ok($$select app.today_summary()$$, '42501', null, 'the public key cannot call the summary');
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
