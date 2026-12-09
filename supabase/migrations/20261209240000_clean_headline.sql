-- Clean's headline (DECISIONS "9 Dec (premortem decisions, David)" point 2):
-- the big number is total confirmed clean days, with "answered N of M" beside
-- it as a number he beats; weed and nicotine run separately, each restarting
-- at 1 after its own slip (both are still slips); the current run, restarting
-- at 1 after any slip, sits below. With it:
--   slip.logged gains substance "nicotine". "vape" is nicotine, "weed" and
--     "other" are weed, and "unknown" or no substance (the morning "Slipped"
--     does not ask which) ends both runs until it is named: unmeasured is
--     never a pass;
--   a use after the last use and before Day 1 (a timed slip between the
--     first last use and the 4am that starts Day 1) is a later last use: it
--     is listed with the slips (after_last_use) and the 72 hours restart
--     from it. A slip named only by its day ("Last night") on the last-use
--     day, logged after the last use, is one too, time unknown: its 72 hours
--     run from the end of that day (4am);
--   slip.logged gains time_known: true when the app sent the slip's own time
--     with it ("Just now" sends the moment the form opened and that 4am day;
--     /api/record writes the key). A slip's time is known when it has no
--     date or carries time_known; "named" means a date with no time;
--   the out list, shown on Clean on the night of the last use only (the
--     4am day the first "Last one done" line was stated), never again;
--   the reward menu: three options each for 72 hours, 30 and 90 clean days,
--     rows in ops.reward_option with a rough price (estimated) and the day it
--     was priced; a pick is a reward.picked ledger line (app.pick_reward), the
--     latest per rung wins, and a swap supersedes the pick before it;
--   the reward clock in app._clean: the 72-hour mark from the last use in
--     the quit.started line (or from the slip that restarted the run inside
--     the first 72 hours), and the earliest day each of the 30th and 90th
--     clean days can be.
-- Re-created whole from their latest bodies in 20261209220000_clean_model.sql,
-- with the edits named above each: app._clean (line 249) and
-- app.clean_summary (line 381). Every key they returned is kept, so Today,
-- the reply channel and the tick (which read app._clean) are unchanged.
-- app.today_summary, ledger.reply, app.record and nudge.tick are not touched.

-- ---------------------------------------------------------------------------
-- Kinds.
update ledger.event_kind
   set payload_schema = jsonb_set(jsonb_set(payload_schema, '{properties,substance}',
                                            '{"enum":["weed","nicotine","vape","other","unknown"]}'),
                                  '{properties,time_known}', '{"type":"boolean"}'),
       note = 'Any weed in any form and any nicotine in any form is a slip. substance: weed or nicotine; '
              || 'vape reads as nicotine, other as weed, unknown or none as both until named'
 where kind = 'slip.logged';

insert into ledger.event_kind (kind, area, default_tier, sources, payload_schema, expected_gap, note) values
('reward.picked', 'clean', 'self_reported', '{app}',
  jsonb_build_object('type', 'object', 'required', to_jsonb(array['rung', 'option', 'title']),
    'properties', '{"rung":{"enum":["72h","day30","day90"]},
      "option":{"type":"string","pattern":"^[a-z0-9_]{1,40}$"},
      "title":{"type":"string","minLength":1,"maxLength":120},
      "price_aud":{"type":"integer","minimum":0,"maximum":100000},
      "priced_on":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"},
      "client":{"enum":["iphone","mac","other"]}}'::jsonb),
  null, 'His reward for a rung, picked from the menu on Clean (one tap). The latest line per rung is the pick; a swap supersedes the one before. The price is the rough estimate shown when he picked')
on conflict (kind) do update set payload_schema = excluded.payload_schema, sources = excluded.sources, note = excluded.note,
                                 area = excluded.area, default_tier = excluded.default_tier;

