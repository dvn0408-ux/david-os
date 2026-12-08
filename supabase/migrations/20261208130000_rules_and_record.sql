-- The quit-week path on the server. Brief sections 7 (the reply channel), 11
-- (rules are rows) and 14 (the app writes as the signed-in user).
--
--   nudge.rule        one row per rule: text, url, enabled, exempt from quiet hours
--   nudge.tick(now)   a pure function of the ledger and the nudge log that queues
--                     the alerts due at `now` and marks earlier ones acted on.
--                     Runs every minute from pg_cron through the `rules` function,
--                     which sends what is queued. Nothing time-critical depends on Claude.
--   app.record(...)   the signed-in user writes to the ledger (clean tap, craving
--                     resolved) through ledger.ingest, as the device named `app`,
--                     whose key nobody holds.
--   ledger.reply(id)  the reply the phone shows the moment a craving is logged.
--   app.clean_summary what the Clean screen shows.
--   ops.setting       non-secret per-environment values (the functions URL).

create extension if not exists pg_net;

-- ---------------------------------------------------------------------------
-- Settings. functions_url is set after the first deploy, per environment:
--   insert into ops.setting (key, value) values ('functions_url', 'https://<ref>.supabase.co/functions/v1')
-- Nothing secret goes here.
create table ops.setting (
  key         text primary key check (key ~ '^[a-z_]{1,40}$'),
  value       text not null check (length(value) <= 500),
  updated_at  timestamptz not null default now()
);
comment on table ops.setting is 'Non-secret per-environment values. functions_url: base URL of this project''s edge functions, used by the cron tick.';

-- ---------------------------------------------------------------------------
-- The app's own device. Its key is random and discarded: no one can post as
-- the app from outside. app.record() looks the hash up by name.
insert into ops.device (name, source, key_hash)
values ('app', 'app', encode(extensions.digest(extensions.gen_random_bytes(32), 'sha256'), 'hex'));

-- The signed-in user writes one event. Returns ledger.ingest's reply, so the
-- caller sees accepted, rejected and the new id. Every write is self-reported
-- unless the kind says otherwise. p_idem lets a retried tap count once.
create function app.record(p_kind text, p_payload jsonb default '{}'::jsonb,
                           p_occurred_at timestamptz default now(), p_idem text default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_hash   text;
  v_body   jsonb;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  select key_hash into v_hash from ops.device where name = 'app' and source = 'app' and revoked_at is null;
  if v_hash is null then
    raise exception 'the app device is missing';
  end if;
  v_body := jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
    'kind', p_kind,
    'occurred_at', to_char(coalesce(p_occurred_at, now()) at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
    'payload', coalesce(p_payload, '{}'::jsonb),
    'idem', coalesce(p_idem, gen_random_uuid()::text))));
  return ledger.ingest(v_hash, v_body);
