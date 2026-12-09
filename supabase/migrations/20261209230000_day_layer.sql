-- The day layer (blueprint 5.2, Thu 10 to Sun 13; DECISIONS 9 Dec). Everything
-- here lands on the server and needs no change on the phone.
--
--   push_cap        at most 4 planned alerts a day (ops.setting push_cap), the
--                   literal 8 gone. Exempt (ops.setting push_exempt): the dock
--                   alerts N1 and N2, the craving follow-up N6, a watched
--                   purchase N9, going_out and the other night-out keys. A
--                   later, higher rung keeps its send: until each is sent,
--                   every capped alert leaves one send for the 9pm line, one
--                   for the afternoon window and one for the 11:00 reminder
--                   while last night is unanswered (DECISIONS 9 Dec, day-walk
--                   decision 1: the system reminds once). The other windows
--                   also leave one for a later window ranked above them.
--   held slots      an alert held by the 30 minutes after a craving keeps its
--                   slot open for 45 minutes (ops.setting held_slot_minutes)
--                   and goes the first minute the silence ends, once.
--   morning_card    9:00, the first block of today's plan and the night as
--                   measured. On Today, from the wake to noon, the first line
--                   asks last night first when it is unanswered. The push
--                   never asks it: the alarm asked and clean_ask reminds once.
--   night_plan      21:00 (ops.setting night_message_time): tonight's dock and
--                   tomorrow's plan in one line, nothing to tap. Not on a
--                   night out.
--   window_*        warnings before the lunch, afternoon, after-work and
--                   evening windows (nudge.window rows), quit days 1 to 14
--                   from the quit.started line, up to 4 a day inside the cap,
--                   never in quiet hours, each with the next block of today's
--                   plan and yesterday's craving in that window.
--   going_out       one alert before a planned night out (ops.setting
--                   outing_once: the dinner on Fri 11 Dec, start 19:45, the
--                   alert 18:45; changed in chat), with his line. A leave time
--                   only on a night at someone's place (blueprint B04).
--                   That night N1 is held to the outing's dock_by (23:30).
--   plan.day        a day's plan as a ledger line (Claude writes it with
--                   ops.record_plan_day, or the app); plan.day_default holds
--                   the default rows for Sat 12 and Sun 13 Dec. app._day_plan
--                   reads the line, else the default rows, else the weekly
--                   timetable, and app._blocks reads app._day_plan.
--   N13             the old 9pm "clean so far?" alert, switched off.
--   ledger.reply    the craving card carries the pack's NEEDS lines (phone/
--                   make.py); from 22:15 to 6:00 it says out of bed, lamp,
--                   book. The alarm reply and Today say the docked night is
--                   not sleep.
--   sleep           held out of any score for quit days 1 to 21
--                   (ops.setting sleep_out_of_score_days), counted from the
--                   quit.started line (app._sleep_score).
--
-- Re-created whole from their latest bodies, with the edits named above each:
--   app._blocks         from 20261209100000_screens.sql
--   app.today_summary   from 20261209220000_clean_model.sql
--   ledger.reply        from 20261209220000_clean_model.sql
--   nudge.tick          from 20261209220000_clean_model.sql
-- app._clean and app.clean_summary are not touched.

-- ---------------------------------------------------------------------------
-- Settings. Each is read through a safe reader: a bad value falls back to the
-- default, never an error that stops the tick.
insert into ops.setting (key, value) values
  ('push_cap', '4'),
  ('push_exempt', '["canary","N1","N2","N6","N9","going_out","out_tonight","taringa_dwell","chain","slip_evening"]'),
  ('day_layer_from', '2026-12-12'),
  ('night_message_time', '21:00'),
  ('window_days', '14'),
  ('window_max_per_day', '4'),
  ('held_slot_minutes', '45'),
  ('sleep_out_of_score_days', '21'),
  ('outing_once', '{"date":"2026-12-11","type":"dinner","starts_at":"19:45","alert_before_min":60,"leave_at":"22:30","dock_by":"23:30","line":"Nah, I''m good."}')
on conflict (key) do nothing;

create or replace function app._setting(p_key text) returns text
language sql stable
set search_path = ''
as $$ select value from ops.setting where key = p_key $$;
revoke all on function app._setting(text) from public, anon, authenticated;

create or replace function app._json(p text) returns jsonb
language plpgsql immutable
set search_path = ''
as $$
begin
  return p::jsonb;
exception when others then
  return null;
end
$$;
revoke all on function app._json(text) from public, anon, authenticated;

-- "HH:MM" to a time; anything else is null.
create or replace function app._time(p text) returns time
language plpgsql immutable
set search_path = ''
as $$
begin
  if p is null or p !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then return null; end if;
  return p::time;
end
$$;
revoke all on function app._time(text) from public, anon, authenticated;

create or replace function app._setting_int(p_key text, p_default integer) returns integer
language sql stable
set search_path = ''
as $$
  select coalesce((select case when value ~ '^[0-9]{1,4}$' then value::int end from ops.setting where key = p_key), p_default)
$$;
revoke all on function app._setting_int(text, integer) from public, anon, authenticated;

-- "9am", "8:30am", "10:15pm".
create or replace function app._clock(p time) returns text
language sql immutable
set search_path = ''
as $$
  select case when p is null then null else
    to_char(date '2000-01-01' + p, 'FMHH12')
    || case when extract(minute from p) = 0 then '' else to_char(date '2000-01-01' + p, ':MI') end
    || lower(to_char(date '2000-01-01' + p, 'am')) end
$$;
revoke all on function app._clock(time) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- A day's plan as a ledger line. The latest line for a date decides; a later
-- one supersedes it by being later (append-only). source: proposed (Claude's
-- default, written ahead), kept or changed (his word in chat or the app).
insert into ledger.event_kind (kind, area, default_tier, sources, payload_schema, expected_gap, note) values
('plan.day', 'plan', 'self_reported', '{app,claude}',
  '{"type":"object","required":["date","blocks"],
    "properties":{
      "date":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"},
      "source":{"enum":["proposed","kept","changed"]},
      "client":{"enum":["iphone","mac","other"]},
      "blocks":{"type":"array","minItems":1,"maxItems":30,
        "items":{"type":"object","required":["start","end","what","kind"],
          "properties":{
            "start":{"type":"string","pattern":"^([01]\\d|2[0-3]):[0-5]\\d$"},
            "end":{"type":"string","pattern":"^([01]\\d|2[0-3]):[0-5]\\d$"},
            "what":{"type":"string","minLength":1,"maxLength":120},
            "short":{"type":"string","minLength":1,"maxLength":40},
            "kind":{"enum":["work","learning","gym","walk","winddown","other"]},
            "minimum":{"type":"string","maxLength":120}}}}}}'::jsonb,
  null, 'A day''s plan. The latest line for its date decides; with none, the default rows for that date, else the weekly timetable')
on conflict (kind) do update set payload_schema = excluded.payload_schema, sources = excluded.sources, note = excluded.note,
                                 area = excluded.area, default_tier = excluded.default_tier;

-- The default plan for named dates: the peak weekend, Sat 12 and Sun 13 Dec
-- (blueprint B12). Wake 7:30 in the first two weeks (DECISIONS 9 Dec), the
-- sauna 8:30, the gym or a walk, learning blocks, the Ellie call, dock 10:15.
-- A show on Saturday only.
create table if not exists plan.day_default (
  day          date not null,
  start_local  time not null,
  end_local    time not null,
  title        text not null check (length(title) between 1 and 120),
  short        text not null check (length(short) between 1 and 40),
  kind         text not null check (kind in ('work','learning','gym','walk','winddown','other')),
  minimum      text check (length(minimum) <= 120),
  primary key (day, start_local),
  check (end_local > start_local)
);
comment on table plan.day_default is 'Default plans for named dates, read when no plan.day line exists for the date. Block ids are weekday-HHMM-kind, as in plan.block_template.';
alter table plan.day_default enable row level security;
revoke all on table plan.day_default from public, anon, authenticated;

insert into plan.day_default (day, start_local, end_local, title, short, kind, minimum)
select d.day, b.s, b.e, b.title, b.short, b.kind, b.minimum
  from (values (date '2026-12-12'), (date '2026-12-13')) as d(day)
 cross join (values
   (time '07:30', time '07:45', 'Up: water first, then the bottle filled', 'up', 'other', null),
   (time '07:45', time '08:30', 'Walk, morning light', 'walk', 'walk', 'Round the block, 10 minutes'),
   (time '08:30', time '09:00', 'Sauna', 'sauna', 'other', '10 minutes'),
   (time '09:00', time '10:30', 'Learning: tax or trading, coffee at the desk', 'learning', 'learning', '10 minutes, one page of notes'),
   (time '10:30', time '12:00', 'The gym or a long walk (pickleball if it''s on)', 'gym or a walk', 'gym', 'A 20-minute walk'),
   (time '12:00', time '13:00', 'Lunch with protein', 'lunch', 'other', null),
   (time '13:00', time '14:30', 'Learning: this project or trading', 'learning', 'learning', '10 minutes'),
   (time '14:30', time '15:15', 'Walk, music on', 'walk', 'walk', '10 minutes'),
   (time '15:15', time '17:00', 'Building: this project', 'building', 'learning', '10 minutes on the next small thing'),
   (time '17:00', time '18:30', 'Out of the house: a walk, the shops or pickleball', 'out of the house', 'walk', '10 minutes outside'),
   (time '18:30', time '19:30', 'Dinner with family', 'dinner', 'other', null),
   (time '21:00', time '22:15', 'The book, room reset', 'the book', 'other', '10 pages'),
   (time '22:15', time '23:00', 'Dock the phone at 10:15, the book, lights out by 11', 'dock', 'winddown', 'Dock it')
 ) as b(s, e, title, short, kind, minimum)
union all
select date '2026-12-12', time '19:30', time '21:00', 'Ellie call, then a show', 'Ellie call', 'other', null
union all
select date '2026-12-13', time '19:30', time '21:00', 'Ellie call, then the book', 'Ellie call', 'other', null
on conflict (day, start_local) do update
  set end_local = excluded.end_local, title = excluded.title, short = excluded.short,
      kind = excluded.kind, minimum = excluded.minimum;

-- A short name for a timetable block, for one-line alerts.
create or replace function app._short(p_title text, p_kind text) returns text
language sql immutable
set search_path = ''
as $$
  select case p_kind when 'gym' then 'gym' when 'walk' then 'walk' when 'learning' then 'learning'
                     when 'work' then 'work' when 'winddown' then 'dock'
                     else (select case when x ~ '^Ellie' then x else lower(left(x, 1)) || substr(x, 2) end
                             from (select trim(regexp_replace(split_part(split_part(p_title, ',', 1), ':', 1), '\s*\(.*$', '')) as x) t) end
$$;
revoke all on function app._short(text, text) from public, anon, authenticated;