-- ---------------------------------------------------------------------------
-- Settings. The day the bag of old gear leaves the house (his date, 9 Dec).
insert into ops.setting (key, value) values ('devices_out_date', '2026-12-14')
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- The reward menu: rows, so Claude can re-price, swap or retire an option
-- without code. Experiences and short trips (DECISIONS 9 Dec, decision 6).
-- Prices are rough estimates in dollars, marked estimated on screen with the
-- day they were set. A retired option leaves the menu; a pick of it stays.
create table if not exists ops.reward_option (
  rung        text not null check (rung in ('72h', 'day30', 'day90')),
  key         text not null check (key ~ '^[a-z0-9_]{1,40}$'),
  title       text not null check (length(title) between 1 and 120),
  price_aud   integer not null check (price_aud between 0 and 100000),
  priced_on   date not null,
  sort        integer not null default 0,
  retired_at  timestamptz,
  primary key (rung, key)
);
comment on table ops.reward_option is 'The reward menu on Clean: three live options per rung (72 hours, 30 and 90 clean days). price_aud is a rough estimate (estimated tier) as of priced_on.';
alter table ops.reward_option enable row level security;
revoke all on ops.reward_option from public, anon, authenticated;

insert into ops.reward_option (rung, key, title, price_aud, priced_on, sort) values
  ('72h',   'dinner',   'A good dinner out, somewhere new',          150,  '2026-12-09', 1),
  ('72h',   'straddie', 'A day on Straddie: ferry, beach, lunch',    120,  '2026-12-09', 2),
  ('72h',   'float',    'A float and a massage',                     180,  '2026-12-09', 3),
  ('day30', 'byron',    'Two nights in Byron Bay',                   700,  '2026-12-09', 1),
  ('day30', 'noosa',    'Two nights in Noosa',                       600,  '2026-12-09', 2),
  ('day30', 'sydney',   'A weekend in Sydney: flights, two nights',  900,  '2026-12-09', 3),
  ('day90', 'bali',     'A week in Bali',                            2200, '2026-12-09', 1),
  ('day90', 'fiji',     'Five nights in Fiji',                       2800, '2026-12-09', 2),
  ('day90', 'tokyo',    'A week in Tokyo',                           3500, '2026-12-09', 3)
on conflict (rung, key) do nothing;

