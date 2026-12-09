-- Ledger and ingest: the rules in brief sections 2, 5.1 and 7.
-- Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(52);

insert into ops.device (id, name, source, key_hash, revoked_at) values
  ('00000000-0000-0000-0000-000000000001', 'test-iphone',  'iphone', repeat('a', 64), null),
  ('00000000-0000-0000-0000-000000000002', 'test-revoked', 'iphone', repeat('b', 64), now()),
  ('00000000-0000-0000-0000-000000000003', 'test-app',     'app',    repeat('c', 64), null);

-- Server clock for every call: 8am Brisbane, 16 December 2026.
create function pg_temp.phone(body jsonb) returns jsonb language sql as $$
  select ledger.ingest(repeat('a', 64), body, timestamptz '2026-12-16T08:00:00+10:00') $$;
create function pg_temp.app(body jsonb) returns jsonb language sql as $$
  select ledger.ingest(repeat('c', 64), body, timestamptz '2026-12-16T08:00:00+10:00') $$;
create function pg_temp.one(kind text, at text, payload jsonb default '{}', extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('events', jsonb_build_array(
    jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload) || extra)) $$;
create function pg_temp.day_of(at text) returns date language sql as $$
  select day_key from ledger.event where occurred_at = at::timestamptz order by received_at desc limit 1 $$;

-- Authentication
select is(ledger.ingest(repeat('f', 64), pg_temp.one('heartbeat', '2026-12-16T07:00:00+10:00')),
          '{"error":"unauthorized"}'::jsonb, 'an unknown key is refused');
select is(ledger.ingest(repeat('b', 64), pg_temp.one('heartbeat', '2026-12-16T07:00:00+10:00')) ->> 'error',
          'unauthorized', 'a revoked key is refused');

-- Body shape
select is(pg_temp.phone('{"events":[]}') ->> 'error', 'body_must_have_1_to_500_events', 'an empty batch is refused');
select is(pg_temp.phone(jsonb_build_object('events', (
            select jsonb_agg(jsonb_build_object('kind', 'heartbeat',
                   'occurred_at', '2026-12-16T07:00:00+10:00', 'payload', jsonb_build_object('battery', i % 100)))
              from generate_series(1, 501) i))) ->> 'error',
          'body_must_have_1_to_500_events', 'a batch over 500 events is refused');

-- Accept, then deduplicate
select is(pg_temp.phone(pg_temp.one('alarm.stopped', '2026-12-16T07:31:04+10:00')) -> 'accepted',
          '1'::jsonb, 'a valid event is accepted');
select is(pg_temp.phone(pg_temp.one('alarm.stopped', '2026-12-16T07:31:04+10:00')) - 'settled',
          jsonb_build_object('accepted', 0, 'duplicates', 1, 'rejected', '[]'::jsonb, 'ids', '[]'::jsonb),
          'the same event sent again is a duplicate, not a second line');
select is((select count(*) from ledger.event where kind = 'alarm.stopped'), 1::bigint,
          'one line in the ledger after a retry');
select is((select tier from ledger.event where kind = 'alarm.stopped'), 'measured', 'tier comes from the registry');
select is((select source from ledger.event where kind = 'alarm.stopped'), 'iphone', 'source comes from the device');

-- A day runs 4am to 4am, in the offset the event carries
select pg_temp.phone(pg_temp.one('water.logged', '2026-12-16T00:30:00+10:00'));
select is(pg_temp.day_of('2026-12-16T00:30:00+10:00'), date '2026-12-15', '12:30am belongs to the evening before');
select pg_temp.phone(pg_temp.one('water.logged', '2026-12-16T03:59:59+10:00'));
select is(pg_temp.day_of('2026-12-16T03:59:59+10:00'), date '2026-12-15', '3:59:59am belongs to the day before');
select pg_temp.phone(pg_temp.one('water.logged', '2026-12-16T04:00:00+10:00'));
select is(pg_temp.day_of('2026-12-16T04:00:00+10:00'), date '2026-12-16', '4:00am starts the new day');
select pg_temp.phone(pg_temp.one('water.logged', '2026-12-16T02:00:00-03:30'));
select is(pg_temp.day_of('2026-12-16T02:00:00-03:30'), date '2026-12-15', 'a travel offset is used as carried');
select pg_temp.phone(pg_temp.one('water.logged', '2026-12-15T18:30:00Z'));
select is(pg_temp.day_of('2026-12-15T18:30:00Z'), date '2026-12-16', 'a UTC stamp is filed by Brisbane time');
select is((select utc_offset from ledger.event where occurred_at = '2026-12-15T18:30:00Z'), interval '10 hours',
          'the effective offset is stored for a UTC stamp');

-- Two clocks and future stamps
select pg_temp.phone(pg_temp.one('heartbeat', '2026-12-16T09:00:00+10:00', '{"battery":50}'));
select is((select integrity from ledger.event where occurred_at = '2026-12-16T09:00:00+10:00'), 'future_stamped',
          'more than 5 minutes ahead is flagged, not corrected');
