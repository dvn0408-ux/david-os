-- The ledger: append-only events, the kind registry, devices, raw bodies and rejects.
-- Brief sections 5.1, 6 and 7.

create extension if not exists pgcrypto with schema extensions;
create extension if not exists pg_jsonschema with schema extensions;
create extension if not exists pg_cron;

create schema if not exists ledger;
create schema if not exists ops;

revoke all on schema ledger, ops from public, anon, authenticated;

-- Devices. Each holds the SHA-256 of a random 256-bit write key. The key itself
-- is shown once to David and stored nowhere else.
create table ops.device (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (name ~ '^[a-z0-9][a-z0-9-]{1,40}$'),
  source      text not null check (source in ('iphone','app','pocketsmith','trading','claude','mac')),
  key_hash    text not null unique check (key_hash ~ '^[0-9a-f]{64}$'),
  created_at  timestamptz not null default now(),
  revoked_at  timestamptz
);
comment on table ops.device is 'Writers to the ledger. key_hash is sha256 of the device key. Revoke by setting revoked_at.';
-- A name may be reused once its earlier key is revoked, so a replaced phone keeps its name.
create unique index device_active_name_idx on ops.device (name) where revoked_at is null;

-- The registry: one row per kind. Ingest rejects any kind not listed here.
create table ledger.event_kind (
  kind            text primary key check (kind ~ '^[a-z]+(\.[a-z_]+)?$'),
  area            text not null,
  default_tier    text check (default_tier in ('measured','derived','self_reported','estimated')),
  sources         text[] not null,
  payload_schema  jsonb not null,
  expected_gap    interval,
  note            text
);
comment on column ledger.event_kind.default_tier is 'Null means the sender must state the tier on each event.';
comment on column ledger.event_kind.expected_gap is 'Longest normal silence between events of this kind. Feeds the feed-health view.';

create table ledger.event (
  id           uuid primary key default gen_random_uuid(),
  kind         text not null references ledger.event_kind(kind),
  occurred_at  timestamptz not null,
  received_at  timestamptz not null default now(),
  tz           text not null default 'Australia/Brisbane',
  utc_offset   interval not null,
  day_key      date not null,
  source       text not null,
  device_id    uuid references ops.device(id),
  tier         text not null check (tier in ('measured','derived','self_reported','estimated')),
  payload      jsonb not null default '{}' check (jsonb_typeof(payload) = 'object'),
  idem         text not null check (length(idem) between 1 and 200),
  supersedes   uuid references ledger.event(id),
  integrity    text check (integrity in ('future_stamped')),
  unique (source, idem)
);
comment on column ledger.event.occurred_at is 'World clock: when it happened.';
comment on column ledger.event.received_at is 'Seen clock: when the server stored it.';
comment on column ledger.event.day_key is 'Local date of (occurred_at - 4 hours), using the offset the event carried. A day runs 4am to 4am.';

create index event_day_key_idx on ledger.event (day_key);
create index event_kind_time_idx on ledger.event (kind, occurred_at);
create index event_supersedes_idx on ledger.event (supersedes) where supersedes is not null;

-- Append-only, for every role. A correction is a new event with supersedes set.
create function ledger.forbid_change() returns trigger
language plpgsql as $$
begin
  raise exception 'ledger.event is append-only: % is not allowed. Write a new event that supersedes the old one.', tg_op
    using errcode = 'P0001';
end
$$;

create trigger event_no_update_delete
  before update or delete on ledger.event
  for each row execute function ledger.forbid_change();

create trigger event_no_truncate
  before truncate on ledger.event
  for each statement execute function ledger.forbid_change();

-- Raw request bodies, kept 90 days, so a parsing mistake can be replayed.
create table ledger.raw_ingest (
  id           bigint generated always as identity primary key,
  device_id    uuid references ops.device(id),
  received_at  timestamptz not null default now(),
  body         jsonb not null,
  result       jsonb
);

create table ops.ingest_error (
  id           bigint generated always as identity primary key,
  raw_id       bigint references ledger.raw_ingest(id) on delete set null,
  device_id    uuid references ops.device(id),
  received_at  timestamptz not null default now(),
  item_index   integer,
  reason       text not null,
  item         jsonb
);
create index ingest_error_time_idx on ops.ingest_error (received_at);