end
$$;
revoke all on function app.record(text, jsonb, timestamptz, text) from public, anon;
grant execute on function app.record(text, jsonb, timestamptz, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Rules are rows.
-- Rule keys follow the brief: N1, N6. The nudge log's check learns the same alphabet.
alter table nudge.sent drop constraint sent_rule_key_check;
alter table nudge.sent add constraint sent_rule_key_check check (rule_key ~ '^[A-Za-z0-9_.-]{1,60}$');

create table nudge.rule (
  key           text primary key check (key ~ '^[A-Za-z0-9_.-]{1,60}$'),
  title         text not null check (length(title) <= 120),
  body          text not null check (length(body) <= 500),
  url           text not null default '/' check (url ~ '^/' and length(url) <= 300),
  enabled       boolean not null default true,
  exempt_quiet  boolean not null default false,
  acted_on_if   text,
  note          text
);
comment on table nudge.rule is 'One row per nudge rule. nudge.tick() decides when each fires; the text lives here.';

insert into nudge.rule (key, title, body, url, enabled, exempt_quiet, acted_on_if, note) values
  ('canary', 'David OS is connected', 'This alert came through the real path. Tap it to open Today.', '/setup',
   true, true, null, 'Sent by hand from Setup'),
  ('N1', 'Dock the phone', '10:15. Dock the phone. Tomorrow''s first 30 minutes are decided now.', '/',
   true, true, 'Charger connects within 20 minutes',
   'At 10:15pm, and again at 10:45pm, while the phone is not on the charger. No charger event since 9pm counts as not docked.'),
  ('N6', 'Did it pass?', '10 minutes up. Did it pass?', '/clean',
   true, true, 'Resolved in the app', 'Ten minutes after a craving is logged, unless it was resolved first');

-- The nudge log learns what each alert was about, so a rule fires once per
-- cause: once per craving (N6), once per slot per night (N1).
alter table nudge.sent
  add column about_event_id uuid references ledger.event(id),
  add column slot           text check (length(slot) <= 40),
  add column attempted_at   timestamptz,
  add constraint nudge_sent_rule_fkey foreign key (rule_key) references nudge.rule(key);
comment on column nudge.sent.delivered is 'Null until the rules function has tried to send it; then true or false.';
comment on column nudge.sent.slot is 'For time-based rules: the day and time slot this alert is for, e.g. 2026-12-15 22:15.';

create unique index nudge_sent_once_per_event_idx on nudge.sent (rule_key, about_event_id, subscription_id)
  where about_event_id is not null;
create unique index nudge_sent_once_per_slot_idx on nudge.sent (rule_key, slot, subscription_id)
  where slot is not null;
create index nudge_sent_queued_idx on nudge.sent (sent_at) where attempted_at is null;

-- ---------------------------------------------------------------------------
-- The tick. Pure in the sense that matters: given the ledger, the nudge log
-- and a clock, it queues the same alerts every time. Returns what it did.
create function nudge.tick(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_local   timestamp := p_now at time zone 'Australia/Brisbane';
  v_time    time      := (p_now at time zone 'Australia/Brisbane')::time;
  v_day     date      := ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date;
  v_quiet   boolean   := (p_now at time zone 'Australia/Brisbane')::time >= time '22:45'
                      or (p_now at time zone 'Australia/Brisbane')::time <  time '07:30';
  v_rule    nudge.rule;
  v_slot    text;
  v_last    text;
  v_n       integer;
  v_queued  integer := 0;
  v_acted   integer := 0;
begin
  -- N6: ten minutes after a craving is logged, if it has not been resolved.
  -- Cravings older than 40 minutes are left alone: after an outage the
  -- moment has passed and a late "did it pass?" is noise.
  select * into v_rule from nudge.rule where key = 'N6';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) then
    insert into nudge.sent (rule_key, title, body, url, subscription_id, about_event_id, sent_at)
    select 'N6', v_rule.title, v_rule.body, '/clean?craving=' || e.id::text, s.id, e.id, p_now
      from ledger.event e
      cross join ops.push_subscription s
     where e.kind = 'craving.logged'
       and e.occurred_at <= p_now - interval '10 minutes'
       and e.occurred_at >  p_now - interval '40 minutes'
       and s.revoked_at is null
       and not exists (select 1 from ledger.event r
                        where r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = e.id::text)
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'N6' and n.about_event_id = e.id and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
  end if;

  -- N1: 10:15pm and 10:45pm, while the phone is not on the charger. The
  -- latest charger event since 9pm decides; none seen is not a pass.
  select * into v_rule from nudge.rule where key = 'N1';
  v_slot := case when v_time >= time '22:15' and v_time < time '22:20' then '22:15'
                 when v_time >= time '22:45' and v_time < time '22:50' then '22:45' end;
  if found and v_rule.enabled and v_slot is not null then
    select e.kind into v_last
      from ledger.event e
     where e.kind in ('charger.connected', 'charger.disconnected')
       and e.occurred_at >= (v_day::timestamp + time '21:00') at time zone 'Australia/Brisbane'
       and e.occurred_at <= p_now
     order by e.occurred_at desc, e.received_at desc
     limit 1;
    if coalesce(v_last, 'none') <> 'charger.connected' then
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
      select 'N1', v_rule.title,
             case v_slot when '22:15' then v_rule.body
                         else '10:45. Still off the charger. Dock it and leave the room.' end,
             v_rule.url, s.id, v_day::text || ' ' || v_slot, p_now
        from ops.push_subscription s
       where s.revoked_at is null
         and not exists (select 1 from nudge.sent n
                          where n.rule_key = 'N1' and n.slot = v_day::text || ' ' || v_slot and n.subscription_id = s.id);
      get diagnostics v_n = row_count;
      v_queued := v_queued + v_n;
    end if;
  end if;

  -- Acted on. N6: the craving was resolved. N1: the charger connected within 20 minutes.
  update nudge.sent n
     set acted_at = r.occurred_at
    from ledger.event r
   where n.rule_key = 'N6' and n.acted_at is null and n.about_event_id is not null
     and r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = n.about_event_id::text;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  update nudge.sent n
     set acted_at = (select min(c.occurred_at) from ledger.event c
                      where c.kind = 'charger.connected'
                        and c.occurred_at > n.sent_at and c.occurred_at <= n.sent_at + interval '20 minutes')
   where n.rule_key = 'N1' and n.acted_at is null
     and exists (select 1 from ledger.event c
                  where c.kind = 'charger.connected'
                    and c.occurred_at > n.sent_at and c.occurred_at <= n.sent_at + interval '20 minutes');
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  return jsonb_build_object('at', p_now, 'local', v_local, 'quiet', v_quiet, 'queued', v_queued, 'acted', v_acted);
end
$$;
revoke all on function nudge.tick(timestamptz) from public, anon, authenticated;

-- The cron tick calls the rules function, which runs nudge.tick() and sends
-- what is queued. With no functions_url set (a local database) it does nothing.
create function ops.call_rules() returns void
language plpgsql volatile
set search_path = ''
as $$
declare
  v_url text;
begin
  select value into v_url from ops.setting where key = 'functions_url';
  if v_url is null then
    return;
  end if;
  perform net.http_post(
    url := v_url || '/rules',
    body := '{"source":"cron"}'::jsonb,
    headers := '{"content-type":"application/json"}'::jsonb,
    timeout_milliseconds := 8000);
end
$$;
revoke all on function ops.call_rules() from public, anon, authenticated;

select cron.schedule('rules-every-minute', '* * * * *', $$select ops.call_rules()$$);

-- ---------------------------------------------------------------------------
-- The reply channel for a craving: his why line, the replacements for the
-- need, and his record. Null unless the event is a craving under 60 seconds
-- old, so a queue flushed later gets numbers from the app, not a stale card.
create function ledger.reply(p_event_id uuid, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with e as (
    select * from ledger.event where id = p_event_id
  ),
  record as (
    select count(*) filter (where (r.payload ->> 'passed')::boolean) as passed,
           count(*) as resolved
      from ledger.event r
      join ledger.event c on c.id::text = r.payload ->> 'craving_id' and c.kind = 'craving.logged'
     where r.kind = 'craving.resolved' and c.id <> p_event_id
  )
  select case
    when e.kind = 'craving.logged' and e.occurred_at > p_now - interval '60 seconds' then
      jsonb_build_object(
        'title', 'Remember your potential.',
        'body',
          case e.payload ->> 'need'
            when 'calm'        then 'Calm: a walk, music, a shower, two minutes of slow breathing.'
            when 'escape'      then 'Escape: a book, a podcast walk, a project you care about, time with Ellie.'
            when 'stimulation' then 'Stimulation: the gym, a hard problem, a sales call, build something.'
            when 'bored'       then 'Bored: the next-thing list. Pick one and start it.'
            when 'reward'      then 'Reward: the reward ladder, not a substance.'
            else 'Ten minutes. Do one replacement.'
          end
          || ' ' ||
          case when (select resolved from record) = 0 then 'This is the first one. Ten minutes.'
               else format('%s of %s passed. Ten minutes.', (select passed from record), (select resolved from record)) end,
        'open', '/clean')
    else null end
  from e
$$;
revoke all on function ledger.reply(uuid, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The Clean screen. Day count, today's clean marks, today's cravings and the
-- craving an alert points at. Null without a signed-in user.
create function app.clean_summary(p_craving uuid default null) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with today as (
    select ((now() at time zone 'Australia/Brisbane') - interval '4 hours')::date as day_key
  ),
  -- The latest mark per substance per day decides that day.
  marks as (
    select distinct on (day_key, payload ->> 'substance')
           day_key, payload ->> 'substance' as substance, (payload ->> 'clean')::boolean as clean, occurred_at
      from ledger.event
     where kind = 'clean.status'
     order by day_key, payload ->> 'substance', occurred_at desc, received_at desc
  ),
  clean_days as (
    select day_key from marks group by day_key
    having bool_and(clean) and count(distinct substance) = 2
  ),
  -- Consecutive clean days ending today, or yesterday if today is not yet marked.
  -- A day with no mark, or one substance unmarked, ends the run: unmeasured is not a pass.
  anchor as (
    select max(day_key) as d from clean_days
     where day_key in ((select day_key from today), (select day_key from today) - 1)
  ),
  streak as (
    with recursive run as (
      select d as day_key from anchor where d is not null
      union all
      select r.day_key - 1 from run r
       where exists (select 1 from clean_days c where c.day_key = r.day_key - 1)
    )
    select count(*) as days from run
  ),
  cravings as (
    select c.id, c.occurred_at, c.day_key, c.payload ->> 'need' as need, (c.payload ->> 'intensity')::int as intensity,
           r.id as resolved_id, (r.payload ->> 'passed')::boolean as passed, r.payload ->> 'replacement' as replacement,
           r.occurred_at as resolved_at
      from ledger.event c
      left join lateral (select * from ledger.event r
                          where r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = c.id::text
                          order by r.occurred_at desc limit 1) r on true
     where c.kind = 'craving.logged'
  )
  select case when auth.uid() is null then null else jsonb_build_object(
    'day_key', (select day_key from today),
    'quit_date', '2026-12-15',
    'days_to_quit', greatest(0, date '2026-12-15' - (select day_key from today)),
    'why_line', 'Remember your potential.',
    'days_clean', coalesce((select days from streak), 0),
    'today', (select jsonb_build_object(
                'weed', (select clean from marks where day_key = (select day_key from today) and substance = 'weed'),
                'vape', (select clean from marks where day_key = (select day_key from today) and substance = 'vape'))),
    'cravings_today', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', id, 'occurred_at', occurred_at, 'need', need, 'intensity', intensity,
                         'passed', passed, 'replacement', replacement) order by occurred_at desc), '[]'::jsonb)
                       from cravings where day_key = (select day_key from today)),
    'record', (select jsonb_build_object(
                 'logged', count(*),
                 'resolved', count(*) filter (where resolved_id is not null),
                 'passed', count(*) filter (where passed)) from cravings),
    'craving', (select jsonb_build_object(
                  'id', id, 'occurred_at', occurred_at, 'need', need, 'intensity', intensity,
                  'passed', passed, 'replacement', replacement, 'resolved_at', resolved_at)
                from cravings where id = p_craving)
  ) end