select is((select occurred_at from ledger.event where occurred_at = '2026-12-16T09:00:00+10:00'),
          timestamptz '2026-12-16T09:00:00+10:00', 'a future stamp keeps its own time');
select pg_temp.phone(pg_temp.one('heartbeat', '2026-12-16T08:04:00+10:00', '{"battery":51}'));
select is((select integrity from ledger.event where occurred_at = '2026-12-16T08:04:00+10:00'), null,
          '4 minutes ahead is clock drift, not flagged');

-- Rejections, each recorded
select is(pg_temp.phone(pg_temp.one('mood.guessed', '2026-12-16T07:00:00+10:00')) -> 'rejected' -> 0 ->> 'reason',
          'unknown_kind', 'an unknown kind is rejected');
select ok(exists (select 1 from ops.ingest_error where reason = 'unknown_kind' and item ->> 'kind' = 'mood.guessed'),
          'the rejected event is kept in ingest_error');
select is(pg_temp.phone(pg_temp.one('craving.logged', '2026-12-16T07:00:00+10:00', '{"need":"calm","intensity":9}'))
          -> 'rejected' -> 0 ->> 'reason', 'payload_does_not_match_schema', 'a payload outside its schema is rejected');
select is(pg_temp.phone(pg_temp.one('heartbeat', '2026-12-16T07:00:00')) -> 'rejected' -> 0 ->> 'reason',
          'occurred_at_needs_iso_time_with_offset', 'a time without an offset is rejected');
select is(pg_temp.phone(pg_temp.one('heartbeat', '2026-02-30T07:00:00+10:00')) -> 'rejected' -> 0 ->> 'reason',
          'server_error_22008', 'an impossible date is rejected');
select is(pg_temp.phone(pg_temp.one('txn.synced', '2026-12-16T07:00:00+10:00', '{"pocketsmith_id":1}'))
          -> 'rejected' -> 0 ->> 'reason', 'source_not_allowed_for_kind', 'the phone cannot write bank-feed lines');
select is(pg_temp.phone(pg_temp.one('craving.logged', '2026-12-16T07:00:00+10:00', '{"need":"calm","intensity":3}',
                                    '{"tier":"measured"}')) -> 'rejected' -> 0 ->> 'reason',
          'tier_conflicts_with_registry', 'a sender cannot upgrade a self-report to measured');
select is(pg_temp.app(pg_temp.one('plan.block_done', '2026-12-16T07:00:00+10:00', '{"block_id":"gym"}'))
          -> 'rejected' -> 0 ->> 'reason', 'tier_required_for_kind', 'a mixed-tier kind needs its tier stated');
select is(pg_temp.app(pg_temp.one('plan.block_done', '2026-12-16T07:00:00+10:00', '{"block_id":"gym"}',
                                  '{"tier":"self_reported"}')) -> 'accepted',
          '1'::jsonb, 'a mixed-tier kind with its tier stated is accepted');
select is(pg_temp.phone(pg_temp.one('heartbeat', '2026-12-16T07:00:00+10:00', '{}', '{"tz":"Mars/Olympus"}'))
          -> 'rejected' -> 0 ->> 'reason', 'unknown_time_zone', 'an unknown time zone is rejected');
select is(pg_temp.phone('{"events":["not an object"]}') -> 'rejected' -> 0 ->> 'reason',
          'event_must_be_an_object', 'a non-object event is rejected');

-- One bad event never blocks the others
select is(pg_temp.phone(jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', 'note.captured', 'occurred_at', '2026-12-16T07:10:00+10:00', 'payload', '{"text":"x"}'::jsonb),
            jsonb_build_object('kind', 'nope', 'occurred_at', '2026-12-16T07:11:00+10:00')))) - 'ids' - 'settled',
          '{"accepted":1,"duplicates":0,"rejected":[{"index":1,"kind":"nope","reason":"unknown_kind"}]}'::jsonb,
          'a mixed batch keeps the good event and reports the bad one');

-- Sender idempotency keys
select is(pg_temp.phone(jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', 'water.logged', 'occurred_at', '2026-12-16T07:20:00+10:00', 'idem', 'q-1'),
            jsonb_build_object('kind', 'water.logged', 'occurred_at', '2026-12-16T07:20:05+10:00', 'idem', 'q-1'))))
          - 'ids' - 'rejected' - 'settled', '{"accepted":1,"duplicates":1}'::jsonb, 'a repeated sender key is a duplicate');
select is(pg_temp.phone(jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', 'water.logged', 'occurred_at', '2026-12-16T07:20:00+10:00', 'idem', 'q-1'),
            jsonb_build_object('kind', 'zzz', 'occurred_at', '2026-12-16T07:20:00+10:00', 'idem', 'q-2'))))
          -> 'settled', '["q-1"]'::jsonb, 'settled names the held lines only, so the queue keeps the rejected one');

