-- Fixes from the 8 December hostile review of the quit-week path.
--
--   The clean streak ends on a slip the same day (law 8: clean is strict).
--   Clean marks count for the day they name (payload.date), not the day they
--   were tapped, so a mark at 1am lands on the evening before.
--   N1 reads the latest charger event of the last 24 hours, not since 9pm:
--   a phone docked at 8:30pm is docked.
--   Alerts go only to the owner's devices (ops.setting owner_user_id); an
--   unset owner sends nothing.
--   The tick records when it last ran (ops.setting rules_last_tick) and
--   ops.call_rules() fails loudly when functions_url is missing, so a dead
--   cron shows in cron.job_run_details and on Setup.
--   ledger.reply's record counts cravings by their latest resolution, as the
--   Clean screen does.
--   Row-level security on ops.setting and nudge.rule, like every table.
--   app.today_summary takes a clock, so its checks can pin a day.

alter table ops.setting enable row level security;
alter table nudge.rule enable row level security;
revoke all on all tables in schema nudge, ops from public, anon, authenticated;

-- ---------------------------------------------------------------------------
create or replace function nudge.tick(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_local   timestamp := p_now at time zone 'Australia/Brisbane';
  v_time    time      := (p_now at time zone 'Australia/Brisbane')::time;
  v_day     date      := ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date;
  v_quiet   boolean   := (p_now at time zone 'Australia/Brisbane')::time >= time '22:45'
                      or (p_now at time zone 'Australia/Brisbane')::time <  time '07:30';
  v_owner   uuid      := (select value::uuid from ops.setting where key = 'owner_user_id');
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
       and s.user_id = v_owner
       and not exists (select 1 from ledger.event r
                        where r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = e.id::text)
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'N6' and n.about_event_id = e.id and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
  end if;

  -- N1: 10:15pm and 10:45pm, while the phone is not on the charger. The
  -- latest charger event of the last 24 hours decides; none seen is not a pass.
  select * into v_rule from nudge.rule where key = 'N1';
  v_slot := case when v_time >= time '22:15' and v_time < time '22:20' then '22:15'
                 when v_time >= time '22:45' and v_time < time '22:50' then '22:45' end;
  if found and v_rule.enabled and v_slot is not null then
    select e.kind into v_last
      from ledger.event e
     where e.kind in ('charger.connected', 'charger.disconnected')
       and e.occurred_at >  p_now - interval '24 hours'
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
         and s.user_id = v_owner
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

  -- Alerts not sent within 20 minutes of being queued are retired, never sent late.
  update nudge.sent
     set attempted_at = p_now, delivered = false
   where attempted_at is null and sent_at <= p_now - interval '20 minutes';

  insert into ops.setting (key, value) values ('rules_last_tick', p_now::text)
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return jsonb_build_object('at', p_now, 'local', v_local, 'quiet', v_quiet, 'queued', v_queued, 'acted', v_acted,
                            'owner_set', v_owner is not null);
end
$$;
revoke all on function nudge.tick(timestamptz) from public, anon, authenticated;

update nudge.rule
   set note = 'At 10:15pm, and again at 10:45pm, while the phone is not on the charger. The latest charger event of the last 24 hours decides; none seen counts as not docked.'
 where key = 'N1';

-- A missing functions_url now fails the cron run, which cron.job_run_details records.
create or replace function ops.call_rules() returns void
language plpgsql volatile
set search_path = ''
as $$
declare
  v_url text;
begin
  select value into v_url from ops.setting where key = 'functions_url';
  if v_url is null then
    raise exception 'functions_url is not set in ops.setting';
  end if;
  perform net.http_post(
    url := v_url || '/rules',
    body := '{"source":"cron"}'::jsonb,
    headers := '{"content-type":"application/json"}'::jsonb,
    timeout_milliseconds := 8000);
end
$$;
revoke all on function ops.call_rules() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The reply's record: one verdict per craving, the latest.
create or replace function ledger.reply(p_event_id uuid, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with e as (
    select * from ledger.event where id = p_event_id
  ),
  verdicts as (
    select distinct on (r.payload ->> 'craving_id')
           (r.payload ->> 'passed')::boolean as passed
      from ledger.event r
      join ledger.event c on c.id::text = r.payload ->> 'craving_id' and c.kind = 'craving.logged'
     where r.kind = 'craving.resolved' and c.id <> p_event_id
     order by r.payload ->> 'craving_id', r.occurred_at desc, r.received_at desc
  ),
  record as (
    select count(*) filter (where passed) as passed, count(*) as resolved from verdicts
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
-- The Clean screen. A mark counts for the day it names; a slip today ends the
-- run today, not at 4am.
create or replace function app.clean_summary(p_craving uuid default null) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with today as (
    select ((now() at time zone 'Australia/Brisbane') - interval '4 hours')::date as day_key
  ),
  -- The latest mark per substance per day decides that day. The day is the
  -- one the mark names, else the day it was made.
  marks as (
    select distinct on (mark_day, substance) mark_day as day_key, substance, clean, occurred_at
      from (select coalesce((payload ->> 'date')::date, day_key) as mark_day,
                   payload ->> 'substance' as substance,
                   (payload ->> 'clean')::boolean as clean,
                   occurred_at, received_at
              from ledger.event
             where kind = 'clean.status') m
     order by mark_day, substance, occurred_at desc, received_at desc
  ),
  clean_days as (
    select day_key from marks group by day_key
    having bool_and(clean) and count(distinct substance) = 2
  ),
  -- Consecutive clean days ending today, or yesterday if today is not yet
  -- marked and carries no slip. A day with no mark, or one substance
  -- unmarked, ends the run: unmeasured is not a pass.
  anchor as (
    select max(day_key) as d from clean_days
     where day_key = (select day_key from today)
        or (day_key = (select day_key from today) - 1
            and not exists (select 1 from marks where day_key = (select day_key from today) and not clean))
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
                          order by r.occurred_at desc, r.received_at desc limit 1) r on true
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

-- Today takes a clock, so a check can pin the day. The app calls it with none.
drop function app.today_summary();
create function app.today_summary(p_now timestamptz default now()) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with today as (
    select ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date as day_key
  ),
  real_events as (
    select * from ledger.event where kind <> 'test.ping'
  ),
  open_craving as (
    select c.id, c.occurred_at, c.payload ->> 'need' as need
      from ledger.event c
     where c.kind = 'craving.logged'
       and c.occurred_at > p_now - interval '3 hours'
       and c.occurred_at <= p_now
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
revoke all on function app.today_summary(timestamptz) from public, anon;
grant execute on function app.today_summary(timestamptz) to authenticated;

-- Setup learns when the rules tick last ran, so a dead cron shows red.
create or replace function app.setup_status() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with dev as (
    select d.id, d.name, d.source, d.created_at,
           (select max(e.received_at) from ledger.event e where e.device_id = d.id) as last_seen_at,
           (select max(e.occurred_at) from ledger.event e where e.device_id = d.id and e.kind = 'heartbeat') as last_heartbeat_at,
           (select count(*) from ledger.event e where e.device_id = d.id and e.kind <> 'test.ping') as events,
           (select count(*) from ledger.event e where e.device_id = d.id and e.kind = 'test.ping') as pings
      from ops.device d
     where d.revoked_at is null
  ),
  phone as (
    select * from dev where source = 'iphone' order by created_at desc limit 1
  ),
  push as (
    select (select count(*) from ops.push_subscription s where s.user_id = auth.uid() and s.revoked_at is null) as subscriptions,
           (select max(n.sent_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid()) as last_sent_at,
           (select n.delivered from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid() order by n.sent_at desc limit 1) as last_delivered,
           (select max(n.opened_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid()) as last_opened_at
  )
  select case when auth.uid() is null then null else jsonb_build_object(
    'phone', (select jsonb_build_object(
                'name', name, 'made_at', created_at, 'last_seen_at', last_seen_at,
                'last_heartbeat_at', last_heartbeat_at, 'events', events, 'pings', pings)
              from phone),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object(
                  'name', name, 'source', source, 'made_at', created_at,
                  'last_seen_at', last_seen_at, 'events', events, 'pings', pings) order by created_at), '[]'::jsonb)
                from dev),
    'push', (select to_jsonb(push) from push),
    'rules_last_tick', (select value::timestamptz from ops.setting where key = 'rules_last_tick'),
    'owner_set', (select value::uuid = auth.uid() from ops.setting where key = 'owner_user_id')
  ) end
$$;