-- Nothing here is reachable through the public API. Functions use the owner role.
alter table ops.device        enable row level security;
alter table ledger.event_kind enable row level security;
alter table ledger.event      enable row level security;
alter table ledger.raw_ingest enable row level security;
alter table ops.ingest_error  enable row level security;

revoke all on all tables in schema ledger, ops from public, anon, authenticated;
revoke update, delete, truncate on ledger.event from service_role;

-- Ingest: authenticate the device, keep the raw body, then store each event
-- independently. One bad event never blocks the others. Brief section 7.
-- The reply's "settled" lists every idem the ledger now holds, accepted or
-- duplicate, so the phone removes only those lines from its queue.
create function ledger.ingest(p_key_hash text, p_body jsonb, p_received_at timestamptz default now())
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_device     ops.device;
  v_raw_id     bigint;
  v_events     jsonb;
  v_item       jsonb;
  v_index      integer;
  v_kind       ledger.event_kind;
  v_kind_name  text;
  v_when_text  text;
  v_when       timestamptz;
  v_offset     interval;
  v_offset_txt text;
  v_payload    jsonb;
  v_tier       text;
  v_idem       text;
  v_tz         text;
  v_supersedes uuid;
  v_id         uuid;
  v_accepted   integer := 0;
  v_duplicates integer := 0;
  v_rejected   jsonb := '[]'::jsonb;
  v_ids        jsonb := '[]'::jsonb;
  v_settled    jsonb := '[]'::jsonb;
  v_reason     text;
  v_result     jsonb;