-- Corrections supersede, never edit
select is(pg_temp.phone(pg_temp.one('alarm.stopped', '2026-12-16T07:32:00+10:00', '{}',
            jsonb_build_object('supersedes', (select id from ledger.event where kind = 'alarm.stopped' limit 1))))
          -> 'accepted', '1'::jsonb, 'a correction that supersedes an existing line is accepted');
select is(pg_temp.phone(pg_temp.one('alarm.stopped', '2026-12-16T07:33:00+10:00', '{}',
            '{"supersedes":"00000000-0000-0000-0000-00000000dead"}')) -> 'rejected' -> 0 ->> 'reason',
          'supersedes_not_found', 'a correction of a missing line is rejected');

select is(pg_temp.app(pg_temp.one('nrt.used', '2026-12-16T07:00:00+10:00', '{"form":"patch"}')) -> 'accepted',
          '1'::jsonb, 'nicotine replacement is its own kind, never a slip');

-- A note from the Lock Screen control is valid.
select is(pg_temp.phone(pg_temp.one('note.captured', '2026-12-16T07:12:00+10:00', '{"text":"y","via":"lock_screen"}')) -> 'accepted',
          '1'::jsonb, 'a note captured via the Lock Screen control is accepted');

-- A wrong bottle is undone by a correction line that names it.
select is(pg_temp.app(pg_temp.one('water.corrected', '2026-12-16T07:25:00+10:00',
            jsonb_build_object('bottles', -1, 'supersedes', (select id from ledger.event where idem = 'q-1')),
            jsonb_build_object('supersedes', (select id from ledger.event where idem = 'q-1')))) -> 'accepted',
          '1'::jsonb, 'a water correction from the app that names its line is accepted');
select is(pg_temp.app(pg_temp.one('water.corrected', '2026-12-16T07:26:00+10:00', '{"bottles":1,"supersedes":"00000000-0000-0000-0000-00000000dead"}'))
          -> 'rejected' -> 0 ->> 'reason', 'payload_does_not_match_schema', 'a correction adds no bottles: its count is negative');

-- A replaced phone keeps its name
select lives_ok($$insert into ops.device (name, source, key_hash) values ('test-revoked', 'iphone', repeat('d', 64))$$,
          'a revoked device name can be given a new key');

-- The raw body is kept
select ok((select count(*) from ledger.raw_ingest where result is not null) >= 20, 'raw bodies are kept with their result');

-- Append-only, for every role
select throws_ok($$update ledger.event set tier = 'estimated'$$, 'P0001', null, 'UPDATE on the ledger is refused');
select throws_ok($$delete from ledger.event$$, 'P0001', null, 'DELETE on the ledger is refused');
select throws_ok($$truncate ledger.event cascade$$, 'P0001', null, 'TRUNCATE on the ledger is refused');

set local role service_role;
select throws_ok($$update ledger.event set tier = 'estimated'$$, '42501', null, 'the service role cannot update the ledger');
reset role;

-- The triggers fire in every session mode. ENABLE ORIGIN triggers are skipped
-- when session_replication_role is replica (a restore or bulk-load tool); the
-- ledger's are ALWAYS (the known-bad fixture: before, this delete removed every line).
select is((select string_agg(tgenabled::text, ',' order by tgname) from pg_trigger
            where tgrelid = 'ledger.event'::regclass and not tgisinternal), 'A,A', 'both append-only triggers are ENABLE ALWAYS');
set local session_replication_role = replica;
select throws_ok($$delete from ledger.event$$, 'P0001', null, 'DELETE is refused in replica mode too');
select throws_ok($$update ledger.event set tier = 'estimated'$$, 'P0001', null, 'UPDATE is refused in replica mode too');
set local session_replication_role = origin;

-- Rejected items are kept 90 days, like the raw bodies they came from.
insert into ledger.raw_ingest (device_id, received_at, body) values
  ('00000000-0000-0000-0000-000000000001', now() - interval '91 days', '{"events":[]}');
insert into ops.ingest_error (device_id, received_at, reason, item) values
  ('00000000-0000-0000-0000-000000000001', now() - interval '91 days', 'test_old', '{"kind":"note.captured"}'),
  ('00000000-0000-0000-0000-000000000001', now() - interval '89 days', 'test_recent', '{"kind":"note.captured"}');
select is(ops.prune_ingest(), '{"raw_ingest": 1, "ingest_error": 1}'::jsonb, 'the retention run removes one old body and one old rejected item');
select is((select count(*) from ops.ingest_error where reason = 'test_old'), 0::bigint, 'a rejected item older than 90 days is gone');
select is((select count(*) from ops.ingest_error where reason = 'test_recent'), 1::bigint, 'one inside 90 days is kept');
select is((select command from cron.job where jobname = 'raw-ingest-retention'), 'select ops.prune_ingest()', 'the nightly retention job runs both deletes');

set local role anon;
select throws_ok($$select count(*) from ledger.event$$, '42501', null, 'the public key can read nothing');
reset role;

select * from finish();
rollback;