-- ---------------------------------------------------------------------------
-- The clean count, one pure function of the ledger and the clock, read by
-- Clean, Today, the reply channel and the tick. Lines count when stated by
-- p_now (five minutes of phone-clock skew allowed, as ingest allows).
--
-- Each day from Day 1 to today is one of:
--   slipped    a slip.logged, or a clean.status with clean false, lands on it
--              (the day it names, else the 4am day of its time) and no
--              correction names it (CLEAN_MODEL 5, 6);
--   today      today, not slipped: still running, never confirmed;
--   confirmed  both substances marked clean (or one "both" mark) by lines
--              written after the day ended (CLEAN_MODEL 3);
--   open       none of these: unanswered. It holds the count (CLEAN_MODEL 4).
-- The run starts the day after the last slip, never before the current Day
-- 1. The days, the total confirmed, the longest run and the open days count
-- from the first Day 1: a later quit.started moves only the current run's
-- Day 1, and its last-use day is a slip day (seventh pass, C). day is null
-- before Day 1 and on a slip day, never 0. Between midnight and 4am the day
-- before today's 4am day is named by its date, never "Last night" (that is
-- the night still running).
--
-- Clean headline (this migration), added keys only:
--   headline  confirmed (the total confirmed clean days, the big number) and
--             answered of "of": the days that have ended since the first
--             Day 1 that hold an answer (confirmed or slipped);
--   runs      weed and nicotine, each from the day after its own last slip,
--             never before the current Day 1. A slip reads as nicotine when
--             it says nicotine or vape, as weed when it says weed or other,
--             and as both when a "both" mark said slipped or it names no
--             substance ("unknown" or none) until a named line replaces it.
--             Any slip still ends the current run (day, run_start) and the
--             day is still a slip day;
--   rungs     the reward clock: 72h (the first 72 hours with no slip in
--             them, from the first last use or from a slip that restarted the
--             run: its own time, or 4am the next day when only its day is
--             known; a day-only slip breaks 72 hours its 4am day overlaps), day30 and day90 (reached_on, the 30th or 90th confirmed
--             day; else earliest, the first day it can be if every day from
--             today is clean and the open days are answered, or answer_open
--             when answering the open days alone would reach it).
create or replace function app._clean(p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with q as (
    select app._quit(p_now) as j
  ),
  -- day1: the current run's Day 1 (the latest line). base: the first Day 1,
  -- where the history starts (seventh pass, C). small: after midnight and
  -- before 4am, when the day that ended at the last 4am is not "last night".
  p as (
    select app._day_key(p_now) as today, ((select j from q) ->> 'day1')::date as day1,
           coalesce(((select j from q) ->> 'first_day1')::date, ((select j from q) ->> 'day1')::date) as base,
           p_now + interval '5 minutes' as seen,
           (p_now at time zone 'Australia/Brisbane')::time < time '04:00' as small
  ),
  voided as (
    select s.supersedes as id from ledger.event s, p
     where s.supersedes is not null and s.occurred_at <= p.seen
  ),
  -- sub: the run a slip ends (Clean headline). named: only its day is known,
  -- a date with no time. A line with a date and time_known (the form's "Just
  -- now", which sends the moment it opened) has its own time.
  slips as (
    select e.id, e.kind, e.occurred_at, e.payload ->> 'substance' as substance,
           coalesce(app._date(e.payload ->> 'date'), e.day_key) as day,
           case when e.payload ->> 'substance' in ('nicotine', 'vape') then 'nicotine'
                when e.payload ->> 'substance' in ('weed', 'other') then 'weed'
                -- "both", "unknown" or none: unmeasured is never a pass.
                else 'both' end as sub,
           app._date(e.payload ->> 'date') is not null
             and not coalesce(e.payload -> 'time_known' = 'true'::jsonb, false) as named
      from ledger.event e, p
     where e.occurred_at <= p.seen
       and (e.kind = 'slip.logged' or (e.kind = 'clean.status' and e.payload ->> 'clean' = 'false'))
       and not exists (select 1 from voided v where v.id = e.id)
    -- A later quit.started names a last use on or after the first Day 1: that
    -- day was a use day, so it is slipped, and the run restarts after it. A
    -- line a later one moved back to an earlier last use was a mistake, not a
    -- use (seventh pass, C).
    union all
    select l.id, l.kind, app._ts(l.payload ->> 'last_use_at'), null::text, app._day_key(app._ts(l.payload ->> 'last_use_at')),
           'weed', false
      from ledger.event l, p
     where l.kind = 'quit.started' and l.occurred_at <= p.seen
       and app._ts(l.payload ->> 'last_use_at') is not null
       and p.base is not null and app._day_key(app._ts(l.payload ->> 'last_use_at')) >= p.base
       -- A voided line (eighth pass) names no use.
       and not exists (select 1 from ledger.event v
                        where v.supersedes = l.id and v.kind <> 'quit.started' and v.occurred_at <= p.seen)
       and not exists (select 1 from ledger.event l2
                        where l2.kind = 'quit.started' and l2.occurred_at <= p.seen
                          and (l2.occurred_at, l2.received_at, l2.id) > (l.occurred_at, l.received_at, l.id)
                          and app._ts(l2.payload ->> 'last_use_at') < app._ts(l.payload ->> 'last_use_at')
                          and not exists (select 1 from ledger.event v2
                                           where v2.supersedes = l2.id and v2.kind <> 'quit.started' and v2.occurred_at <= p.seen))
  ),
  marks as (
    select coalesce(app._date(e.payload ->> 'date'), e.day_key) as day, e.payload ->> 'substance' as substance, e.occurred_at
      from ledger.event e, p
     where e.kind = 'clean.status' and e.payload ->> 'clean' = 'true' and e.occurred_at <= p.seen
       and not exists (select 1 from voided v where v.id = e.id)
  ),
  confirmed_days as (
    select m.day from marks m
     where m.occurred_at >= app._at(m.day + 1, time '04:00')
     group by m.day
    having bool_or(m.substance = 'both') or (bool_or(m.substance = 'weed') and bool_or(m.substance = 'vape'))
  ),
  days as (
    select g::date as day
      from p, generate_series(p.base::timestamp, p.today::timestamp, interval '1 day') g
     where p.base is not null and p.base <= p.today
  ),
  status as (
    select d.day,
           case when exists (select 1 from slips s where s.day = d.day) then 'slipped'
                when d.day = (select today from p) then 'today'
                when exists (select 1 from confirmed_days c where c.day = d.day) then 'confirmed'
                else 'open' end as state
      from days d
  ),
  run as (
    select case when p.day1 is null then null
                else greatest(p.day1, coalesce((select max(s.day) + 1 from status s where s.state = 'slipped'), p.day1)) end as start
      from p
  ),
  islands as (
    select count(*) as n
      from (select day, day - (row_number() over (order by day))::int as g from status where state <> 'slipped') x
     group by g
  ),
  -- The slips the count reads: those from the first Day 1 to today, and a
  -- timed slip after the first last use but before Day 1 (the night of the
  -- last use, before 4am): a later last use, kept so the 72 hours restart
  -- from it and Clean lists it. A slip named only by its day ("Last night"
  -- the next morning) on the last-use day, logged after the last use, is a
  -- later last use too, time unknown (finding 4); one logged before it was
  -- that use.
  kept_slips as (
    select s.*, s.day < p.base as after_last_use from slips s, p
     where p.base is not null and s.day <= p.today
       and (s.day >= p.base
            or (s.kind = 'slip.logged' and not s.named
                and s.occurred_at > ((select j from q) ->> 'first_last_use_at')::timestamptz)
            or (s.kind = 'slip.logged' and s.named
                and s.day = app._day_key(((select j from q) ->> 'first_last_use_at')::timestamptz)
                and s.occurred_at > ((select j from q) ->> 'first_last_use_at')::timestamptz))
  ),
  ask as (
    select max(day) as day from status where state = 'open'
  ),
  -- Clean headline: the two runs, each from the day after its own last slip.
  runs as (
    select x.sub,
           case when p.day1 is null then null
                else greatest(p.day1, coalesce((select max(k.day) + 1 from kept_slips k where k.sub in (x.sub, 'both')), p.day1)) end as start,
           (select max(k.day) from kept_slips k where k.sub in (x.sub, 'both')) as last_slip_day
      from (values ('weed'), ('nicotine')) x(sub), p
  ),
  -- The days that have ended since the first Day 1, and those answered.
  tally as (
    select count(*) filter (where s.state = 'confirmed') as confirmed,
           count(*) filter (where s.state in ('confirmed', 'slipped') and s.day < p.today) as answered,
           count(*) filter (where s.day < p.today) as answerable,
           count(*) filter (where s.state = 'open') as open,
           coalesce(bool_or(s.day = p.today and s.state = 'today'), false) as today_counts
      from p left join status s on true
     group by p.today
  ),
  -- The 72-hour mark: from the first last use, or from each slip day (its
  -- latest timed slip, or 4am the next day when only the day is known). The
  -- first start with no slip day in its 72 hours decides it. The first
  -- start's own day is the last-use day, so a day-only slip kept on it
  -- breaks it.
  starts as (
    select ((select j from q) ->> 'first_last_use_at')::timestamptz as at,
           app._day_key(((select j from q) ->> 'first_last_use_at')::timestamptz) as from_day
      from p
     where p.base is not null and coalesce(((select j from q) ->> 'started')::boolean, false)
       and (select j from q) ->> 'first_last_use_at' is not null
    union all
    select max(case when k.named then app._at(k.day + 1, time '04:00') else k.occurred_at end), k.day + 1
      from kept_slips k
     where coalesce(((select j from q) ->> 'started')::boolean, false)
     group by k.day
  ),
  -- A slip with its own time breaks the 72 hours when it falls inside them; a
  -- slip known only by its day, when that 4am day overlaps them.
  h72 as (
    select s.at, s.at + interval '72 hours' as due
      from starts s
     where s.at is not null
       and not exists (select 1 from kept_slips k
                        where case when k.named
                                   then k.day >= s.from_day
                                        and app._at(k.day, time '04:00') < s.at + interval '72 hours'
                                        and app._at(k.day + 1, time '04:00') > s.at
                                   else k.occurred_at > s.at and k.occurred_at < s.at + interval '72 hours' end)
     order by s.at
     limit 1
  ),
  -- The 30th and 90th confirmed days.
  confirmed_list as (
    select s.day, row_number() over (order by s.day) as n from status s where s.state = 'confirmed'
  ),
  goals as (
    select g.key, g.n,
           (select c.day from confirmed_list c where c.n = g.n) as reached_on,
           (g.n - t.confirmed - t.open)::int as still
      from (values ('day30', 30), ('day90', 90)) g(key, n), tally t
  )
  select jsonb_build_object(
    'day_key', p.today,
    'quit', q.j,
    'day1', p.day1,
    'first_day1', p.base,
    'pre_quit', p.base is null or p.today < p.base,
    'days_to_quit', case when p.base > p.today then p.base - p.today else 0 end,
    'run_start', case when p.base <= p.today then r.start end,
    'day', case when p.base <= p.today and r.start <= p.today then p.today - r.start + 1 end,
    'day_tier', 'derived',
    'slipped_today', exists (select 1 from status s where s.day = p.today and s.state = 'slipped'),
    'last_slip', (select jsonb_build_object('id', k.id, 'kind', k.kind, 'at', k.occurred_at, 'day', k.day, 'substance', k.substance,
                                            'run', k.sub, 'after_last_use', k.after_last_use)
                    from kept_slips k order by k.occurred_at desc limit 1),
    'confirmed', (select count(*) from status s where s.state = 'confirmed' and s.day >= r.start),
    'confirmable', case when p.base <= p.today then greatest(0, p.today - r.start) else 0 end,
    'confirmed_tier', 'self_reported',
    'confirmed_total', (select count(*) from status s where s.state = 'confirmed'),
    'slip_days', (select count(*) from status s where s.state = 'slipped'),
    'longest_run', coalesce((select max(n) from islands), 0),
    'open_days', coalesce((select jsonb_agg(s.day order by s.day desc) from status s where s.state = 'open'), '[]'::jsonb),
    'slips', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'kind', k.kind, 'at', k.occurred_at, 'day', k.day,
                                                           'substance', k.substance, 'run', k.sub,
                                                           'after_last_use', k.after_last_use) order by k.occurred_at desc)
                         from (select * from kept_slips order by occurred_at desc limit 10) k), '[]'::jsonb),
    'ask', (select case when a.day is null then null else jsonb_build_object(
              'day', a.day,
              'question', case when a.day = p.today - 1 and not p.small then 'Last night clean?'
                               else format('%s clean?', to_char(a.day, 'FMDy FMDD Mon')) end,
              'answers', jsonb_build_array(
                jsonb_build_object('label', 'Clean', 'kind', 'clean.status',
                                   'payload', jsonb_build_object('substance', 'both', 'clean', true, 'date', a.day, 'via', 'ask')),
                jsonb_build_object('label', 'Slipped', 'kind', 'slip.logged',
                                   'payload', jsonb_build_object('substance', 'unknown', 'date', a.day, 'via', 'ask')))) end
              from ask a),
    'headline', (select jsonb_build_object('confirmed', t.confirmed, 'tier', 'self_reported',
                                           'answered', t.answered, 'of', t.answerable, 'answered_tier', 'self_reported',
                                           'open', t.open)
                   from tally t),
    'runs', (select jsonb_object_agg(x.sub, jsonb_build_object(
                      'start', case when p.base <= p.today then x.start end,
                      'day', case when p.base <= p.today and x.start <= p.today then p.today - x.start + 1 end,
                      'slipped_today', coalesce(x.last_slip_day = p.today, false),
                      'last_slip_day', x.last_slip_day,
                      'tier', 'derived'))
               from runs x),
    'rungs', jsonb_build_object(
      '72h', (select jsonb_build_object('from', h.at, 'due', h.due, 'reached', p_now >= h.due, 'tier', 'derived') from h72 h),
      'day30', (select jsonb_build_object(
                  'goal', g.n, 'reached', g.reached_on is not null, 'reached_on', g.reached_on,
                  'earliest', case when g.reached_on is not null or p.base is null
                                        or not coalesce((q.j ->> 'started')::boolean, false) then null
                                   when p.today < p.base then p.base + g.n - 1
                                   when g.still >= 1 then p.today + g.still - (case when t.today_counts then 1 else 0 end) end,
                  'answer_open', g.reached_on is null and p.base is not null and p.today >= p.base and g.still < 1,
                  'tier', 'derived')
                  from goals g, tally t where g.key = 'day30'),
      'day90', (select jsonb_build_object(
                  'goal', g.n, 'reached', g.reached_on is not null, 'reached_on', g.reached_on,
                  'earliest', case when g.reached_on is not null or p.base is null
                                        or not coalesce((q.j ->> 'started')::boolean, false) then null
                                   when p.today < p.base then p.base + g.n - 1
                                   when g.still >= 1 then p.today + g.still - (case when t.today_counts then 1 else 0 end) end,
                  'answer_open', g.reached_on is null and p.base is not null and p.today >= p.base and g.still < 1,
                  'tier', 'derived')
                  from goals g, tally t where g.key = 'day90'))
  )
  from p, q, run r
