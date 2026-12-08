-- David's why line, in full, on the craving card and the Clean screen.
-- Only the literal changes; both bodies are otherwise those of 20261208140000.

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
        'title', 'Remember your potential. God''s watching.',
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
    'why_line', 'Remember your potential. God''s watching.',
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