-- The plan for a day: the latest plan.day line for the date stated by p_now
-- (self-reported), else the default rows for the date (derived), else the
-- weekly timetable (derived). One shape: {date, source, tier, event_id,
-- blocks: [{id, start_local, end_local, title, short, kind, minimum}]}.
create or replace function app._day_plan(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with line as (
    select e.id, e.payload from ledger.event e
     where e.kind = 'plan.day' and e.payload ->> 'date' = p_day::text
       and e.occurred_at <= p_now + interval '5 minutes'
       and not exists (select 1 from ledger.event v where v.supersedes = e.id and v.occurred_at <= p_now + interval '5 minutes')
     order by e.occurred_at desc, e.received_at desc, e.id desc
     limit 1
  ),
  from_line as (
    select app._time(b ->> 'start') as s, app._time(b ->> 'end') as e, b ->> 'what' as title,
           coalesce(b ->> 'short', app._short(b ->> 'what', b ->> 'kind')) as short, b ->> 'kind' as kind, b ->> 'minimum' as minimum
      from line, jsonb_array_elements(line.payload -> 'blocks') b
  ),
  from_default as (
    select d.start_local as s, d.end_local as e, d.title, d.short, d.kind, d.minimum
      from plan.day_default d where d.day = p_day
  ),
  from_week as (
    select t.start_local as s, t.end_local as e, t.title, app._short(t.title, t.kind) as short, t.kind, null::text as minimum
      from plan.block_template t where t.weekday = extract(dow from p_day)::int
  ),
  src as (
    select case when exists (select 1 from line) then 'ledger'
                when exists (select 1 from from_default) then 'default'
                else 'timetable' end as source
  ),
  chosen as (
    select x.* from from_line x, src where src.source = 'ledger' and x.s is not null and x.e is not null and x.e > x.s
    union all
    select x.* from from_default x, src where src.source = 'default'
    union all
    select x.* from from_week x, src where src.source = 'timetable'
  )
  select jsonb_build_object(
    'date', p_day,
    'source', (select source from src),
    'tier', case (select source from src) when 'ledger' then 'self_reported' else 'derived' end,
    'event_id', (select id from line),
    'blocks', coalesce((select jsonb_agg(jsonb_build_object(
                 'id', format('%s-%s-%s', extract(dow from p_day)::int, to_char(date '2000-01-01' + c.s, 'HH24MI'), c.kind),
                 'start_local', to_char(date '2000-01-01' + c.s, 'HH24:MI'),
                 'end_local', to_char(date '2000-01-01' + c.e, 'HH24:MI'),
                 'title', c.title, 'short', c.short, 'kind', c.kind, 'minimum', c.minimum) order by c.s)
                 from chosen c), '[]'::jsonb))
$$;
revoke all on function app._day_plan(date, timestamptz) from public, anon, authenticated;

-- Claude writes a day's plan from the Mac when David changes it in chat:
--   select ops.record_plan_day('2026-12-12', '[{"start":"08:30","end":"09:00","what":"Sauna","kind":"other"}]');
create or replace function ops.record_plan_day(p_day date, p_blocks jsonb, p_source text default 'changed',
                                               p_stated_at timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_at   timestamptz := coalesce(p_stated_at, now());
  v_hash text;
begin
  if p_day is null then
    raise exception 'the day is required' using errcode = '22004';
  end if;
  select key_hash into v_hash from ops.device where name = 'claude' and source = 'claude' and revoked_at is null;
  if v_hash is null then
    raise exception 'the claude device is missing';
  end if;
  return ledger.ingest(v_hash, jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
           'kind', 'plan.day',
           'occurred_at', to_char(v_at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
           'payload', jsonb_build_object('date', p_day::text, 'blocks', p_blocks, 'source', coalesce(p_source, 'changed')),
           'idem', 'plan-' || p_day::text || '-' || to_char(v_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS')))), v_at);
end
$$;
revoke all on function ops.record_plan_day(date, jsonb, text, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The blocks of a day, as Today and the Timeline show them. The body of
-- 20261209100000_screens.sql reading app._day_plan instead of the weekly
-- timetable, with short and minimum added to each block.
create or replace function app._blocks(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with clock as (
    select p_now - app._at(p_day, time '04:00') as since_start
  ),
  t as (
    select b ->> 'id' as id, b ->> 'title' as title, b ->> 'kind' as kind, b ->> 'short' as short, b ->> 'minimum' as minimum,
           (b ->> 'start_local')::time as start_local, (b ->> 'end_local')::time as end_local
      from jsonb_array_elements(app._day_plan(p_day, p_now) -> 'blocks') b
  ),
  b as (
    select t.id, t.title, t.kind, t.short, t.minimum, t.start_local, t.end_local,
           (t.start_local - time '04:00') + case when t.start_local < time '04:00' then interval '24 hours' else interval '0' end as s_off,
           (t.end_local   - time '04:00') + case when t.end_local   < time '04:00' then interval '24 hours' else interval '0' end as e_off,
           ev.kind as ev_kind, ev.id as ev_id
      from t
      left join lateral (select e.id, e.kind from ledger.event e
                          where e.kind in ('plan.block_done', 'plan.block_skipped')
                            and e.day_key = p_day and e.payload ->> 'block_id' = t.id and e.occurred_at <= p_now
                          order by e.occurred_at desc, e.received_at desc limit 1) ev on true
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', b.id, 'title', b.title, 'kind', b.kind, 'short', b.short, 'minimum', b.minimum,
    'start_local', to_char(date '2000-01-01' + b.start_local, 'HH24:MI'), 'end_local', to_char(date '2000-01-01' + b.end_local, 'HH24:MI'),
    'state', case when b.ev_kind = 'plan.block_done' then 'done'
                  when b.ev_kind = 'plan.block_skipped' then 'skipped'
                  when c.since_start >= b.e_off then 'missed'
                  when c.since_start >= b.s_off then 'now'
                  else 'upcoming' end,
    'event_id', b.ev_id,
    'tier', case when b.ev_kind is not null then 'self_reported' else 'derived' end) order by b.start_local), '[]'::jsonb)
  from b, clock c
$$;
revoke all on function app._blocks(date, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Quit days. n is the day of the current quit line (Day 1 is the first 4am
-- day after its last use), null before Day 1 or with no quit.started line.
create or replace function app._quit_day(p_day date, p_now timestamptz default now()) returns integer
language sql stable
set search_path = ''
as $$
  select case when coalesce((q ->> 'started')::boolean, false) and (q ->> 'day1')::date <= p_day
              then p_day - (q ->> 'day1')::date + 1 end
    from (select app._quit(p_now) as q) x
$$;
revoke all on function app._quit_day(date, timestamptz) from public, anon, authenticated;

-- Sleep is held out of any score for quit days 1 to 21 (GAPS 2, DECISIONS 9
-- Dec "the sleep points held out of the score", re-keyed from fixed dates to
-- the quit line). Days before Day 1 never score. The phone cannot see sleep:
-- what it measures is the time docked, so a score that uses the night uses
-- it only from the day this says.
create or replace function app._sleep_score(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with q as (select app._quit(p_now) as j),
  p as (
    select app._quit_day(p_day, p_now) as n, app._setting_int('sleep_out_of_score_days', 21) as hold,
           coalesce(((select j from q) ->> 'started')::boolean, false) as started,
           ((select j from q) ->> 'day1')::date as day1
  )
  select case
    when not p.started then jsonb_build_object('in_score', false, 'reason', 'no_quit_line', 'scored_from', null,
                              'words', 'Sleep is not scored before Day 1.')
    when p.n is null then jsonb_build_object('in_score', false, 'reason', 'before_day_1', 'scored_from', p.day1 + p.hold,
                              'words', 'Sleep is not scored before Day 1.')
    when p.n <= p.hold then jsonb_build_object('in_score', false, 'reason', 'withdrawal_weeks', 'scored_from', p.day1 + p.hold,
                              'words', format('Sleep stays out of the score until day %s, %s (D).', p.hold + 1,
                                              to_char(p.day1 + p.hold, 'FMDy FMDD Mon')))
    else jsonb_build_object('in_score', true, 'reason', 'from_day_' || (p.hold + 1), 'scored_from', p.day1 + p.hold,
                            'words', 'Docked time counts from today. It is not sleep.') end
  from p
$$;
revoke all on function app._sleep_score(date, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- A night out planned ahead (ops.setting outing_once, changed in chat): the
-- outing for p_day, with its alert time, or null. Times are local.
create or replace function app._outing(p_day date) returns jsonb
language sql stable
set search_path = ''
as $$
  with o as (select app._json(app._setting('outing_once')) as j),
  t as (
    select j, app._date(j ->> 'date') as d, app._time(j ->> 'starts_at') as starts_at,
           app._time(j ->> 'leave_at') as leave_at, app._time(j ->> 'dock_by') as dock_by,
           coalesce(case when j ->> 'alert_before_min' ~ '^[0-9]{1,3}$' then (j ->> 'alert_before_min')::int end, 60) as before_min
      from o where jsonb_typeof(j) = 'object'
  )
  select jsonb_build_object(
           'date', t.d, 'type', coalesce(t.j ->> 'type', 'dinner'), 'starts_at', to_char(date '2000-01-01' + t.starts_at, 'HH24:MI'),
           'alert_at', app._at(t.d, t.starts_at) - make_interval(mins => t.before_min),
           'leave_at', to_char(date '2000-01-01' + t.leave_at, 'HH24:MI'),
           'dock_by', to_char(date '2000-01-01' + t.dock_by, 'HH24:MI'),
           'dock_by_at', case when t.dock_by is not null
                              then app._at(t.d + case when t.dock_by < time '04:00' then 1 else 0 end, t.dock_by) end,
           'line', coalesce(nullif(t.j ->> 'line', ''), 'Nah, I''m good.'),
           'tier', 'self_reported')
    from t
   where t.d = p_day and t.starts_at is not null
$$;
revoke all on function app._outing(date) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The rule rows. N13 off: the 9pm line is the plan, with nothing to tap.
update nudge.rule
   set enabled = false,
       note = 'Off from 10 December (blueprint B11): the 9pm message is night_plan, with nothing to tap. Last night is asked once at the wake, reminded once at 11:00 (clean_ask).'
 where key = 'N13';

update nudge.rule
   set note = 'At 11:00, once, when the day that just ended is still unanswered and the quit line exists. Inside the push cap. Then it waits: the question stays on Today and Clean.'
 where key = 'clean_ask';

update nudge.rule
   set note = 'At 10:15pm, and again at 10:45pm, while the phone is not on the charger. The latest charger event of the last 24 hours decides; none seen counts as not docked. On the night of a planned outing both are held to its dock_by time (one alert). Outside the push cap.'
 where key = 'N1';

insert into nudge.rule (key, title, body, url, enabled, exempt_quiet, acted_on_if, note) values
  ('morning_card', 'This morning', 'First: the first block of the plan.', '/',
   true, false, 'A block of today''s plan marked done before 1pm',
   'At 9:00 from 12 December (ops.setting day_layer_from): today''s first block and last night''s dock. Never asks about last night (the alarm asked; clean_ask reminds once). Held 30 minutes after a craving, then sent once the silence ends, up to 45 minutes late (held_slot_minutes). Inside the push cap.'),
  ('night_plan', 'Tonight', 'Dock 10:15pm, then the book.', '/',
   true, false, 'Docked by 10:30pm and still docked then',
   'At ops.setting night_message_time (21:00) from 12 December: tonight''s dock and tomorrow''s first two blocks. Nothing to tap. Not on a night out. Held 30 minutes after a craving, then sent once the silence ends, up to 45 minutes late. Inside the push cap; every capped alert before it leaves a send for it.'),
  ('going_out', 'Tonight', 'After, home. "Nah, I''m good."', '/',
   true, false, 'Docked by the outing''s dock_by time',
   'alert_before_min (60) before the start of the outing in ops.setting outing_once, once. His line; a leave time (E) only for a night at someone''s place. Outside the push cap. N1 is held to dock_by that night.'),
  ('window_lunch', 'Lunchtime', 'Next: the plan.', '/timeline',
   true, false, 'A block marked done, or a craving in the window that passed, before the window ends',
   'Quit days 1 to 14 (ops.setting window_days) from the quit line, from 12 December. Times and rank in nudge.window. Held 30 minutes after a craving, up to 45 minutes late. Inside the push cap.'),
  ('window_afternoon', 'This afternoon', 'Next: the plan.', '/timeline',
   true, false, 'A block marked done, or a craving in the window that passed, before the window ends',
   'Quit days 1 to 14 (ops.setting window_days) from the quit line, from 12 December. Times and rank in nudge.window. Held 30 minutes after a craving, up to 45 minutes late. Inside the push cap.'),
  ('window_after_work', 'After work', 'Next: the plan.', '/timeline',
   true, false, 'A block marked done, or a craving in the window that passed, before the window ends',
   'Quit days 1 to 14 (ops.setting window_days) from the quit line, from 12 December. Times and rank in nudge.window. Held 30 minutes after a craving, up to 45 minutes late. Inside the push cap.'),
  ('window_evening', 'This evening', 'Next: the plan.', '/timeline',
   true, false, 'A block marked done, or a craving in the window that passed, before the window ends',
   'Quit days 1 to 14 (ops.setting window_days) from the quit line, from 12 December. Times and rank in nudge.window. Held 30 minutes after a craving, up to 45 minutes late. Inside the push cap.')
on conflict (key) do update set title = excluded.title, body = excluded.body, url = excluded.url,
                                acted_on_if = excluded.acted_on_if, note = excluded.note;

-- The risk windows: when each warning goes, the window it covers (for
-- yesterday's line), and its rank (1 first). When the cap is short, a window
-- leaves its send for a later window ranked above it: the afternoon (most
-- use, and the blueprint's one window push, B20) first, then the evening
-- (night use), then lunch, then after work (his "easy" window). Every capped
-- alert keeps one send for the afternoon until it goes. Never in quiet hours.
create table if not exists nudge.window (
  rule_key    text primary key references nudge.rule(key),
  warn_at     time not null check (warn_at >= time '07:30' and warn_at < time '22:15'),
  span_from   time not null,
  span_to     time not null,
  span_words  text not null check (length(span_words) between 1 and 30),
  rank        integer not null check (rank between 1 and 9),
  check (span_to > span_from)
);
comment on table nudge.window is 'Risk-window warnings: one row per window rule. warn_at is the alert time; span is the window read for yesterday''s line; rank decides which window keeps a send when the push cap is short.';
alter table nudge.window enable row level security;
revoke all on table nudge.window from public, anon, authenticated;

insert into nudge.window (rule_key, warn_at, span_from, span_to, span_words, rank) values
  ('window_lunch',      time '12:40', time '12:00', time '14:00', 'at lunchtime', 3),
  ('window_afternoon',  time '14:30', time '14:00', time '16:00', 'afternoon',    1),
  ('window_after_work', time '16:00', time '16:00', time '18:30', 'after work',   4),
  ('window_evening',    time '19:30', time '18:30', time '22:15', 'evening',      2)
on conflict (rule_key) do update set warn_at = excluded.warn_at, span_from = excluded.span_from, span_to = excluded.span_to,
                                     span_words = excluded.span_words, rank = excluded.rank;

-- ---------------------------------------------------------------------------
-- The cash question's answers: "Normal" and "Not normal" (blueprint B17 and
-- 7.3). "Not normal" carries the slip form's address, opened on the day of
-- the cash, at its time when a tap or an alert gave one. The older answers
-- stay valid for lines already written. Open questions get the two answers.
update ledger.event_kind
   set payload_schema = jsonb_set(payload_schema, '{properties,answer}',
                                  '{"enum":["normal","not_normal","food","gift","ellie","other","pen"]}'),
       note = 'The one-tap answer to a cash question: normal, or not_normal (which opens the slip form). Older lines may carry the earlier answers'
 where kind = 'cash.explained';

create or replace function app._cash_answers(p_txn uuid, p_at timestamptz, p_day date, p_timed boolean) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_array(
    jsonb_build_object('label', 'Normal', 'kind', 'cash.explained',
                       'payload', jsonb_build_object('txn_event_id', p_txn, 'answer', 'normal')),
    jsonb_build_object('label', 'Not normal', 'kind', 'cash.explained',
                       'payload', jsonb_build_object('txn_event_id', p_txn, 'answer', 'not_normal'),
                       'open', '/clean?slip=1&date=' || p_day::text
                               || case when p_timed and p_at is not null
                                       then '&at=' || to_char(p_at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI') else '' end))
$$;
revoke all on function app._cash_answers(uuid, timestamptz, date, boolean) from public, anon, authenticated;

update nudge.question q
   set answers = app._cash_answers(q.about_event_id, e.occurred_at, e.day_key, e.kind in ('pay.tapped', 'bank.notified'))
  from ledger.event e
 where q.rule_key = 'cash_check' and q.acted_at is null and e.id = q.about_event_id;

-- ---------------------------------------------------------------------------
-- The lines. Pure functions of the ledger, the settings and the clock, read
-- by the tick (the alert) and Today (the line), so both say the same thing.

-- "Day 3 (D). " while a quit line exists and the run has a day, else "".
create or replace function app._day_prefix(p_now timestamptz) returns text
language sql stable
set search_path = ''
as $$
  select case when coalesce((c -> 'quit' ->> 'started')::boolean, false) and (c ->> 'day') is not null
              then format('Day %s (D). ', c ->> 'day') else '' end
    from (select app._clean(p_now) as c) x
$$;
revoke all on function app._day_prefix(timestamptz) from public, anon, authenticated;

-- The block of a plan that is on at p_at, else the next one (a dock block
-- only if nothing else is left). {short, start, end, now, id, minimum}.
create or replace function app._plan_next(p_day date, p_at time, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object('id', b ->> 'id', 'short', b ->> 'short', 'title', b ->> 'title', 'kind', b ->> 'kind',
                            'minimum', b ->> 'minimum', 'start_local', b ->> 'start_local', 'end_local', b ->> 'end_local',
                            'now', (b ->> 'start_local')::time <= p_at)
    from jsonb_array_elements(app._day_plan(p_day, p_now) -> 'blocks') b
   where (b ->> 'end_local')::time > p_at
   order by (b ->> 'kind') = 'winddown', (b ->> 'start_local')::time
   limit 1
$$;
revoke all on function app._plan_next(date, time, timestamptz) from public, anon, authenticated;

-- "Next: walk at 3pm." or "Now: learning, until 4:30pm."
create or replace function app._next_words(p_block jsonb) returns text
language sql immutable
set search_path = ''
as $$
  select case when p_block is null then 'Next: a 10-minute walk.'
              when (p_block ->> 'now')::boolean
              then format('Now: %s, until %s.', p_block ->> 'short', app._clock((p_block ->> 'end_local')::time))
              else format('Next: %s at %s.', p_block ->> 'short', app._clock((p_block ->> 'start_local')::time)) end
$$;
revoke all on function app._next_words(jsonb) from public, anon, authenticated;

-- The night that ended this morning, in one clause with its tier: "Docked
-- 10:20pm, 1 pick-up (M)." Estimated nights say (E). Nothing measured says so.
create or replace function app._night_words(p_day date, p_now timestamptz) returns text
language sql stable
set search_path = ''
as $$
  select case when n ->> 'docked_at' is null then 'Night not measured.'
              else format('Docked %s%s (%s).',
                          app._clock(((n ->> 'docked_at')::timestamptz at time zone 'Australia/Brisbane')::time),
                          case when (n ->> 'pickups') is null then ''
                               when (n ->> 'pickups')::int = 0 then ', no pick-ups'
                               when (n ->> 'pickups')::int = 1 then ', 1 pick-up'
                               else format(', %s pick-ups', n ->> 'pickups') end,
                          case when n ->> 'dock_tier' = 'measured' and coalesce(n ->> 'tier', 'measured') <> 'estimated' then 'M' else 'E' end) end
    from (select app._night(p_day, p_now) as n) x
$$;
revoke all on function app._night_words(date, timestamptz) from public, anon, authenticated;

-- 9:00 (and Today's first line): today's first block and the night. The
-- push reads the plan from 9:00 (p_push); Today reads it from the time it is
-- drawn, so before 9:00 it names the walk or the sauna that is on now.
create or replace function app._morning_line(p_day date, p_now timestamptz, p_push boolean default false) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object(
    'title', 'This morning',
    'body', app._day_prefix(p_now)
            || case when nx is null then 'Nothing on the plan. A 10-minute walk.'
                    when (nx ->> 'now')::boolean then format('Now: %s, until %s.', nx ->> 'short', app._clock((nx ->> 'end_local')::time))
                    else format('First: %s at %s.', nx ->> 'short', app._clock((nx ->> 'start_local')::time)) end
            || ' ' || app._night_words(p_day, p_now),
    'first_block', nx,
    'night', app._night_words(p_day, p_now),
    'tier', app._day_plan(p_day, p_now) ->> 'tier')
    from (select app._plan_next(p_day,
                                case when p_push then greatest(time '09:00', (p_now at time zone 'Australia/Brisbane')::time)
                                     else (p_now at time zone 'Australia/Brisbane')::time end,
                                p_now) as nx) x
$$;
revoke all on function app._morning_line(date, timestamptz, boolean) from public, anon, authenticated;

-- 21:00: tonight's dock and tomorrow's plan. Nothing to tap. Night 1 adds one
-- fact on Today only.
create or replace function app._night_plan_line(p_day date, p_now timestamptz) returns jsonb
language sql stable
set search_path = ''
as $$
  with dock as (
    select coalesce((select (b ->> 'start_local')::time from jsonb_array_elements(app._day_plan(p_day, p_now) -> 'blocks') b
                      where b ->> 'kind' = 'winddown' order by (b ->> 'start_local')::time limit 1), time '22:15') as t
  ),
  tomorrow as (
    select string_agg(format('%s %s', x.short, app._clock(x.s)), ', ' order by x.s) as words
      from (select b ->> 'short' as short, (b ->> 'start_local')::time as s
              from jsonb_array_elements(app._day_plan(p_day + 1, p_now) -> 'blocks') b
             where (b ->> 'start_local')::time >= time '08:00'
               and (b ->> 'kind' in ('gym', 'learning', 'work', 'walk') or b ->> 'short' = 'sauna')
             order by (b ->> 'start_local')::time
             limit 2) x
  )
  select jsonb_build_object(
    'title', 'Tonight',
    'body', format('Dock %s, then the book.', app._clock((select t from dock)))
            || case when (select words from tomorrow) is not null then format(' Tomorrow: %s.', (select words from tomorrow)) else '' end,
    'note', case when app._quit_day(p_day, p_now) = 1 then 'Night 1. Sleep comes slower this week (research).' end,
    'tier', app._day_plan(p_day, p_now) ->> 'tier')
$$;
revoke all on function app._night_plan_line(date, timestamptz) from public, anon, authenticated;

-- A window warning: the next block of today's plan, and yesterday's craving
-- in the same window (the latest one), or that none was logged. A craving
-- that passed says so; any other is its time and its need, never a verdict.
create or replace function app._window_line(p_rule text, p_day date, p_now timestamptz) returns jsonb
language sql stable
set search_path = ''
as $$
  with w as (select * from nudge.window where rule_key = p_rule),
  r as (select * from nudge.rule where key = p_rule),
  y as (
    select c.occurred_at, c.payload ->> 'need' as need, v.passed, v.at as resolved_at
      from ledger.event c, w
      left join lateral (select (x.payload ->> 'passed')::boolean as passed, x.occurred_at as at from ledger.event x
                          where x.kind = 'craving.resolved' and x.payload ->> 'craving_id' = c.id::text
                          order by x.occurred_at desc, x.received_at desc limit 1) v on true
     where c.kind = 'craving.logged' and c.day_key = p_day - 1
       and c.occurred_at >= app._at(p_day - 1, w.span_from) and c.occurred_at < app._at(p_day - 1, w.span_to)
     order by c.occurred_at desc
     limit 1
  )
  select jsonb_build_object(
    'title', (select title from r),
    'body', case when coalesce(app._quit_day(p_day - 1, p_now), 0) < 1
                 then app._day_prefix(p_now)
                 when exists (select 1 from y)
                 then (select format('Yesterday %s: %s (S). ',
                                     app._clock((y.occurred_at at time zone 'Australia/Brisbane')::time),
                                     case when y.passed then format('craving, passed in %s min', greatest(1, round(extract(epoch from y.resolved_at - y.occurred_at) / 60)::int))
                                          when y.need is not null and y.need ~ '^[a-z]{1,20}$' then 'a craving, ' || y.need
                                          else 'a craving' end) from y)
                 else format('No craving logged yesterday %s (S). ', (select span_words from w)) end
            || app._next_words(app._plan_next(p_day, (select warn_at from w), p_now)),
    'next', app._plan_next(p_day, (select warn_at from w), p_now))
$$;
revoke all on function app._window_line(text, date, timestamptz) from public, anon, authenticated;

-- Friday's dinner, or any outing in outing_once. A leave time only for a
-- night at someone's place, where staying is the risk (blueprint B04).
create or replace function app._going_out_line(p_day date, p_now timestamptz) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object(
    'title', case o ->> 'type' when 'dinner' then 'Dinner tonight' else 'Tonight' end,
    'body', app._day_prefix(p_now)
            || case o ->> 'type' when 'dinner' then 'After dinner, home.' else 'After, home.' end
            || case when o ->> 'type' = 'someones_place' and o ->> 'leave_at' is not null
                    then format(' Leave by %s (E).', app._clock((o ->> 'leave_at')::time)) else '' end
            || format(' "%s"', o ->> 'line'))
    from (select app._outing(p_day) as o) x
   where o is not null
$$;
revoke all on function app._going_out_line(date, timestamptz) from public, anon, authenticated;

-- The craving card's line, word for word as the pack shows it (phone/make.py
-- NEEDS): the day part by day; from 22:15 to 6:00 the night part, out of bed,
-- lamp, book (the bedroom is his only room). Never "the gym was the win".
create or replace function app._craving_line(p_need text, p_at timestamptz) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when (p_at at time zone 'Australia/Brisbane')::time >= time '22:15' or (p_at at time zone 'Australia/Brisbane')::time < time '06:00'
    then case p_need when 'escape' then 'Night: out of bed, lamp, Atomic Habits. Back to bed when sleepy.'
                     else 'Night: out of bed, lamp, book. Back to bed when sleepy.' end
    else case p_need
           when 'calm'        then 'Calm: two breaths in, one long breath out, five times. Then Mac Miller or country, and a walk.'
           when 'escape'      then 'Escape: walk 10, music on, or call Ellie.'
           when 'stimulation' then 'Stimulation: the hardest task on your list for 10 minutes, or the gym.'
           when 'bored'       then 'Bored: pick one now. Walk, sauna, Atomic Habits, build something.'
           when 'reward'      then 'Reward: you train because that''s who you are now. The sauna is the reward, then the next block.'
           else 'Ten minutes. Do one replacement.' end end
$$;
revoke all on function app._craving_line(text, timestamptz) from public, anon, authenticated;


-- ---------------------------------------------------------------------------
-- Today. The body of 20261209220000_clean_model.sql with the night's not-sleep
-- words and sleep score, the plan's source, the first line after the wake, the
-- 9pm line and a planned night out. Existing keys are unchanged.
create or replace function app.today_summary(p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_day       date := app._day_key(p_now);
  v_clock     time := (p_now at time zone 'Australia/Brisbane')::time;
  v_small     boolean := (p_now at time zone 'Australia/Brisbane')::time < time '04:00';  -- after midnight, before 4am
  v_night     jsonb;
  v_checkin   record;
  v_mode      text;
  v_apps      jsonb;
  v_steps     jsonb;
  v_water     jsonb;
  v_bottles   integer;
  v_blocks    jsonb;
  v_block     jsonb;
  v_card      jsonb;
  v_craving   record;
  v_slip      record;
  v_charger   record;
  v_weed      boolean;
  v_vape      boolean;
  v_walked    boolean;
  v_left      text[];
  v_clean     jsonb;
  v_ask       jsonb;
  v_question  jsonb;
  v_live      boolean;
  v_first     jsonb;
  v_tonight   jsonb;
  v_need_weed boolean;
  v_need_nic  boolean;
begin
  if not app._is_owner() then
    return null;
  end if;

  v_night := app._night(v_day, p_now);
  v_clean := app._clean(p_now);
  -- The morning question is asked once the quit line exists (CLEAN_MODEL 1, 7).
  v_ask := case when coalesce((v_clean -> 'quit' ->> 'started')::boolean, false)
                 and jsonb_typeof(v_clean -> 'ask') = 'object' then v_clean -> 'ask' end;
  v_question := app._questions(p_now) -> 0;
  v_live := v_day >= coalesce(app._date(app._setting('day_layer_from')), date '2026-12-12');

  -- The first line after the wake, to noon: last night asked first when it is
  -- unanswered, then today's first block and the night (morning_card's words).
  if v_live and not v_small and v_clock < time '12:00'
     and (v_night ->> 'wake_at' is not null or v_clock >= time '07:30') then
    v_first := app._morning_line(v_day, p_now)
               || jsonb_build_object('kind', 'morning',
                    'ask', case when v_ask is not null and (v_ask ->> 'day')::date = v_day - 1 then v_ask end);
  end if;
  -- The 9pm line on Today, from its time to 4am: nothing to tap. Not on a
  -- night out.
  if v_live and app._outing(v_day) is null
     and (v_small or v_clock >= coalesce(app._time(app._setting('night_message_time')), time '21:00')) then
    v_tonight := app._night_plan_line(v_day, p_now) || jsonb_build_object('kind', 'night_plan');
  -- Night 1 keeps its one fact on Today even when there is no 9pm line (the
  -- day layer not live yet, or a night out): blueprint B11.
  elsif app._quit_day(v_day, p_now) = 1
        and (v_small or v_clock >= coalesce(app._time(app._setting('night_message_time')), time '21:00')) then
    v_tonight := jsonb_build_object('kind', 'night_note', 'title', 'Tonight', 'body', null,
                                    'note', app._night_plan_line(v_day, p_now) ->> 'note', 'tier', 'derived');
  end if;

  select e.id, e.occurred_at, (e.payload ->> 'energy')::int as energy
    into v_checkin
    from ledger.event e
   where e.kind = 'checkin.morning' and e.day_key = v_day and e.occurred_at <= p_now
   order by e.occurred_at desc, e.received_at desc limit 1;
  v_mode := app._day_mode(v_checkin.energy, (v_night ->> 'off_phone_minutes')::int);

  select jsonb_build_object(
           'instagram_minutes', coalesce(sum(s.minutes) filter (where s.app = 'instagram'), 0),
           'tiktok_minutes',    coalesce(sum(s.minutes) filter (where s.app = 'tiktok'), 0),
           'total_minutes',     coalesce(sum(s.minutes) filter (where s.app in ('instagram', 'tiktok')), 0),
           'cap_minutes', 60,
           'opens_since_8pm', (select count(*) from ledger.event o
                                where o.kind = 'app.opened' and o.day_key = v_day and o.occurred_at <= p_now
                                  and lower(o.payload ->> 'app') in ('instagram', 'tiktok')
                                  and o.occurred_at >= app._at(v_day, time '20:00')
                                  and not app._refire(lower(o.payload ->> 'app'), o.occurred_at)),
           'sessions', count(*),
           'flagged_sessions', count(*) filter (where s.flagged),
           -- Sessions still counting: no close and no later open yet, inside the 20-minute cap, so the
           -- minutes above still grow. Past the cap a session is flagged 'no close seen', not open now.
           'open_now', (select coalesce(jsonb_agg(jsonb_build_object('app', o.app, 'since', o.start_at, 'minutes', o.minutes,
                                                                      'event_id', o.open_id) order by o.start_at), '[]'::jsonb)
                          from app._app_sessions(v_day, p_now) o
                         where o.flagged and o.end_at >= p_now),
           'orphan_closes', (select count(*) from ledger.event c
                              where c.kind = 'app.closed' and c.day_key = v_day and c.occurred_at <= p_now
                                and not exists (select 1 from app._app_sessions(v_day, p_now) x where x.close_id = c.id)
                                and not app._bridged(c.payload ->> 'app', c.occurred_at, p_now)),
           'tier', case when exists (select 1 from ledger.event a
                                      where a.kind in ('app.opened', 'app.closed') and a.day_key = v_day and a.occurred_at <= p_now)
                        then 'measured' else 'unmeasured' end)
    into v_apps
    from app._app_sessions(v_day, p_now) s;
  if v_apps ->> 'tier' = 'unmeasured' then
    v_apps := v_apps || jsonb_build_object('instagram_minutes', null, 'tiktok_minutes', null, 'total_minutes', null);
  end if;

  select case when e.id is not null
              then jsonb_build_object('steps', (e.payload ->> 'steps')::int, 'as_at', e.occurred_at, 'event_id', e.id, 'tier', 'measured')
              else jsonb_build_object('steps', null, 'as_at', null, 'event_id', null, 'tier', 'unmeasured') end
    into v_steps
    from (select 1) one
    left join lateral (select * from ledger.event x
                        where x.kind = 'health.steps' and x.payload ->> 'date' = v_day::text and x.occurred_at <= p_now
                        order by x.occurred_at desc, x.received_at desc limit 1) e on true;

  v_water   := app._water(v_day, p_now);
  v_bottles := (v_water ->> 'bottles')::int;

  v_blocks := app._blocks(v_day, p_now);

  -- A 20-minute walk today: out of the house for 20 minutes or more, or a walk block marked done.
  v_walked := exists (select 1 from ledger.event l
                       where l.kind = 'place.left' and lower(l.payload ->> 'place') = 'home'
                         and l.day_key = v_day and l.occurred_at <= p_now
                         and coalesce((select min(a.occurred_at) from ledger.event a
                                        where a.kind = 'place.arrived' and lower(a.payload ->> 'place') = 'home'
                                          and a.occurred_at > l.occurred_at and a.occurred_at <= p_now), p_now)
                             - l.occurred_at >= interval '20 minutes')
           or exists (select 1 from ledger.event b
                       where b.kind = 'plan.block_done' and b.day_key = v_day and b.occurred_at <= p_now
                         and b.payload ->> 'block_id' like '%-walk');

  -- Tonight: the latest charger event of the last 24 hours decides, as N1 does.
  select e.id, e.kind, e.occurred_at
    into v_charger
    from ledger.event e
   where e.kind in ('charger.connected', 'charger.disconnected')
     and e.occurred_at > p_now - interval '24 hours' and e.occurred_at <= p_now
   order by e.occurred_at desc, e.received_at desc limit 1;

  -- The Now card.
  select c.id, c.occurred_at, c.payload ->> 'need' as need
    into v_craving
    from ledger.event c
   where c.kind = 'craving.logged'
     and c.occurred_at > p_now - interval '3 hours' and c.occurred_at <= p_now
     and not exists (select 1 from ledger.event r
                      where r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = c.id::text)
   order by c.occurred_at desc limit 1;

  select s.id, s.occurred_at, s.payload ->> 'substance' as substance
    into v_slip
    from ledger.event s
   where s.kind = 'slip.logged' and s.occurred_at > p_now - interval '3 hours' and s.occurred_at <= p_now
   order by s.occurred_at desc limit 1;

  -- Today's clean marks: the latest per substance for the day the mark names.
  select (select (m.payload ->> 'clean')::boolean from ledger.event m
           where m.kind = 'clean.status' and m.payload ->> 'substance' = 'weed' and m.occurred_at <= p_now
             and coalesce(app._date(m.payload ->> 'date'), m.day_key) = v_day
           order by m.occurred_at desc, m.received_at desc limit 1),
         (select (m.payload ->> 'clean')::boolean from ledger.event m
           where m.kind = 'clean.status' and m.payload ->> 'substance' = 'vape' and m.occurred_at <= p_now
             and coalesce(app._date(m.payload ->> 'date'), m.day_key) = v_day
           order by m.occurred_at desc, m.received_at desc limit 1)
    into v_weed, v_vape;
  -- A substance still to mark tonight: not marked, and no slip of its own
  -- today. On a slip evening the tap offers only the other one, or nothing.
  v_need_weed := v_weed is null and not coalesce((v_clean -> 'runs' -> 'weed' ->> 'slipped_today')::boolean, v_clean ->> 'slipped_today' = 'true');
  v_need_nic  := v_vape is null and not coalesce((v_clean -> 'runs' -> 'nicotine' ->> 'slipped_today')::boolean, v_clean ->> 'slipped_today' = 'true');

  if v_craving.id is not null then
    v_card := jsonb_build_object('kind', 'craving',
      'title', format('Craving at %s, %s. Did it pass?', to_char(v_craving.occurred_at at time zone 'Australia/Brisbane', 'FMHH12:MIam'), v_craving.need),
      'body', 'Ten minutes. Do one replacement, then answer.',
      'url', '/clean?craving=' || v_craving.id::text);
  elsif v_slip.id is not null and not coalesce((v_clean ->> 'pre_quit')::boolean, true) then
    v_card := jsonb_build_object('kind', 'slip',
      'title', format('Slip logged at %s.', to_char(v_slip.occurred_at at time zone 'Australia/Brisbane', 'FMHH12:MIam')),
      'body', 'One slip is data. Back on plan at the next block.',
      'url', '/clean');
  -- Risk events inside three hours: plan.risk_event does not exist yet (slice 1b). The slot is kept here.
  elsif (v_clock >= time '20:00' or v_small) and (v_need_weed or v_need_nic) and not coalesce((v_clean ->> 'pre_quit')::boolean, true) then
    v_card := jsonb_build_object('kind', 'clean_tap',
      'title', case when v_need_weed and v_need_nic then 'Mark today clean.'
                    when v_need_weed then 'Mark weed clean today.'
                    else 'Mark nicotine clean today.' end,
      'body', case when v_need_weed and v_need_nic then 'One tap for weed, one for nicotine. The morning answer confirms it.'
                   else 'One tap. The morning answer confirms it.' end,
      'url', '/clean');
  -- The morning question: the newest unanswered day since Day 1, once the
  -- quit line exists. It stays until answered (CLEAN_MODEL 7).
  elsif v_ask is not null then
    v_card := jsonb_build_object('kind', 'confirm',
      'title', v_ask ->> 'question',
      'body', 'One tap: Clean or Slipped. Unanswered holds the count; only a slip resets it.',
      'url', '/clean#ask', 'day', v_ask ->> 'day', 'answers', v_ask -> 'answers');
  -- An open cash question (CLEAN_MODEL 9).
  elsif v_question is not null then
    v_card := jsonb_build_object('kind', 'question',
      'title', v_question ->> 'body',
      'body', 'One tap answers it.',
      'url', '/#questions', 'question_id', v_question ->> 'id');
  elsif not v_small and v_clock < time '09:00' and (v_clock >= time '07:30' or v_night ->> 'wake_at' is not null)
        and v_checkin.id is null then
    v_card := jsonb_build_object('kind', 'checkin',
      'title', 'Morning check-in.',
      'body', 'Energy 1 to 5, then today''s top 3. It sets the day''s mode.',
      'url', '/?checkin=1');
  elsif (v_clock >= time '13:00' or v_small) and coalesce(v_bottles, 0) = 0 then
    v_card := jsonb_build_object('kind', 'water',
      'title', 'No water logged today.',
      'body', 'Hold the Lock Screen control, or log a bottle here.',
      'url', '/?water=1');
  -- A Survival day: the timetable gives way to the minimum list (brief section
  -- 10: clean, the morning minimum, a 20-minute walk, docked on time). The
  -- card names what is left and opens the first of it.
  elsif v_mode = 'survival' then
    v_left := array_remove(array[
                case when coalesce(v_bottles, 0) = 0 then 'water' end,
                case when not v_walked then 'walk' end,
                case when (v_need_weed or v_need_nic) and not coalesce((v_clean ->> 'pre_quit')::boolean, true) then 'clean' end], null);
    v_card := jsonb_build_object('kind', 'survival',
      'title', case when cardinality(v_left) = 0 then 'Survival day kept.' else 'Survival day: minimum form only.' end,
      'body', case when cardinality(v_left) = 0
                   then 'Water, a walk and both clean marks are in. Rest, and dock by 10:15.'
                   else 'Left: ' || array_to_string(array(
                          select case x when 'water' then 'a bottle of water' when 'walk' then 'a 20-minute walk'
                                        else 'the clean marks tonight' end
                            from unnest(v_left) with ordinality as u(x, n) order by n), ', ')
                        || '. Nothing else counts today.' end,
      'url', case v_left[1] when 'water' then '/?water=1' when 'walk' then '/timeline' when 'clean' then '/clean' else '/timeline' end,
      'left', to_jsonb(v_left));
  else
    select b into v_block from jsonb_array_elements(v_blocks) b where b ->> 'state' = 'now' limit 1;
    if v_block is not null then
      v_card := jsonb_build_object('kind', 'block',
        'title', v_block ->> 'title',
        'body', format('Until %s. Mark it done when it is.', v_block ->> 'end_local'),
        'url', '/timeline', 'block_id', v_block ->> 'id');
    else
      select b into v_block from jsonb_array_elements(v_blocks) b where b ->> 'state' = 'upcoming' order by b ->> 'start_local' limit 1;
      if v_block is not null then
        v_card := jsonb_build_object('kind', 'next_block',
          'title', format('Next: %s', v_block ->> 'title'),
          'body', format('At %s.', v_block ->> 'start_local'),
          'url', '/timeline', 'block_id', v_block ->> 'id');
      else
        v_card := jsonb_build_object('kind', 'quiet',
          'title', 'Nothing scheduled now.',
          'body', 'The day replays on the Timeline. Log what you do.',
          'url', '/timeline');
      end if;
    end if;
  end if;

  return jsonb_build_object(
    -- Existing keys, unchanged.
    'day_key', v_day,
    'events_today', (select count(*) from ledger.event e where e.kind <> 'test.ping' and e.day_key = v_day),
    'last_event_at', (select max(e.occurred_at) from ledger.event e where e.kind <> 'test.ping'),
    'last_kind', (select e.kind from ledger.event e where e.kind <> 'test.ping' order by e.occurred_at desc, e.received_at desc, e.id desc limit 1),
    'days_on_system', (select count(distinct e.day_key) from ledger.event e where e.kind <> 'test.ping'),
    'open_craving', case when v_craving.id is not null
                         then jsonb_build_object('id', v_craving.id, 'occurred_at', v_craving.occurred_at, 'need', v_craving.need) end,
    'cravings_today', (select count(*) from ledger.event e where e.kind = 'craving.logged' and e.day_key = v_day),
    'as_at', p_now,
    'night', v_night - 'dock_event_id' - 'wake_event_id' - 'dock_end_at'
             || jsonb_build_object('event_ids', app._ids((v_night ->> 'dock_event_id')::uuid, (v_night ->> 'wake_event_id')::uuid),
                                   -- The phone sees the charger, not sleep (GAPS 2).
                                   'not_sleep', true,
                                   'words', 'Off the charger and off TikTok and Instagram is not sleep: the phone cannot see sleep.',
                                   'sleep_score', app._sleep_score(v_day, p_now)),
    'tonight', jsonb_build_object(
      'docked', case when v_charger.id is null then null else v_charger.kind = 'charger.connected' end,
      'docked_at', case when v_charger.kind = 'charger.connected' then v_charger.occurred_at end,
      'last_event_at', v_charger.occurred_at,
      'last_kind', v_charger.kind,
      'event_id', v_charger.id,
      'tier', case when v_charger.id is null then 'unmeasured' else 'measured' end),
    'morning', jsonb_build_object(
      'checkin_at', v_checkin.occurred_at,
      'checkin_id', v_checkin.id,
      'energy', v_checkin.energy,
      'mode', v_mode,
      'mode_tier', case when v_checkin.id is not null then 'self_reported' else 'unmeasured' end,
      'defaulted', v_checkin.id is null,
      'forced_survival', coalesce(v_mode = 'survival' and (v_night ->> 'off_phone_minutes')::int < 360, false)),
    'apps', v_apps,
    'steps', v_steps,
    'water', v_water,
    'clean_today', jsonb_build_object('weed', v_weed, 'vape', v_vape,
                     'tier', case when v_weed is null and v_vape is null then 'unmeasured' else 'self_reported' end),
    'blocks', v_blocks,
    'now_card', v_card,
    -- The clean count (CLEAN_MODEL 4, 5), the same numbers Clean shows.
    'clean', jsonb_build_object(
      'quit', v_clean -> 'quit', 'day1', v_clean -> 'day1', 'pre_quit', v_clean -> 'pre_quit',
      'days_to_quit', v_clean -> 'days_to_quit', 'day', v_clean -> 'day', 'day_tier', 'derived',
      'confirmed', v_clean -> 'confirmed', 'confirmable', v_clean -> 'confirmable', 'confirmed_tier', 'self_reported',
      'slipped_today', v_clean -> 'slipped_today', 'last_slip', v_clean -> 'last_slip',
      'open_days', v_clean -> 'open_days', 'ask', v_ask),
    'questions', app._questions(p_now),
    -- The day layer (20261209230000): the day's plan and where it came from,
    -- the first line after the wake, the 9pm line, a planned night out.
    'plan', app._day_plan(v_day, p_now) - 'blocks',
    'first_line', v_first,
    'night_plan', v_tonight,
    'outing', app._outing(v_day),
    'quick_actions', '[{"title":"Craving","url":"/clean?log=1"},{"title":"Note","url":"/inbox?new=1"},{"title":"Check-in","url":"/?checkin=1"},{"title":"Water","url":"/?water=1"}]'::jsonb
  );
end
$$;

-- ---------------------------------------------------------------------------
-- The reply channel. The body of 20261209220000_clean_model.sql with the
-- craving card's NEEDS lines (night from 22:15) and the alarm reply's not-sleep words.
create or replace function ledger.reply(p_event_id uuid, p_now timestamptz default now()) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  e          ledger.event;
  v_passed   integer;
  v_resolved integer;
  v_minutes  integer;
  v_opens    integer;
  v_night    jsonb;
  v_mode     text;
  v_energy   integer;
  v_day1     date := (app._quit(p_now) ->> 'first_day1')::date;  -- the first Day 1 (seventh pass, C)
  v_clean    jsonb;
begin
  select * into e from ledger.event where id = p_event_id;
  if e.id is null or e.occurred_at <= p_now - interval '60 seconds' then
    return null;
  end if;

  if e.kind = 'craving.logged' then
    with verdicts as (
      select distinct on (r.payload ->> 'craving_id')
             (r.payload ->> 'passed')::boolean as passed
        from ledger.event r
        join ledger.event c on c.id::text = r.payload ->> 'craving_id' and c.kind = 'craving.logged'
       where r.kind = 'craving.resolved' and c.id <> p_event_id
         and v_day1 is not null and c.day_key >= v_day1   -- cravings before Day 1 are out of the record
       order by r.payload ->> 'craving_id', r.occurred_at desc, r.received_at desc
    )
    select count(*) filter (where passed), count(*) into v_passed, v_resolved from verdicts;
    return jsonb_build_object(
      'title', 'Remember your potential. God''s watching.',
      -- The pack's NEEDS line for the need; from 22:15 to 6:00 out of bed,
      -- lamp, book (20261209230000).
      'body',
        app._craving_line(e.payload ->> 'need', e.occurred_at)
        || ' ' ||
        case when v_resolved = 0 then 'This is the first one. Ten minutes.'
             else format('%s of %s passed. Ten minutes.', v_passed, v_resolved) end,
      'open', '/clean');
  end if;

  if e.kind = 'app.opened' then
    select coalesce(sum(s.minutes) filter (where s.app in ('instagram', 'tiktok')), 0)
      into v_minutes from app._app_sessions(e.day_key, p_now) s;
    select count(*) into v_opens
      from ledger.event o
     where o.kind = 'app.opened' and o.day_key = e.day_key
       and lower(o.payload ->> 'app') in ('instagram', 'tiktok')
       and o.occurred_at >= app._at(e.day_key, time '20:00') and o.occurred_at <= e.occurred_at
       and not app._refire(lower(o.payload ->> 'app'), o.occurred_at);
    return jsonb_build_object(
      'title', initcap(e.payload ->> 'app'),
      'body', format('%s of 60 minutes used today.', v_minutes)
              || case when e.occurred_at >= app._at(e.day_key, time '20:00')
                      then format(' %s open since 8pm.', app._ordinal(v_opens)) else '' end,
      'open', '/');
  end if;

  if e.kind = 'alarm.stopped' then
    v_night := app._night(e.day_key, p_now);
    v_clean := app._clean(p_now);
    return jsonb_build_object(
      'title', 'Up at ' || to_char(e.occurred_at at time zone 'Australia/Brisbane', 'FMHH24:MI') || '.',
      'body', 'Water, then the walk.'
              || case when v_night ->> 'tier' = 'measured'
                      then format(' %s h %s min off the charger and off TikTok and Instagram.', (v_night ->> 'off_phone_minutes')::int / 60, (v_night ->> 'off_phone_minutes')::int % 60)
                      when v_night ->> 'tier' = 'estimated'
                      then format(' Estimated %s h %s min off the charger and off TikTok and Instagram: %s.', (v_night ->> 'off_phone_minutes')::int / 60,
                                  (v_night ->> 'off_phone_minutes')::int % 60, v_night ->> 'label')
                      else '' end,
      'open', '/',
      -- The docked night is not sleep (20261209230000).
      'not_sleep', 'Off the charger and off TikTok and Instagram is not sleep.')
      -- The morning question, when the day that just ended is unanswered.
      || case when coalesce((v_clean -> 'quit' ->> 'started')::boolean, false)
                   and jsonb_typeof(v_clean -> 'ask') = 'object'
                   and (v_clean -> 'ask' ->> 'day')::date = e.day_key - 1
              then jsonb_build_object('question', v_clean -> 'ask' ->> 'question',
                                      'day', v_clean -> 'ask' ->> 'day',
                                      'answers', v_clean -> 'ask' -> 'answers')
              else '{}'::jsonb end;
  end if;

  if e.kind = 'checkin.morning' then
    v_energy := (e.payload ->> 'energy')::int;
    v_night  := app._night(e.day_key, p_now);
    v_mode   := app._day_mode(v_energy, (v_night ->> 'off_phone_minutes')::int);
    return jsonb_build_object(
      'title', case v_mode when 'peak' then 'Peak day.' when 'survival' then 'Survival day.' else 'Normal day.' end,
      'body', format('Energy %s. ', v_energy)
              || case v_mode when 'peak' then 'Full plan plus a stretch task.'
                             when 'survival' then 'Non-negotiables in minimum form only: up, water, top 3, a 20-minute walk, clean.'
                             else 'Core plan.' end,
      'open', '/');
  end if;

  return null;
end
$$;
revoke all on function ledger.reply(uuid, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The tick. The body of 20261209220000_clean_model.sql with the day layer:
-- the push cap from ops.setting, the sends kept for the higher rungs,
-- going_out, N1 held on an outing night, morning_card, the windows,
-- night_plan, slots held through a craving's 30 minutes, the cash question's
-- two answers, and their acted-on updates.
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
  v_budget  integer;
  v_pickup  record;
  v_minutes numeric;
  v_kind    record;
  v_clean   jsonb;
  v_asked   integer := 0;
  -- The day layer (20261209230000).
  v_cap      integer := app._setting_int('push_cap', 4);
  v_exempt   text[];
  v_live     boolean;
  v_qday     integer;
  v_outing   jsonb;
  v_hold_at  timestamptz;
  v_night_at time := coalesce(app._time(app._setting('night_message_time')), time '21:00');
  v_reserve  integer := 0;
  v_hold     interval := make_interval(mins => app._setting_int('held_slot_minutes', 45));
  v_res_nite boolean := false;
  v_res_aft  boolean := false;
  v_res_ask  boolean := false;
  v_aft      nudge.window;
  v_extra    integer;
  v_recent   boolean;
  v_win      record;
  v_line     jsonb;
  v_wsent    integer;
begin
  v_live   := v_day >= coalesce(app._date(app._setting('day_layer_from')), date '2026-12-12');
  v_qday   := app._quit_day(v_day, p_now);
  v_outing := app._outing(v_day);
  v_hold_at := (v_outing ->> 'dock_by_at')::timestamptz;
  -- Silence rule 3: 30 minutes after a logged craving, nothing planned.
  v_recent := exists (select 1 from ledger.event c where c.kind = 'craving.logged'
                       and c.occurred_at > p_now - interval '30 minutes' and c.occurred_at <= p_now);
  v_exempt := coalesce((select array_agg(x) from jsonb_array_elements_text(
                          case when jsonb_typeof(app._json(app._setting('push_exempt'))) = 'array'
                               then app._json(app._setting('push_exempt')) end) x),
                       array['N1', 'N2', 'N6', 'N9', 'going_out']);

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
  -- On the night of a planned outing both are held to its dock_by: one alert.
  select * into v_rule from nudge.rule where key = 'N1';
  v_slot := case when v_hold_at is not null
                 then case when p_now >= v_hold_at and p_now < v_hold_at + interval '5 minutes'
                           then to_char(v_hold_at at time zone 'Australia/Brisbane', 'HH24:MI') end
                 when v_time >= time '22:15' and v_time < time '22:20' then '22:15'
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
             case when v_hold_at is not null
                  then format('%s. When you''re home, dock the phone.', app._clock((v_hold_at at time zone 'Australia/Brisbane')::time))
                  when v_slot = '22:15' then v_rule.body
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

  -- N9: a tobacco or vaping purchase sighted in the last 10 minutes. Exempt
  -- from quiet hours and the budget. A second sighting of the same purchase
  -- (tap then alert) inside 15 minutes does not fire again.
  select * into v_rule from nudge.rule where key = 'N9';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) then
    insert into nudge.sent (rule_key, title, body, url, subscription_id, about_event_id, sent_at)
    select 'N9', v_rule.title, v_rule.body, v_rule.url, s.id, e.event_id, p_now
      from money.sightings e
      cross join ops.push_subscription s
     where e.kind in ('pay.tapped', 'bank.notified')
       and e.at > p_now - interval '10 minutes' and e.at <= p_now
       and e.direction = 'debit' and not e.declined
       and money.category_of(e.merchant) = 'tobacco_vaping'
       and s.revoked_at is null
       and s.user_id = v_owner
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'N9' and n.about_event_id = e.event_id and n.subscription_id = s.id)
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'N9' and n.subscription_id = s.id
                          and n.sent_at > p_now - interval '15 minutes');
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
  end if;

  -- N2: picked up between 11pm and 5am after the night's dock, and still off
  -- the charger ten minutes later. Once a night (the night is the day key).
  select * into v_rule from nudge.rule where key = 'N2';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) then
    select d.id, d.occurred_at into v_pickup
      from ledger.event d
     where d.kind = 'charger.disconnected'
       and d.occurred_at <= p_now - interval '10 minutes'
       and d.occurred_at >  p_now - interval '40 minutes'
       and ((d.occurred_at at time zone 'Australia/Brisbane')::time >= time '23:00'
            or (d.occurred_at at time zone 'Australia/Brisbane')::time < time '05:00')
       and exists (select 1 from ledger.event c
                    where c.kind = 'charger.connected'
                      and c.occurred_at < d.occurred_at
                      and c.occurred_at >= (v_day::timestamp + time '20:00') at time zone 'Australia/Brisbane')
       and not exists (select 1 from ledger.event c
                        where c.kind = 'charger.connected'
                          and c.occurred_at > d.occurred_at
                          and c.occurred_at <= d.occurred_at + interval '10 minutes')
     order by d.occurred_at desc
     limit 1;
    if found then
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, about_event_id, sent_at)
      select 'N2', v_rule.title,
             format('Phone is off the dock at %s. Dock it.',
                    lower(to_char(v_pickup.occurred_at at time zone 'Australia/Brisbane', 'FMHH12:MIam'))),
             v_rule.url, s.id, v_day::text || ' night', v_pickup.id, p_now
        from ops.push_subscription s
       where s.revoked_at is null
         and s.user_id = v_owner
         and not exists (select 1 from nudge.sent n
                          where n.rule_key = 'N2' and n.slot = v_day::text || ' night' and n.subscription_id = s.id);
      get diagnostics v_n = row_count;
      v_queued := v_queued + v_n;
    end if;
  end if;

  -- going_out: one alert before a planned night out, his line and a leave
  -- time. Outside the push cap (a night out is a live risk).
  select * into v_rule from nudge.rule where key = 'going_out';
  if found and v_rule.enabled and v_outing is not null and (v_rule.exempt_quiet or not v_quiet)
     and p_now >= (v_outing ->> 'alert_at')::timestamptz
     and p_now <  (v_outing ->> 'alert_at')::timestamptz + interval '5 minutes' then
    v_line := app._going_out_line(v_day, p_now);
    insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
    select 'going_out', v_line ->> 'title', v_line ->> 'body', v_rule.url, s.id, v_day::text || ' going_out', p_now
      from ops.push_subscription s
     where s.revoked_at is null
       and s.user_id = v_owner
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'going_out' and n.slot = v_day::text || ' going_out' and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
  end if;

  -- The push cap: ops.setting push_cap planned alerts a day (4), every rule
  -- but those in ops.setting push_exempt. One cause (a slot or an event)
  -- counts once however many devices it goes to.
  select v_cap - count(distinct (n.rule_key, coalesce(n.slot, n.about_event_id::text)))
    into v_budget
    from nudge.sent n
   where not (n.rule_key = any (v_exempt))
     and ((n.sent_at at time zone 'Australia/Brisbane') - interval '4 hours')::date = v_day;
  -- Sends kept for the higher rungs, each until it is sent or its slot has
  -- passed (blueprint 1, "How it decides"): the 9pm line (a promise falling
  -- due), the 11:00 reminder while the day that just ended is unanswered (his
  -- decision: the system reminds once) and the afternoon window (the risk
  -- window of weeks 1 and 2, B20). Every other capped alert sends only while
  -- the budget is above them; a kept rule may spend its own.
  select * into v_rule from nudge.rule where key = 'night_plan';
  v_res_nite := found and v_rule.enabled and v_live and v_outing is null
                and v_time >= time '04:00' and v_time < v_night_at + v_hold
                and not exists (select 1 from nudge.sent n where n.rule_key = 'night_plan' and n.slot like v_day::text || ' %');
  select * into v_aft from nudge.window where rule_key = 'window_afternoon';
  select * into v_rule from nudge.rule where key = 'window_afternoon';
  v_res_aft := found and v_rule.enabled and v_aft.rule_key is not null and v_live
               and v_qday between 1 and app._setting_int('window_days', 14)
               and v_time >= time '04:00' and v_time < v_aft.warn_at + v_hold
               and (v_outing is null or app._at(v_day, v_aft.warn_at) < (v_outing ->> 'alert_at')::timestamptz)
               and not exists (select 1 from nudge.sent n where n.rule_key = 'window_afternoon' and n.slot = v_day::text || ' window_afternoon');
  select * into v_rule from nudge.rule where key = 'clean_ask';
  if found and v_rule.enabled and v_time >= time '04:00' and v_time < time '11:05'
     and not exists (select 1 from nudge.sent n where n.rule_key = 'clean_ask' and n.slot = v_day::text || ' 11:00') then
    v_clean := app._clean(p_now);
    v_res_ask := coalesce((v_clean -> 'quit' ->> 'started')::boolean, false)
                 and coalesce(v_clean -> 'open_days', '[]'::jsonb) ? (v_day - 1)::text;
  end if;
  v_res_nite := coalesce(v_res_nite, false);
  v_res_aft  := coalesce(v_res_aft, false);
  v_res_ask  := coalesce(v_res_ask, false);
  v_reserve := v_res_nite::int + v_res_aft::int + v_res_ask::int;

  -- N3: 7:45am and no alarm stopped since 5am.
  select * into v_rule from nudge.rule where key = 'N3';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > v_reserve
     and v_time >= time '07:45' and v_time < time '07:50'
     and not exists (select 1 from ledger.event a
                      where a.kind = 'alarm.stopped'
                        and a.occurred_at >= (v_day::timestamp + time '05:00') at time zone 'Australia/Brisbane'
                        and a.occurred_at <= p_now) then
    insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
    select 'N3', v_rule.title, v_rule.body, v_rule.url, s.id, v_day::text || ' 07:45', p_now
      from ops.push_subscription s
     where s.revoked_at is null
       and s.user_id = v_owner
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'N3' and n.slot = v_day::text || ' 07:45' and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
    if v_n > 0 then v_budget := v_budget - 1; end if;
  end if;

  -- morning_card: 9:00, today's first block and the night. Never asks about
  -- last night: the alarm asked and clean_ask reminds once.
  -- Held 30 minutes after a craving, the slot stays open (held_slot_minutes)
  -- and it goes the first minute the silence ends; once a day.
  select * into v_rule from nudge.rule where key = 'morning_card';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_live and not v_recent and v_budget > v_reserve
     and v_time >= time '09:00' and v_time < time '09:00' + v_hold then
    v_line := app._morning_line(v_day, p_now, true);
    insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
    select 'morning_card', v_line ->> 'title', v_line ->> 'body', v_rule.url, s.id, v_day::text || ' 09:00', p_now
      from ops.push_subscription s
     where s.revoked_at is null
       and s.user_id = v_owner
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'morning_card' and n.slot = v_day::text || ' 09:00' and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
    if v_n > 0 then v_budget := v_budget - 1; end if;
  end if;

  -- N13: switched off on 10 December (the row decides). 9pm, unless the evening check-in is already in, or both substances
  -- already carry a clean mark for the day (the Clean screen is the evening
  -- path in the quit week). A mark counts for the day it names.
  select * into v_rule from nudge.rule where key = 'N13';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > v_reserve
     and v_time >= time '21:00' and v_time < time '21:05'
     and not coalesce((app._clean(p_now) ->> 'pre_quit')::boolean, true)
     and not exists (select 1 from ledger.event c
                      where c.kind = 'checkin.evening' and c.day_key = v_day and c.occurred_at <= p_now)
     and not (exists (select 1 from ledger.event m
                       where m.kind = 'clean.status' and m.occurred_at <= p_now
                         and m.payload ->> 'substance' = 'weed'
                         and coalesce(app._date(m.payload ->> 'date'), m.day_key) = v_day)
              and exists (select 1 from ledger.event m
                           where m.kind = 'clean.status' and m.occurred_at <= p_now
                             and m.payload ->> 'substance' in ('vape', 'nicotine')
                             and coalesce(app._date(m.payload ->> 'date'), m.day_key) = v_day)) then
    insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
    select 'N13', v_rule.title, v_rule.body, v_rule.url, s.id, v_day::text || ' 21:00', p_now
      from ops.push_subscription s
     where s.revoked_at is null
       and s.user_id = v_owner
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'N13' and n.slot = v_day::text || ' 21:00' and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
    if v_n > 0 then v_budget := v_budget - 1; end if;
  end if;

  -- clean_ask: 11:00, the day that just ended still unanswered, once the quit
  -- line exists. Once a day, inside the budget; then it waits (CLEAN_MODEL 7).
  select * into v_rule from nudge.rule where key = 'clean_ask';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > v_reserve - v_res_ask::int
     and v_time >= time '11:00' and v_time < time '11:05' then
    v_clean := app._clean(p_now);
    if coalesce((v_clean -> 'quit' ->> 'started')::boolean, false)
       and coalesce(v_clean -> 'open_days', '[]'::jsonb) ? (v_day - 1)::text then
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
      select 'clean_ask', v_rule.title, v_rule.body, v_rule.url, s.id, v_day::text || ' 11:00', p_now
        from ops.push_subscription s
       where s.revoked_at is null
         and s.user_id = v_owner
         and not exists (select 1 from nudge.sent n
                          where n.rule_key = 'clean_ask' and n.slot = v_day::text || ' 11:00' and n.subscription_id = s.id);
      get diagnostics v_n = row_count;
      v_queued := v_queued + v_n;
      if v_n > 0 then
        v_budget := v_budget - 1;
        if v_res_ask then v_reserve := v_reserve - 1; v_res_ask := false; end if;
      end if;
    end if;
  end if;

  -- cash_check: every ATM withdrawal or EFTPOS cash-out of the last week not
  -- asked about yet, under any of its sightings, raises one Inbox question.
  -- Not a push: no subscription, no budget, no quiet hours (CLEAN_MODEL 9).
  select * into v_rule from nudge.rule where key = 'cash_check';
  if found and v_rule.enabled then
    insert into nudge.question (rule_key, about_event_id, title, body, url, answers, asked_at)
    select 'cash_check', c.id, v_rule.title,
           format('Cash %s %s: what for?', to_char(c.amount, 'FM$999G999G990.00'),
                  case when c.timed then 'at ' || lower(to_char(c.at at time zone 'Australia/Brisbane', 'FMHH12:MIam'))
                       else 'on ' || to_char(c.day_key, 'FMDy FMDD Mon') end),
           v_rule.url,
           -- Normal or Not normal (blueprint B17); Not normal opens the slip form.
           app._cash_answers(c.id, c.at, c.day_key, c.timed),
           p_now
      from money.cash(v_day - 7, v_day, p_now) c
     where c.id is not null
       and not exists (select 1 from nudge.question q where q.rule_key = 'cash_check' and q.about_event_id = any (c.sources))
    on conflict (rule_key, about_event_id) do nothing;
    get diagnostics v_n = row_count;
    v_asked := v_asked + v_n;
  end if;

  -- The risk windows: quit days 1 to window_days from the quit line, up to
  -- window_max_per_day, never in quiet hours, none after a night out's
  -- alert. Held 30 minutes after a craving, a window's slot stays open
  -- (held_slot_minutes) and it goes the first minute the silence ends. A
  -- window sends only while the cap leaves the kept sends (the afternoon
  -- spends its own) and one for each later window ranked above it that has
  -- not been sent.
  if v_live and v_qday between 1 and app._setting_int('window_days', 14) and not v_recent and not v_quiet then
    for v_win in
      select w.rule_key, w.warn_at, w.rank, r.url
        from nudge.window w join nudge.rule r on r.key = w.rule_key
       where r.enabled and v_time >= w.warn_at and v_time < w.warn_at + v_hold
         and (v_outing is null or (app._at(v_day, w.warn_at) < (v_outing ->> 'alert_at')::timestamptz
                                   and p_now < (v_outing ->> 'alert_at')::timestamptz))
         and not exists (select 1 from nudge.sent n where n.rule_key = w.rule_key and n.slot = v_day::text || ' ' || w.rule_key)
       order by w.warn_at, w.rank
    loop
      select count(distinct n.rule_key) into v_wsent
        from nudge.sent n join nudge.window w2 on w2.rule_key = n.rule_key
       where n.slot = v_day::text || ' ' || n.rule_key;
      exit when v_wsent >= app._setting_int('window_max_per_day', 4);
      select count(*) into v_extra
        from nudge.window w3 join nudge.rule r3 on r3.key = w3.rule_key
       where r3.enabled and w3.rank < v_win.rank and w3.warn_at > v_win.warn_at
         and w3.rule_key <> 'window_afternoon'   -- already kept above
         and (v_outing is null or app._at(v_day, w3.warn_at) < (v_outing ->> 'alert_at')::timestamptz)
         and not exists (select 1 from nudge.sent n where n.rule_key = w3.rule_key and n.slot = v_day::text || ' ' || w3.rule_key);
      continue when v_budget <= v_reserve - (case when v_win.rule_key = 'window_afternoon' and v_res_aft then 1 else 0 end) + v_extra;
      v_line := app._window_line(v_win.rule_key, v_day, p_now);
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
      select v_win.rule_key, v_line ->> 'title', v_line ->> 'body', v_win.url, s.id, v_day::text || ' ' || v_win.rule_key, p_now
        from ops.push_subscription s
       where s.revoked_at is null
         and s.user_id = v_owner
         and not exists (select 1 from nudge.sent n
                          where n.rule_key = v_win.rule_key and n.slot = v_day::text || ' ' || v_win.rule_key and n.subscription_id = s.id);
      get diagnostics v_n = row_count;
      v_queued := v_queued + v_n;
      if v_n > 0 then
        v_budget := v_budget - 1;
        if v_win.rule_key = 'window_afternoon' and v_res_aft then v_reserve := v_reserve - 1; v_res_aft := false; end if;
      end if;
    end loop;
  end if;

  -- N7: Instagram plus TikTok reach 45 minutes today, then 60.
  select * into v_rule from nudge.rule where key = 'N7';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > v_reserve then
    select coalesce(sum(minutes), 0) into v_minutes from nudge.app_sessions(v_day, p_now);
    foreach v_slot in array (case when v_minutes >= 60 then array['45', '60']
                                  when v_minutes >= 45 then array['45']
                                  else '{}'::text[] end) loop
      exit when v_budget <= v_reserve;
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
      select 'N7', v_rule.title,
             case v_slot when '45' then '45 of 60 minutes used.'
                         else format('%s of 60 minutes used. That is the day''s allowance.', floor(v_minutes)) end,
             v_rule.url, s.id, v_day::text || ' ' || v_slot, p_now
        from ops.push_subscription s
       where s.revoked_at is null
         and s.user_id = v_owner
         and not exists (select 1 from nudge.sent n
                          where n.rule_key = 'N7' and n.slot = v_day::text || ' ' || v_slot and n.subscription_id = s.id);
      get diagnostics v_n = row_count;
      v_queued := v_queued + v_n;
      if v_n > 0 then v_budget := v_budget - 1; end if;
    end loop;
  end if;

  -- N14: a kind that has reported before and is silent longer than its gap,
  -- on the clock its registry row names (the bank feed by delivery). One per
  -- kind per day. Leaves a send for the 9pm line until it is sent, and the
  -- last one always.
  select * into v_rule from nudge.rule where key = 'N14';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) then
    for v_kind in
      select h.kind, h.gap_clock, h.silence
        from ops.feed_health(p_now) h
       where h.status = 'stale'
       order by h.kind
    loop
      exit when v_budget <= greatest(1, v_reserve);
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
      select 'N14', v_rule.title,
             case when v_kind.gap_clock = 'received'
                  then format('Nothing from the %s for %s hours. %s',
                              case v_kind.kind when 'txn.synced' then 'bank feed' else v_kind.kind || ' feed' end,
                              floor(extract(epoch from v_kind.silence) / 3600)::int,
                              case v_kind.kind when 'txn.synced' then 'Check PocketSmith.' else 'Check the feed.' end)
                  else format('No %s for %s hours. Check the automation.',
                              case v_kind.kind when 'charger.connected' then 'charger events'
                                               when 'alarm.stopped' then 'alarm events'
                                               when 'heartbeat' then 'heartbeat'
                                               when 'health.steps' then 'step counts'
                                               when 'app.opened' then 'app events'
                                               else v_kind.kind || ' events' end,
                              floor(extract(epoch from v_kind.silence) / 3600)::int) end,
             v_rule.url, s.id, v_day::text || ' ' || v_kind.kind, p_now
        from ops.push_subscription s
       where s.revoked_at is null
         and s.user_id = v_owner
         and not exists (select 1 from nudge.sent n
                          where n.rule_key = 'N14' and n.slot = v_day::text || ' ' || v_kind.kind and n.subscription_id = s.id);
      get diagnostics v_n = row_count;
      v_queued := v_queued + v_n;
      if v_n > 0 then v_budget := v_budget - 1; end if;
    end loop;
  end if;

  -- night_plan: at night_message_time, tonight's dock and tomorrow's plan.
  -- Nothing to tap. Not on a night out (its own alert covers the night).
  -- Held 30 minutes after a craving, its slot stays open and it goes the
  -- first minute the silence ends.
  select * into v_rule from nudge.rule where key = 'night_plan';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_live and v_outing is null and not v_recent
     and v_budget > v_reserve - v_res_nite::int and v_time >= v_night_at and v_time < v_night_at + v_hold then
    v_line := app._night_plan_line(v_day, p_now);
    insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
    select 'night_plan', v_line ->> 'title', v_line ->> 'body', v_rule.url, s.id,
           v_day::text || ' ' || to_char(date '2000-01-01' + v_night_at, 'HH24:MI'), p_now
      from ops.push_subscription s
     where s.revoked_at is null
       and s.user_id = v_owner
       and not exists (select 1 from nudge.sent n
                        where n.rule_key = 'night_plan' and n.slot like v_day::text || ' %' and n.subscription_id = s.id);
    get diagnostics v_n = row_count;
    v_queued := v_queued + v_n;
    if v_n > 0 then v_budget := v_budget - 1; end if;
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

  -- N2: docked within 10 minutes.
  update nudge.sent n
     set acted_at = (select min(c.occurred_at) from ledger.event c
                      where c.kind = 'charger.connected'
                        and c.occurred_at > n.sent_at and c.occurred_at <= n.sent_at + interval '10 minutes')
   where n.rule_key = 'N2' and n.acted_at is null
     and exists (select 1 from ledger.event c
                  where c.kind = 'charger.connected'
                    and c.occurred_at > n.sent_at and c.occurred_at <= n.sent_at + interval '10 minutes');
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- N3: the alarm stopped or the morning check-in came within 30 minutes.
  update nudge.sent n
     set acted_at = (select min(a.occurred_at) from ledger.event a
                      where a.kind in ('alarm.stopped', 'checkin.morning')
                        and a.occurred_at > n.sent_at and a.occurred_at <= n.sent_at + interval '30 minutes')
   where n.rule_key = 'N3' and n.acted_at is null
     and exists (select 1 from ledger.event a
                  where a.kind in ('alarm.stopped', 'checkin.morning')
                    and a.occurred_at > n.sent_at and a.occurred_at <= n.sent_at + interval '30 minutes');
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- N9: a slip or a clean mark within 2 hours.
  update nudge.sent n
     set acted_at = (select min(a.occurred_at) from ledger.event a
                      where a.kind in ('slip.logged', 'clean.status')
                        and a.occurred_at > n.sent_at and a.occurred_at <= n.sent_at + interval '2 hours')
   where n.rule_key = 'N9' and n.acted_at is null
     and exists (select 1 from ledger.event a
                  where a.kind in ('slip.logged', 'clean.status')
                    and a.occurred_at > n.sent_at and a.occurred_at <= n.sent_at + interval '2 hours');
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- N13: the evening check-in or a clean mark before 4am.
  update nudge.sent n
     set acted_at = (select min(a.occurred_at) from ledger.event a
                      where a.kind in ('checkin.evening', 'clean.status')
                        and a.occurred_at > n.sent_at
                        and a.occurred_at < ((split_part(n.slot, ' ', 1)::date + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane')
   where n.rule_key = 'N13' and n.acted_at is null
     and exists (select 1 from ledger.event a
                  where a.kind in ('checkin.evening', 'clean.status')
                    and a.occurred_at > n.sent_at
                    and a.occurred_at < ((split_part(n.slot, ' ', 1)::date + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane');
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- N7: the day ended with no further session over 5 minutes.
  update nudge.sent n
     set acted_at = ((split_part(n.slot, ' ', 1)::date + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane'
   where n.rule_key = 'N7' and n.acted_at is null
     and p_now >= ((split_part(n.slot, ' ', 1)::date + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane'
     and not exists (select 1 from nudge.app_sessions(split_part(n.slot, ' ', 1)::date,
                                                     ((split_part(n.slot, ' ', 1)::date + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane') x
                      where x.started_at > n.sent_at and x.minutes > 5);
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- N14: the kind reported again (delivered again, for a feed measured by
  -- delivery; for the bank feed a successful pull after the alert counts too).
  update nudge.sent n
     set acted_at = a.at
    from (select n2.id,
                 least((select min(case k.gap_clock when 'received' then e.received_at else e.occurred_at end)
                          from ledger.event e join ledger.event_kind k on k.kind = e.kind
                         where e.kind = split_part(n2.slot, ' ', 2)
                           and (case k.gap_clock when 'received' then e.received_at else e.occurred_at end) > n2.sent_at
                           and (case k.gap_clock when 'received' then e.received_at else e.occurred_at end) <= p_now),
                       (select h.last_pull_at from ops.feed_health(p_now) h
                         where h.kind = split_part(n2.slot, ' ', 2) and h.last_pull_at > n2.sent_at)) as at
            from nudge.sent n2
           where n2.rule_key = 'N14' and n2.acted_at is null) a
   where n.id = a.id and a.at is not null;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- clean_ask: the day it asked about was answered (a clean mark or a slip for
  -- that day) after it was sent.
  update nudge.sent n
     set acted_at = a.at
    from (select n2.id,
                 (select min(e.occurred_at) from ledger.event e
                   where e.kind in ('clean.status', 'slip.logged')
                     and e.occurred_at > n2.sent_at and e.occurred_at <= p_now
                     and coalesce(app._date(e.payload ->> 'date'), e.day_key) = split_part(n2.slot, ' ', 1)::date - 1) as at
            from nudge.sent n2
           where n2.rule_key = 'clean_ask' and n2.acted_at is null) a
   where n.id = a.id and a.at is not null;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- going_out: docked after the alert, by the outing's dock_by.
  update nudge.sent n
     set acted_at = a.at
    from (select n2.id,
                 (select min(c.occurred_at) from ledger.event c
                   where c.kind = 'charger.connected' and c.occurred_at > n2.sent_at and c.occurred_at <= p_now
                     and c.occurred_at <= coalesce((app._outing(split_part(n2.slot, ' ', 1)::date) ->> 'dock_by_at')::timestamptz,
                                                   n2.sent_at + interval '6 hours')) as at
            from nudge.sent n2
           where n2.rule_key = 'going_out' and n2.acted_at is null) a
   where n.id = a.id and a.at is not null;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- morning_card: a block of the day's plan marked done before 1pm.
  update nudge.sent n
     set acted_at = a.at
    from (select n2.id,
                 (select min(b.occurred_at) from ledger.event b
                   where b.kind = 'plan.block_done' and b.day_key = split_part(n2.slot, ' ', 1)::date
                     and b.occurred_at > n2.sent_at and b.occurred_at <= p_now
                     and b.occurred_at < app._at(split_part(n2.slot, ' ', 1)::date, time '13:00')) as at
            from nudge.sent n2
           where n2.rule_key = 'morning_card' and n2.acted_at is null) a
   where n.id = a.id and a.at is not null;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- A window: a block marked done, or a craving logged in the window that
  -- passed, after the alert and before the window ends.
  update nudge.sent n
     set acted_at = a.at
    from (select n2.id,
                 (select min(x.at) from (
                    select b.occurred_at as at from ledger.event b
                     where b.kind = 'plan.block_done' and b.day_key = split_part(n2.slot, ' ', 1)::date
                       and b.occurred_at > n2.sent_at
                       and b.occurred_at < app._at(split_part(n2.slot, ' ', 1)::date, w.span_to)
                    union all
                    select r.occurred_at from ledger.event c
                      join ledger.event r on r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = c.id::text
                                         and (r.payload ->> 'passed')::boolean
                     where c.kind = 'craving.logged' and c.occurred_at > n2.sent_at
                       and c.occurred_at < app._at(split_part(n2.slot, ' ', 1)::date, w.span_to)) x
                   where x.at <= p_now) as at
            from nudge.sent n2 join nudge.window w on w.rule_key = n2.rule_key
           where n2.acted_at is null) a
   where n.id = a.id and a.at is not null;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- night_plan: docked by 10:30pm and still docked then (the latest charger
  -- event from 6pm to 10:30pm is a connect). Decided once 10:30pm has passed.
  update nudge.sent n
     set acted_at = greatest(a.at, a.sent_at)
    from (select n2.id, n2.sent_at,
                 (select case when c.kind = 'charger.connected' then c.occurred_at end
                    from ledger.event c
                   where c.kind in ('charger.connected', 'charger.disconnected')
                     and c.occurred_at >= app._at(split_part(n2.slot, ' ', 1)::date, time '18:00')
                     and c.occurred_at <= app._at(split_part(n2.slot, ' ', 1)::date, time '22:30')
                   order by c.occurred_at desc, c.received_at desc limit 1) as at
            from nudge.sent n2
           where n2.rule_key = 'night_plan' and n2.acted_at is null
             and p_now >= app._at(split_part(n2.slot, ' ', 1)::date, time '22:30')) a
   where n.id = a.id and a.at is not null;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- cash_check: answered with one tap.
  update nudge.question q
     set acted_at = e.occurred_at, answer_event_id = e.id
    from ledger.event e
   where q.rule_key = 'cash_check' and q.acted_at is null
     and e.kind = 'cash.explained' and e.occurred_at <= p_now
     and e.payload ->> 'txn_event_id' = q.about_event_id::text;
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- Alerts not sent within 20 minutes of being queued are retired, never sent late.
  update nudge.sent
     set attempted_at = p_now, delivered = false
   where attempted_at is null and sent_at <= p_now - interval '20 minutes';

  insert into ops.setting (key, value) values ('rules_last_tick', p_now::text)
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return jsonb_build_object('at', p_now, 'local', v_local, 'quiet', v_quiet, 'queued', v_queued, 'asked', v_asked, 'acted', v_acted,
                            'owner_set', v_owner is not null, 'budget_left', v_budget, 'cap', v_cap, 'reserve', v_reserve,
                            'quit_day', v_qday, 'live', v_live);
end
$$;
revoke all on function nudge.tick(timestamptz) from public, anon, authenticated;

-- End of the day layer.