$$;
revoke all on function app._clean(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The Clean screen (CLEAN_MODEL 1 to 5, 10). The clean count from app._clean,
-- today's marks (clean so far), today's cravings tagged pre-quit before Day 1,
-- the craving record from Day 1, and the craving an alert points at.
-- quit_date and days_to_quit are kept for older pages, read from app._quit.
-- Clean headline (this migration), added keys only:
--   out_list  the night of the last use only: the 4am day the earliest
--             "Last one done" line not voided was stated, while that day is
--             not past the current Day 1. Null on every other day, so the
--             screen never names it again;
--   rewards   the three rungs in order, each with the reward clock from
--             app._clean, its live menu options (price estimated, with the
--             day priced) and his pick (the latest reward.picked line for
--             the rung, self-reported, the price as shown when he picked).
create or replace function app.clean_summary(p_craving uuid default null, p_now timestamptz default now()) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with c as (
    select app._clean(p_now) as j
  ),
  p as (
    select app._day_key(p_now) as today, ((select j from c) ->> 'day1')::date as day1,
           ((select j from c) ->> 'first_day1')::date as base, p_now + interval '5 minutes' as seen
  ),
  -- The latest mark per substance for a day decides that day's "clean so
  -- far". A "both" mark answers for weed and nicotine.
  marks as (
    select distinct on (m.day, m.substance) m.day, m.substance, m.clean
      from (select coalesce(app._date(e.payload ->> 'date'), e.day_key) as day, x.substance,
                   (e.payload ->> 'clean')::boolean as clean, e.occurred_at, e.received_at
              from ledger.event e, p,
                   lateral unnest(case e.payload ->> 'substance' when 'both' then array['weed', 'vape']
                                                                 else array[e.payload ->> 'substance'] end) as x(substance)
             where e.kind = 'clean.status' and e.occurred_at <= p.seen) m
     order by m.day, m.substance, m.occurred_at desc, m.received_at desc
  ),
  cravings as (
    select c.id, c.occurred_at, c.day_key, c.payload ->> 'need' as need, (c.payload ->> 'intensity')::int as intensity,
           r.id as resolved_id, (r.payload ->> 'passed')::boolean as passed, r.payload ->> 'replacement' as replacement,
           r.occurred_at as resolved_at,
           -- Before the first Day 1 (seventh pass, C: a later quit line never re-tags them).
           (p.base is null or c.day_key < p.base) as pre_quit
      from ledger.event c
     cross join p
      left join lateral (select * from ledger.event r
                          where r.kind = 'craving.resolved' and r.payload ->> 'craving_id' = c.id::text
                          order by r.occurred_at desc, r.received_at desc limit 1) r on true
     where c.kind = 'craving.logged'
  ),
  -- The night of the last use: the day the earliest line not voided was said.
  said as (
    select min(e.occurred_at) as at
      from ledger.event e, p
     where e.kind = 'quit.started' and e.occurred_at <= p.seen
       and app._ts(e.payload ->> 'last_use_at') is not null
       and not exists (select 1 from ledger.event v
                        where v.supersedes = e.id and v.kind <> 'quit.started' and v.occurred_at <= p.seen)
  ),
  out_night as (
    select coalesce(((select j from c) -> 'quit' ->> 'started')::boolean, false)
           and app._day_key(s.at) = p.today and p.day1 is not null and p.today <= p.day1 as shown,
           (select app._date(value) from ops.setting where key = 'devices_out_date') as bag_day
      from said s, p
  ),
  picks as (
    select distinct on (e.payload ->> 'rung') e.payload ->> 'rung' as rung, e.id, e.occurred_at, e.payload
      from ledger.event e, p
     where e.kind = 'reward.picked' and e.occurred_at <= p.seen
     order by e.payload ->> 'rung', e.occurred_at desc, e.received_at desc, e.id desc
  ),
  rungs as (
    select x.rung, x.title, x.ord from (values ('72h', '72 hours', 1), ('day30', '30 clean days', 2), ('day90', '90 clean days', 3)) x(rung, title, ord)
  )
  select case when not app._is_owner() then null else (select j from c) || jsonb_build_object(
    'day_key', (select today from p),
    'quit_date', (select day1 from p),
    'why_line', 'Remember your potential. God''s watching.',
    'today', jsonb_build_object(
               'weed', (select m.clean from marks m where m.day = (select today from p) and m.substance = 'weed'),
               'vape', (select m.clean from marks m where m.day = (select today from p) and m.substance = 'vape')),
    'cravings_today', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', id, 'occurred_at', occurred_at, 'need', need, 'intensity', intensity,
                         'passed', passed, 'replacement', replacement, 'pre_quit', pre_quit) order by occurred_at desc), '[]'::jsonb)
                       from cravings where day_key = (select today from p)),
    'record', (select jsonb_build_object(
                 'logged', count(*) filter (where not pre_quit),
                 'resolved', count(*) filter (where not pre_quit and resolved_id is not null),
                 'passed', count(*) filter (where not pre_quit and passed),
                 'pre_quit', count(*) filter (where pre_quit),
                 'tier', 'self_reported') from cravings),
    'craving', (select jsonb_build_object(
                  'id', id, 'occurred_at', occurred_at, 'need', need, 'intensity', intensity,
                  'passed', passed, 'replacement', replacement, 'resolved_at', resolved_at, 'pre_quit', pre_quit)
                from cravings where id = p_craving),
    'out_list', (select case when o.shown then jsonb_build_object(
                   'lines', jsonb_build_array(
                     'Out of the room tonight: pen, pen charger, cartridges, vape, vape charger. All in one bag.',
                     'Into the spot by the bed: the book and a full bottle.',
                     case when o.bag_day is not null and o.bag_day >= p.today
                          then format('The bag stays out of your room and out of the car. It leaves the house %s, your date.',
                                      to_char(o.bag_day, 'FMDy FMDD Mon'))
                          else 'The bag stays out of your room and out of the car, and leaves the house this week.' end,
                     'Batteries never go in the household bin.'),
                   'until', app._at(p.today + 1, time '04:00')) end
                   from out_night o, p),
    'rewards', (select jsonb_agg(jsonb_build_object(
                  'rung', r.rung, 'title', r.title,
                  'clock', (select j from c) -> 'rungs' -> r.rung,
                  'options', coalesce((select jsonb_agg(jsonb_build_object(
                                         'key', o.key, 'title', o.title, 'price_aud', o.price_aud,
                                         'price_tier', 'estimated', 'priced_on', o.priced_on) order by o.sort, o.key)
                                         from ops.reward_option o where o.rung = r.rung and o.retired_at is null), '[]'::jsonb),
                  'pick', (select jsonb_build_object(
                             'event_id', k.id, 'option', k.payload ->> 'option', 'title', k.payload ->> 'title',
                             'price_aud', case when jsonb_typeof(k.payload -> 'price_aud') = 'number' then (k.payload ->> 'price_aud')::int end,
                             'price_tier', 'estimated', 'priced_on', app._date(k.payload ->> 'priced_on'),
                             'picked_at', k.occurred_at, 'tier', 'self_reported')
                             from picks k where k.rung = r.rung)) order by r.ord)
                  from rungs r)
  ) end