begin
  select * into v_device
    from ops.device
   where key_hash = p_key_hash and revoked_at is null;
  if not found then
    insert into ops.ingest_error (reason, received_at) values ('unknown_or_revoked_key', p_received_at);
    return jsonb_build_object('error', 'unauthorized');
  end if;

  insert into ledger.raw_ingest (device_id, received_at, body)
       values (v_device.id, p_received_at, coalesce(p_body, 'null'::jsonb))
    returning id into v_raw_id;

  v_events := p_body -> 'events';
  if v_events is null or jsonb_typeof(v_events) <> 'array'
     or jsonb_array_length(v_events) = 0 or jsonb_array_length(v_events) > 500 then
    insert into ops.ingest_error (raw_id, device_id, received_at, reason)
         values (v_raw_id, v_device.id, p_received_at, 'body_must_have_1_to_500_events');
    v_result := jsonb_build_object('error', 'body_must_have_1_to_500_events');
    update ledger.raw_ingest set result = v_result where id = v_raw_id;
    return v_result;
  end if;

  for v_item, v_index in
    select value, ordinality - 1 from jsonb_array_elements(v_events) with ordinality
  loop
    v_reason := null;
    begin
      if jsonb_typeof(v_item) <> 'object' then
        v_reason := 'event_must_be_an_object';
      end if;

      -- Kind
      if v_reason is null then
        v_kind_name := v_item ->> 'kind';
        select * into v_kind from ledger.event_kind where kind = v_kind_name;
        if not found then
          v_reason := 'unknown_kind';
        elsif not (v_device.source = any (v_kind.sources)) then
          v_reason := 'source_not_allowed_for_kind';
        end if;
      end if;

      -- World clock: ISO 8601 with an explicit offset, so the day key is exact.
      if v_reason is null then
        v_when_text := v_item ->> 'occurred_at';
        if v_when_text is null
           or v_when_text !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,6})?)?(Z|[+-]\d{2}:\d{2})$' then
          v_reason := 'occurred_at_needs_iso_time_with_offset';
        else
          v_when := v_when_text::timestamptz;
          v_offset_txt := substring(v_when_text from '(Z|[+-]\d{2}:\d{2})$');
          -- A phone stamps its own local offset: use it, so travel days are right.
          -- A server stamps UTC ("Z"): the offset comes from the time zone below.
          v_offset := case when v_offset_txt = 'Z' then null
                           else (v_offset_txt || ':00')::interval end;
          if v_when < timestamptz '2000-01-01T00:00:00Z' then
            v_reason := 'occurred_at_implausible';
          end if;
        end if;
      end if;

      -- Payload
      if v_reason is null then
        v_payload := coalesce(v_item -> 'payload', '{}'::jsonb);
        if jsonb_typeof(v_payload) <> 'object' then
          v_reason := 'payload_must_be_an_object';
        elsif not extensions.jsonb_matches_schema(v_kind.payload_schema::json, v_payload) then
          v_reason := 'payload_does_not_match_schema';
        end if;
      end if;

      -- Tier: the registry decides. A sender may state it only where the registry leaves it open.
      if v_reason is null then
        if v_kind.default_tier is null then
          v_tier := v_item ->> 'tier';
          if v_tier is null or v_tier not in ('measured','derived','self_reported','estimated') then
            v_reason := 'tier_required_for_kind';
          end if;
        else
          v_tier := v_kind.default_tier;
          if v_item ? 'tier' and v_item ->> 'tier' <> v_tier then
            v_reason := 'tier_conflicts_with_registry';
          end if;
        end if;
      end if;

      -- Time zone name, optional
      if v_reason is null then
        v_tz := coalesce(v_item ->> 'tz', 'Australia/Brisbane');
        if not exists (select 1 from pg_catalog.pg_timezone_names where name = v_tz) then
          v_reason := 'unknown_time_zone';
        elsif v_offset is null then
          v_offset := (v_when at time zone v_tz) - (v_when at time zone 'UTC');
        end if;
      end if;

      -- Correction of an earlier event
      if v_reason is null and v_item ? 'supersedes' then
        if (v_item ->> 'supersedes') !~ '^[0-9a-fA-F-]{36}$' then
          v_reason := 'supersedes_must_be_an_event_id';
        else
          v_supersedes := (v_item ->> 'supersedes')::uuid;
          if not exists (select 1 from ledger.event where id = v_supersedes) then
            v_reason := 'supersedes_not_found';
          end if;
        end if;
      else
        v_supersedes := null;
      end if;

      -- Idempotency key: the sender's, or a hash of device, kind, second and payload.
      if v_reason is null then
        v_idem := v_item ->> 'idem';
        if v_idem is not null and (length(v_idem) < 1 or length(v_idem) > 200) then
          v_reason := 'idem_must_be_1_to_200_chars';
        elsif v_idem is null then
          v_idem := encode(extensions.digest(
                      v_device.id::text || '|' || v_kind_name || '|' ||
                      to_char(v_when at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '|' ||
                      v_payload::text, 'sha256'), 'hex');
        end if;
      end if;

      if v_reason is null then
        insert into ledger.event
          (kind, occurred_at, received_at, tz, utc_offset, day_key, source, device_id,
           tier, payload, idem, supersedes, integrity)
        values
          (v_kind_name, v_when, p_received_at, v_tz, v_offset,
           ((v_when at time zone 'UTC') + v_offset - interval '4 hours')::date,
           v_device.source, v_device.id, v_tier, v_payload, v_idem, v_supersedes,
           case when v_when > p_received_at + interval '5 minutes' then 'future_stamped' end)
        on conflict (source, idem) do nothing
        returning id into v_id;

        if v_id is null then
          v_duplicates := v_duplicates + 1;
        else
          v_accepted := v_accepted + 1;
          v_ids := v_ids || to_jsonb(v_id::text);
        end if;
        -- Accepted or already held: either way the phone may drop it from its queue.
        v_settled := v_settled || to_jsonb(v_idem);
        v_id := null;
      end if;
    exception when others then
      v_reason := 'server_error_' || sqlstate;
    end;

    if v_reason is not null then
      v_rejected := v_rejected || jsonb_build_object('index', v_index, 'kind', v_item ->> 'kind', 'reason', v_reason);
      insert into ops.ingest_error (raw_id, device_id, received_at, item_index, reason, item)
           values (v_raw_id, v_device.id, p_received_at, v_index, v_reason, v_item);
    end if;
  end loop;

  v_result := jsonb_build_object(
    'accepted', v_accepted,
    'duplicates', v_duplicates,
    'rejected', v_rejected,
    'ids', v_ids,
    'settled', v_settled
  );
  update ledger.raw_ingest set result = v_result where id = v_raw_id;
  return v_result;
end
$$;

revoke all on function ledger.ingest(text, jsonb, timestamptz) from public, anon, authenticated;

-- Keep raw bodies for 90 days.
select cron.schedule(
  'raw-ingest-retention',
  '17 18 * * *',   -- 4:17am Brisbane
  $$delete from ledger.raw_ingest where received_at < now() - interval '90 days'$$
);