$$;
revoke all on function app.clean_summary(uuid) from public, anon;
grant execute on function app.clean_summary(uuid) to authenticated;

-- Today learns about the open craving, so the Now card can lead with it.
create or replace function app.today_summary() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with today as (
    select ((now() at time zone 'Australia/Brisbane') - interval '4 hours')::date as day_key
  ),
  real_events as (
    select * from ledger.event where kind <> 'test.ping'
  ),
  open_craving as (
    select c.id, c.occurred_at, c.payload ->> 'need' as need
      from ledger.event c
     where c.kind = 'craving.logged'
       and c.occurred_at > now() - interval '3 hours'
       and not exists (select 1 from ledger.event r
                        where r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = c.id::text)
     order by c.occurred_at desc limit 1
  )
  select case when auth.uid() is null then null else jsonb_build_object(
    'day_key', (select day_key from today),
    'events_today', (select count(*) from real_events where day_key = (select day_key from today)),
    'last_event_at', (select max(occurred_at) from real_events),
    'last_kind', (select kind from real_events order by occurred_at desc, received_at desc, id desc limit 1),
    'days_on_system', (select count(distinct day_key) from real_events),
    'open_craving', (select jsonb_build_object('id', id, 'occurred_at', occurred_at, 'need', need) from open_craving),
    'cravings_today', (select count(*) from real_events where kind = 'craving.logged' and day_key = (select day_key from today))
  ) end
$$;