$$;
revoke all on function app.clean_summary(uuid, timestamptz) from public, anon;
grant execute on function app.clean_summary(uuid, timestamptz) to authenticated;

-- ---------------------------------------------------------------------------
-- One tap on a reward option: a reward.picked line written as the app device,
-- with the option's title and rough price as shown. The latest pick per rung
-- wins; a swap supersedes the pick before it. Tapping the current pick again
-- writes nothing. Only an option on the live menu can be picked. The owner
-- only.
create or replace function app.pick_reward(p_rung text, p_option text, p_client text default 'other',
                                           p_now timestamptz default now()) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_hash text;
  v_opt  ops.reward_option;
  v_prev ledger.event;
  v_at   timestamptz := coalesce(p_now, now());
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if not app._is_owner() then
    raise exception 'not the owner' using errcode = '42501';
  end if;
  select * into v_opt from ops.reward_option o
   where o.rung = p_rung and o.key = p_option and o.retired_at is null;
  if v_opt.key is null then
    return app._refuse('reward.picked', 'option_not_on_the_menu');
  end if;
  select key_hash into v_hash from ops.device where name = 'app' and source = 'app' and revoked_at is null;
  if v_hash is null then
    raise exception 'the app device is missing';
  end if;
  select e.* into v_prev from ledger.event e
   where e.kind = 'reward.picked' and e.payload ->> 'rung' = p_rung and e.occurred_at <= v_at + interval '5 minutes'
   order by e.occurred_at desc, e.received_at desc, e.id desc limit 1;
  if v_prev.id is not null and v_prev.payload ->> 'option' = p_option then
    return jsonb_build_object('accepted', 0, 'duplicates', 1, 'rejected', '[]'::jsonb,
                              'ids', jsonb_build_array(v_prev.id), 'settled', '[]'::jsonb);
  end if;
  return ledger.ingest(v_hash, jsonb_build_object('events', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
           'kind', 'reward.picked',
           'occurred_at', to_char(v_at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
           'payload', jsonb_build_object('rung', v_opt.rung, 'option', v_opt.key, 'title', v_opt.title,
                                         'price_aud', v_opt.price_aud, 'priced_on', to_char(v_opt.priced_on, 'YYYY-MM-DD'),
                                         'client', case when p_client in ('iphone', 'mac', 'other') then p_client else 'other' end),
           'idem', 'reward-' || v_opt.rung || '-' || v_opt.key || '-after-' || coalesce(v_prev.id::text, 'none'),
           'supersedes', v_prev.id)))));
end
$$;
revoke all on function app.pick_reward(text, text, text, timestamptz) from public, anon;
grant execute on function app.pick_reward(text, text, text, timestamptz) to authenticated;
