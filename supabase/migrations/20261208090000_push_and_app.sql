-- Push subscriptions, the nudge log, and the schema the app reads through the
-- Data API as the signed-in user. Brief sections 7, 11 and 14.

create schema if not exists nudge;
create schema if not exists app;
revoke all on schema nudge from public, anon, authenticated;

-- One row per browser or installed app that may receive alerts.
create table ops.push_subscription (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users(id) on delete cascade,
  endpoint     text not null unique check (endpoint ~ '^https://' and length(endpoint) <= 2000),
  p256dh       text not null check (length(p256dh) between 20 and 200),
  auth         text not null check (length(auth) between 10 and 100),
  ua           text check (length(ua) <= 300),
  installed    boolean,
  created_at   timestamptz not null default now(),
  last_ok_at   timestamptz,
  failed_at    timestamptz,
  revoked_at   timestamptz
);
alter table ops.push_subscription enable row level security;

-- Every alert sent: served, delivered, opened, acted on. Law: rules are rows.
create table nudge.sent (
  id               uuid primary key default gen_random_uuid(),
  rule_key         text not null check (rule_key ~ '^[a-z0-9_.-]{1,60}$'),
  title            text not null check (length(title) <= 120),
  body             text not null check (length(body) <= 500),
  url              text not null default '/' check (url ~ '^/' and length(url) <= 300),
  sent_at          timestamptz not null default now(),
  subscription_id  uuid references ops.push_subscription(id) on delete set null,
  delivered        boolean,
  opened_at        timestamptz,
  acted_at         timestamptz
);
create index nudge_sent_time_idx on nudge.sent (sent_at);
alter table nudge.sent enable row level security;
revoke all on all tables in schema nudge, ops from public, anon, authenticated;

-- The app reads through functions in the app schema, as the signed-in user.
-- Signups are closed once David's user exists, so the signed-in user is David.
grant usage on schema app to authenticated;

create function app.today_summary() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with today as (
    select ((now() at time zone 'Australia/Brisbane') - interval '4 hours')::date as day_key
  ),
  real_events as (
    select * from ledger.event where kind <> 'test.ping'
  )
  select case when auth.uid() is null then null else jsonb_build_object(
    'day_key', (select day_key from today),
    'events_today', (select count(*) from real_events where day_key = (select day_key from today)),
    'last_event_at', (select max(occurred_at) from real_events),
    'last_kind', (select kind from real_events order by occurred_at desc, received_at desc, id desc limit 1),
    'days_on_system', (select count(distinct day_key) from real_events)
  ) end
$$;
revoke all on function app.today_summary() from public, anon;
grant execute on function app.today_summary() to authenticated;
