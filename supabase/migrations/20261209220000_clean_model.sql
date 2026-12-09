-- The clean count (CLEAN_MODEL.md, decided by David on 9 December; DECISIONS
-- "9 Dec: the quit starts early" and "9 Dec (day-walk decisions"). Findings
-- DW01, DW06, DW09, DW26, D3-25, D3-26, D3-32, D24-01, D24-02, F11 and #29.
--
-- 1. The quit start is a ledger line, quit.started {last_use_at}, written by
--    Claude from the Mac (ops.record_quit_start) or by "Last one done" on
--    Clean. Day 1 is the first 4am day after the last use. A later line
--    supersedes an earlier one. With no line the quit date is read from
--    ops.setting quit_date_default through app._quit, never a constant.
-- 2. Marks before Day 1 never count; cravings before Day 1 are kept and
--    tagged pre-quit, out of the "x of y passed" record.
-- 3. A day is confirmed by a clean mark for it written after it ended (the
--    morning question, or any later answer). A mark during the day is
--    "clean so far" and confirms nothing.
-- 4. An unanswered day holds: Day N counts days since the run began; "N of M
--    confirmed" sits beside it. Only a slip resets.
-- 5. A slip lands on the day its time falls in (4am rule), or the day it names.
--    Day restarts at 1 the next day; the longest run, total confirmed days and
--    the craving record stay.
-- 6. A clean mark never erases a slip; slip.corrected, naming it, does.
-- 7. The question stays on Today until answered; clean_ask pushes at 11:00,
--    once; Clean lists every open day.
-- 8. The alarm reply carries {question, day, answers: [{label, kind, payload}]}.
-- 9. The cash check: every ATM withdrawal or EFTPOS cash-out raises one Inbox
--    question (nudge.question, rule cash_check), asked once; "the pen" writes
--    a slip.
-- 10. Every number keeps its tier.
-- Night rule 16 (write side): every kind the app writes accepts payload
-- "client" = iphone | mac | other; /api/record sets it from the user agent.
-- Seventh pass:
--   C  a later quit.started corrects the current run's Day 1; the history
--      (total confirmed, longest run, the craving record) counts from the
--      first Day 1, and the later line's last-use day is a slip day;
--   between midnight and 4am the day before is named by its date, never
--      "Last night";
--   a named day must be a real calendar day (app.record refuses 2026-02-30;
--      Today and the tick read a bad stored one as no date, never an error);
--   the cash check folds an ATM fee under $5 into its withdrawal, matches
--      "cash-out" in any spelling and case, asks about the cash part of a
--      purchase with cash out, and "the pen" writes one slip per question.
-- Eighth pass:
--   quit.corrected {quit_id} voids a wrong "Last one done" (carried as
--   supersedes). A voided line is no line: not the current one, not the
--   first Day 1, not a slip day. A later quit.started also carries
--   supersedes (it restates the start); that never voids the line before.
-- Ninth pass (decided 9 December): the history starts at the Day 1 of the
--   earliest quit.started line that is not voided; nothing else decides it.
--   The eighth pass's clean-evidence test is dropped: it wiped a run whose
--   only record was a logged slip, and the cravings in it, when a new last
--   use was stated. A test tap is removed by voiding it, and app._quit names
--   the line the history starts from (first_event_id) so Clean can offer it.
--
-- Re-created whole from their latest bodies, with the edits named above each:
--   app.today_summary  from 20261209160000_screens_fixes2.sql:231
--   ledger.reply       from 20261209200000_night_rule.sql:754
--   app.record         from 20261209140000_screens_fixes.sql:1032
--   nudge.tick         from 20261209150000_money_rules_fixes.sql:723
--   app.inbox          from 20261209100000_screens.sql:917
-- app.clean_summary gains p_now (the old one-argument signature is dropped, so
-- PostgREST sees one function). app._charges, app._night and app.timeline are
-- not touched.

-- ---------------------------------------------------------------------------
-- Settings. The quit date's fallback before any quit.started line, and the
-- cash pattern (a regular expression, case-insensitive, word-bounded).
insert into ops.setting (key, value) values
  ('quit_date_default', '2026-12-15'),
  ('cash_pattern', '\m(atm|cash[-[:space:]]*out|cash withdrawal|cash advance)\M')
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- Kinds.
insert into ledger.event_kind (kind, area, default_tier, sources, payload_schema, expected_gap, note) values
('quit.started', 'clean', 'self_reported', '{app,claude,iphone}',
  jsonb_build_object('type', 'object', 'required', to_jsonb(array['last_use_at']),
    'properties', '{"last_use_at":{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}(:\\d{2}(\\.\\d{1,6})?)?(Z|[+-]\\d{2}:\\d{2})$"},
      "note":{"type":"string","maxLength":500}}'::jsonb),
  null, 'The last use ("last one done"). Day 1 is the first 4am day after last_use_at. A later line supersedes an earlier one'),
('slip.corrected', 'clean', 'self_reported', '{app,claude}',
  jsonb_build_object('type', 'object', 'required', to_jsonb(array['slip_id']),
    'properties', '{"slip_id":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"},"reason":{"type":"string","maxLength":500}}'::jsonb),
  null, 'Undoes the slip it names (carried as supersedes). The only way a slip is undone'),
('quit.corrected', 'clean', 'self_reported', '{app,claude}',
  jsonb_build_object('type', 'object', 'required', to_jsonb(array['quit_id']),
    'properties', '{"quit_id":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"},"reason":{"type":"string","maxLength":500}}'::jsonb),
  null, 'Voids the "Last one done" line it names (carried as supersedes): a tap that was wrong. The line before it, if any, decides again'),
('cash.explained', 'money', 'self_reported', '{app,iphone}',
  jsonb_build_object('type', 'object', 'required', to_jsonb(array['txn_event_id', 'answer']),
    'properties', '{"txn_event_id":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"},
      "answer":{"enum":["food","gift","ellie","other","pen"]}}'::jsonb),
  null, 'The one-tap answer to a cash question. "pen" also writes a slip')
on conflict (kind) do update set payload_schema = excluded.payload_schema, sources = excluded.sources, note = excluded.note,
                                 area = excluded.area, default_tier = excluded.default_tier;

-- clean.status: "both" answers for weed and nicotine in one line (the morning
-- question); via says which surface asked.
update ledger.event_kind
   set payload_schema = jsonb_set(jsonb_set(payload_schema,
         '{properties,substance}', '{"enum":["weed","vape","both"]}'),
         '{properties,via}', '{"type":"string","maxLength":40}')
 where kind = 'clean.status';
-- slip.logged: any weed and any nicotine is a slip, so "unknown" is allowed
-- (the morning answer does not ask which); date names the day when the time
-- is not known; cash_event_id links a pen bought with cash.
update ledger.event_kind
   set payload_schema = jsonb_set(jsonb_set(jsonb_set(jsonb_set(payload_schema,
         '{properties,substance}', '{"enum":["weed","vape","other","unknown"]}'),
         '{properties,date}', '{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"}'),
         '{properties,via}', '{"type":"string","maxLength":40}'),
         '{properties,cash_event_id}', '{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"}')
 where kind = 'slip.logged';
-- Night rule 16: the app says which device wrote the line.
update ledger.event_kind
   set payload_schema = jsonb_set(payload_schema, '{properties,client}', '{"enum":["iphone","mac","other"]}')
 where kind in ('craving.logged', 'craving.resolved', 'clean.status', 'slip.logged', 'checkin.morning', 'checkin.evening',
                'note.captured', 'water.logged', 'water.corrected', 'want.logged', 'want.resolved', 'spend.judgement',
                'plan.block_done', 'plan.block_skipped', 'quit.started', 'slip.corrected', 'cash.explained', 'quit.corrected');

-- ---------------------------------------------------------------------------
-- Claude's own writer, for the quit start said in chat. Its key is random and
-- discarded; ops.record_quit_start reads the hash by name.
insert into ops.device (name, source, key_hash)
select 'claude', 'claude', encode(extensions.digest(extensions.gen_random_bytes(32), 'sha256'), 'hex')
 where not exists (select 1 from ops.device where name = 'claude' and revoked_at is null);

-- ---------------------------------------------------------------------------
-- Safe readers of payload text: a malformed value is null, never an error
-- that blanks a screen.
create or replace function app._date(p text) returns date
language plpgsql immutable
set search_path = ''
as $$
begin
  if p is null or p !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
  return p::date;
exception when others then
  return null;
end
$$;
revoke all on function app._date(text) from public, anon, authenticated;

create or replace function app._ts(p text) returns timestamptz
language plpgsql stable
set search_path = ''
as $$
begin
  if p is null or p !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,6})?)?(Z|[+-]\d{2}:\d{2})$' then return null; end if;
  return p::timestamptz;
exception when others then
  return null;
end
$$;
revoke all on function app._ts(text) from public, anon, authenticated;

-- The refusal app.record returns: the ledger's own shape, nothing written.
create or replace function app._refuse(p_kind text, p_reason text) returns jsonb
language sql immutable
set search_path = ''
as $$
  select jsonb_build_object('accepted', 0, 'duplicates', 0,
           'rejected', jsonb_build_array(jsonb_build_object('index', 0, 'kind', p_kind, 'reason', p_reason)),
           'ids', '[]'::jsonb, 'settled', '[]'::jsonb)
$$;
revoke all on function app._refuse(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The quit start (CLEAN_MODEL 1). The latest quit.started line stated by
-- p_now decides the current run's Day 1: the 4am day after its last use.
-- first_day1 is where the history (total confirmed days, the longest run,
-- the craving record) starts: the earliest Day 1 any line not voided has
-- given, so a later line corrects the current run's start and never wipes
-- what came before (seventh pass, C). Nothing else decides it (ninth pass,
-- decided 9 December): the eighth pass's clean-evidence test is gone,
-- because it wiped a run whose only record was a logged slip. A wrong or
-- test line is removed only by voiding it ("That was wrong" on Clean, or
-- Claude): first_event_id names the line the history starts from, so Clean
-- can offer that line its own "That was wrong" when it is not the current
-- one. A line voided by a correction (any line that supersedes it other than
-- a quit.started restating the start: quit.corrected from the app) is no
-- line at all. With no line the Day 1 is ops.setting quit_date_default
-- (started false, source 'default'); with no setting either, there is no
-- Day 1 (source 'none').
create or replace function app._quit(p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with lines as (
    select e.id, e.occurred_at, e.received_at, e.source, app._ts(e.payload ->> 'last_use_at') as last_use_at
      from ledger.event e
     where e.kind = 'quit.started' and e.occurred_at <= p_now + interval '5 minutes'
       and app._ts(e.payload ->> 'last_use_at') is not null
       and not exists (select 1 from ledger.event v
                        where v.supersedes = e.id and v.kind <> 'quit.started'
                          and v.occurred_at <= p_now + interval '5 minutes')
  ),
  ordered as (
    select l.*, app._day_key(l.last_use_at) + 1 as day1,
           lead(l.last_use_at) over (order by l.occurred_at, l.received_at, l.id) as next_use
      from lines l
  ),
  line as (
    select o.* from ordered o where o.next_use is null
  ),
  -- The first Day 1: the earliest Day 1 of any line not voided (ninth pass).
  first as (
    select o.* from ordered o order by o.day1, o.occurred_at desc, o.received_at desc, o.id desc limit 1
  ),
  dflt as (
    select app._date(value) as d from ops.setting where key = 'quit_date_default'
  )
  select coalesce(
    (select jsonb_build_object('started', true, 'source', 'ledger', 'event_id', l.id, 'written_by', l.source,
                               'stated_at', l.occurred_at, 'last_use_at', l.last_use_at,
                               'day1', l.day1,
                               'first_day1', f.day1,
                               'first_event_id', f.id, 'first_written_by', f.source,
                               'first_stated_at', f.occurred_at, 'first_last_use_at', f.last_use_at,
                               'tier', 'self_reported')
       from line l, first f),
    jsonb_build_object('started', false,
                       'source', case when (select d from dflt) is not null then 'default' else 'none' end,
                       'event_id', null, 'written_by', null, 'stated_at', null, 'last_use_at', null,
                       'day1', (select d from dflt), 'first_day1', (select d from dflt),
                       'first_event_id', null, 'first_written_by', null, 'first_stated_at', null, 'first_last_use_at', null,
                       'tier', 'derived'))
$$;
revoke all on function app._quit(timestamptz) from public, anon, authenticated;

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
-- before Day 1 and on a slip day ("Back on since"), never 0. Between midnight
-- and 4am the day before today's 4am day is named by its date, never "Last
-- night" (that is the night still running).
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
  slips as (
    select e.id, e.kind, e.occurred_at, e.payload ->> 'substance' as substance,
           coalesce(app._date(e.payload ->> 'date'), e.day_key) as day
      from ledger.event e, p
     where e.occurred_at <= p.seen
       and (e.kind = 'slip.logged' or (e.kind = 'clean.status' and e.payload ->> 'clean' = 'false'))
       and not exists (select 1 from voided v where v.id = e.id)
    -- A later quit.started names a last use on or after the first Day 1: that
    -- day was a use day, so it is slipped, and the run restarts after it. A
    -- line a later one moved back to an earlier last use was a mistake, not a
    -- use (seventh pass, C).
    union all
    select l.id, l.kind, app._ts(l.payload ->> 'last_use_at'), null::text, app._day_key(app._ts(l.payload ->> 'last_use_at'))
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
  kept_slips as (
    select s.* from slips s, p where p.base is not null and s.day >= p.base and s.day <= p.today
  ),
  ask as (
    select max(day) as day from status where state = 'open'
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
    'last_slip', (select jsonb_build_object('id', k.id, 'kind', k.kind, 'at', k.occurred_at, 'day', k.day, 'substance', k.substance)
                    from kept_slips k order by k.occurred_at desc limit 1),
    'confirmed', (select count(*) from status s where s.state = 'confirmed' and s.day >= r.start),
    'confirmable', case when p.base <= p.today then greatest(0, p.today - r.start) else 0 end,
    'confirmed_tier', 'self_reported',
    'confirmed_total', (select count(*) from status s where s.state = 'confirmed'),
    'slip_days', (select count(*) from status s where s.state = 'slipped'),
    'longest_run', coalesce((select max(n) from islands), 0),
    'open_days', coalesce((select jsonb_agg(s.day order by s.day desc) from status s where s.state = 'open'), '[]'::jsonb),
    'slips', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'kind', k.kind, 'at', k.occurred_at, 'day', k.day,
                                                           'substance', k.substance) order by k.occurred_at desc)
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
              from ask a)
  )
  from p, q, run r
$$;
revoke all on function app._clean(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The Clean screen (CLEAN_MODEL 1 to 5, 10). The clean count from app._clean,
-- today's marks (clean so far), today's cravings tagged pre-quit before Day 1,
-- the craving record from Day 1, and the craving an alert points at.
-- quit_date and days_to_quit are kept for older pages, read from app._quit.
drop function if exists app.clean_summary(uuid);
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
                from cravings where id = p_craving)
  ) end
$$;
revoke all on function app.clean_summary(uuid, timestamptz) from public, anon;
grant execute on function app.clean_summary(uuid, timestamptz) to authenticated;

-- ---------------------------------------------------------------------------
-- The quit start from the Mac (CLEAN_MODEL 1): Claude runs
--   select ops.record_quit_start('2026-12-10T21:30:00+10:00');
-- when David says "last one done" in chat. Service role and the owner only.
create or replace function ops.record_quit_start(p_last_use_at timestamptz, p_stated_at timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_at   timestamptz := coalesce(p_stated_at, now());
  v_hash text;
  v_prev uuid;
begin
  if p_last_use_at is null then
    raise exception 'the last use time is required' using errcode = '22004';
  end if;
  if p_last_use_at > v_at + interval '5 minutes' then
    raise exception 'the last use cannot be after the moment it is stated' using errcode = '22023';
  end if;
  select key_hash into v_hash from ops.device where name = 'claude' and source = 'claude' and revoked_at is null;
  if v_hash is null then
    raise exception 'the claude device is missing';
  end if;
  select e.id into v_prev from ledger.event e
   where e.kind = 'quit.started' and e.occurred_at <= v_at
     and not exists (select 1 from ledger.event v where v.supersedes = e.id and v.kind <> 'quit.started')
   order by e.occurred_at desc, e.received_at desc limit 1;
  return ledger.ingest(v_hash, jsonb_build_object('events', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
           'kind', 'quit.started',
           'occurred_at', to_char(v_at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
           'payload', jsonb_build_object('last_use_at', to_char(p_last_use_at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00'),
           'idem', 'quit-' || to_char(p_last_use_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS')
                   || '-' || to_char(v_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS'),
           'supersedes', v_prev)))), v_at);
end
$$;
revoke all on function ops.record_quit_start(timestamptz, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Questions in the Inbox (the cash check). A rule row decides; each question
-- is served once (asked_at), and acted on when answered. Never a push, so it
-- stays out of nudge.sent and the push checks.
create table if not exists nudge.question (
  id               uuid primary key default gen_random_uuid(),
  rule_key         text not null references nudge.rule(key),
  about_event_id   uuid not null references ledger.event(id),
  title            text not null check (length(title) <= 120),
  body             text not null check (length(body) <= 500),
  url              text not null default '/' check (url ~ '^/' and length(url) <= 300),
  answers          jsonb not null default '[]'::jsonb check (jsonb_typeof(answers) = 'array'),
  asked_at         timestamptz not null default now(),
  opened_at        timestamptz,
  acted_at         timestamptz,
  answer_event_id  uuid references ledger.event(id),
  unique (rule_key, about_event_id)
);
comment on table nudge.question is 'Inbox questions raised by a rule row: served (asked_at), opened, acted on (the answer line). One per rule per cause.';
alter table nudge.question enable row level security;
revoke all on nudge.question from public, anon, authenticated;

insert into nudge.rule (key, title, body, url, enabled, exempt_quiet, acted_on_if, note) values
  ('clean_ask', 'Last night', 'Last night clean? One tap.', '/clean#ask',
   true, false, 'The day it asks about is answered: Clean or Slipped',
   'At 11:00, once, when the day that just ended is still unanswered and the quit line exists. Inside the attention budget. Then it waits: the question stays on Today and Clean.'),
  ('cash_check', 'Cash', 'Cash: what for?', '/#questions',
   true, true, 'Answered with one tap',
   'Every ATM withdrawal or EFTPOS cash-out (ops.setting cash_pattern, from the bank feed and bank alerts) raises one Inbox question when first sighted. Asked once. Never a push.')
on conflict (key) do update set title = excluded.title, body = excluded.body, url = excluded.url,
                                acted_on_if = excluded.acted_on_if, note = excluded.note;

-- Cash: an ATM withdrawal or an EFTPOS cash-out, by the pattern in ops.setting
-- cash_pattern on the merchant or the raw text of any sighting ("cash out",
-- "cash-out", "cashout", any case). One row per purchase (money.txn already
-- folds tap, alert and feed into one); id is its first sighting. timed: a
-- tap or an alert gave a real time. Seventh pass:
--   amount is the cash part when the text names it ("$70.00 at WOOLWORTHS
--   incl. $50.00 cash out" asks about $50, not $70);
--   an ATM operator fee under $5 on the same day as an ATM withdrawal is part
--   of that withdrawal, never its own question. A fee alone is still asked about.
create or replace function money.is_cash(p_text text) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(p_text ~* (select value from ops.setting where key = 'cash_pattern'), false)
$$;

-- The cash part a purchase's text names: "$50.00 cash out", "incl. $50 cashout",
-- "cash-out $50.00". Null when the text names none.
create or replace function money.cash_part(p_text text) returns numeric
language sql immutable
set search_path = ''
as $$
  select replace(coalesce(
           substring(lower(p_text) from '\$[[:space:]]*([0-9][0-9,]*(?:\.[0-9]{1,2})?)[[:space:]]*(?:in[[:space:]]+)?cash[-[:space:]]*out'),
           substring(lower(p_text) from 'cash[-[:space:]]*out[[:space:]]*(?:of[[:space:]]*)?\$[[:space:]]*([0-9][0-9,]*(?:\.[0-9]{1,2})?)')),
         ',', '')::numeric
$$;

create or replace function money.cash(p_from date, p_to date, p_now timestamptz default now())
returns table (id uuid, at timestamptz, day_key date, amount numeric, sources uuid[], timed boolean)
language sql stable
set search_path = ''
as $$
  with t as (
    select t.*,
           (select string_agg(concat_ws(' ', e.payload ->> 'payee', e.payload ->> 'merchant', e.payload ->> 'raw',
                                        e.payload ->> 'body', e.payload ->> 'title'), ' ')
              from ledger.event e where e.id = any (t.sources)) as txt
      from money.txn(p_from, p_to, p_now) t
     where t.amount > 0
       and not exists (select 1 from money.sightings s where s.event_id = any (t.sources) and s.direction <> 'debit')
  ),
  c as (
    select t.*, (t.amount < 5 and concat_ws(' ', t.merchant, t.txt) ~* '\mfees?\M') as fee,
           concat_ws(' ', t.merchant, t.txt) ~* '\m(atm|wdl|withdrawal|withdrew)\M' as atm
      from t
     where money.is_cash(concat_ws(' ', t.merchant, t.txt))
  )
  select (select e.id from ledger.event e where e.id = any (c.sources) order by e.received_at, e.occurred_at, e.id limit 1) as id,
         c.at, c.day_key,
         coalesce((select x from money.cash_part(c.txt) x where x > 0 and x < c.amount), c.amount) as amount,
         c.sources,
         exists (select 1 from ledger.event e where e.id = any (c.sources) and e.kind in ('pay.tapped', 'bank.notified')) as timed
    from c
   where not (c.fee and exists (select 1 from c w where not w.fee and w.atm and w.day_key = c.day_key))
$$;
revoke all on function money.is_cash(text) from public, anon, authenticated;
revoke all on function money.cash_part(text) from public, anon, authenticated;
revoke all on function money.cash(date, date, timestamptz) from public, anon, authenticated;

-- Open questions by p_now, newest first. A question is closed by its answer
-- line at once, before the tick records it as acted on.
create or replace function app._questions(p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', q.id, 'rule_key', q.rule_key, 'about_event_id', q.about_event_id, 'title', q.title, 'body', q.body,
           'url', q.url, 'answers', q.answers, 'asked_at', q.asked_at, 'tier', 'measured')
           order by q.asked_at desc, q.id), '[]'::jsonb)
    from nudge.question q
   where q.acted_at is null and q.asked_at <= p_now
     and not exists (select 1 from ledger.event e
                      where e.kind = 'cash.explained' and e.occurred_at <= p_now + interval '5 minutes'
                        and e.payload ->> 'txn_event_id' = q.about_event_id::text)
$$;
revoke all on function app._questions(timestamptz) from public, anon, authenticated;


-- ---------------------------------------------------------------------------
-- Today. The body of 20261209160000_screens_fixes2.sql (a mark's named day read with app._date, so a
-- bad stored date never throws) with the clean count's keys and two cards: the
-- morning question (any unanswered day since Day 1, once the quit line exists)
-- and an open cash question. Existing keys are unchanged.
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
  elsif (v_clock >= time '20:00' or v_small) and (v_weed is null or v_vape is null) and not coalesce((v_clean ->> 'pre_quit')::boolean, true) then
    v_card := jsonb_build_object('kind', 'clean_tap',
      'title', 'Mark today clean.',
      'body', case when v_weed is null and v_vape is null then 'One tap for weed, one for nicotine. Not marked is not a pass.'
                   when v_weed is null then 'Weed is not marked yet. Not marked is not a pass.'
                   else 'Nicotine is not marked yet. Not marked is not a pass.' end,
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
                case when (v_weed is null or v_vape is null) and not coalesce((v_clean ->> 'pre_quit')::boolean, true) then 'clean' end], null);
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
             || jsonb_build_object('event_ids', app._ids((v_night ->> 'dock_event_id')::uuid, (v_night ->> 'wake_event_id')::uuid)),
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
    'quick_actions', '[{"title":"Craving","url":"/clean?log=1"},{"title":"Note","url":"/inbox?new=1"},{"title":"Check-in","url":"/?checkin=1"},{"title":"Water","url":"/?water=1"}]'::jsonb
  );
end
$$;

-- ---------------------------------------------------------------------------
-- The reply channel. The body of 20261209200000_night_rule.sql with two changes: the craving record
-- leaves out cravings before the first Day 1, and the alarm reply carries the morning
-- question when the day that just ended is unanswered (CLEAN_MODEL 8). Shape:
--   {title, body, open, question, day, answers: [{label, kind, payload}]}
-- question, day and answers are present only when there is something to ask.
-- Each answer is one ledger line the phone posts as it is: kind and payload.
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
      'body',
        case e.payload ->> 'need'
          when 'calm'        then 'A walk, music, a shower, two minutes of slow breathing, prayer.'
          when 'escape'      then 'Atomic Habits, a podcast walk, build something, time with Ellie.'
          when 'stimulation' then 'The gym, a hard problem, a sales call, build something.'
          when 'bored'       then 'Walk. Read Atomic Habits. Build something. Pickleball. One of these, now.'
          when 'reward'      then 'The gym was the win. The ladder holds the reward. $150 a week is yours now.'
          else 'Ten minutes. Do one replacement.'
        end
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
      'open', '/')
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
-- The app's writes. The body of 20261209140000_screens_fixes.sql with a named day checked as a real day,
-- and three kinds added: quit.started
-- ("Last one done", superseding the line before), slip.corrected (names the
-- slip it undoes; carried as supersedes) and cash.explained (names a money
-- line; the pen answer writes the slip in the same call).
create or replace function app.record(p_kind text, p_payload jsonb default '{}'::jsonb,
                                      p_occurred_at timestamptz default now(), p_idem text default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_hash   text;
  v_body   jsonb;
  v_event  jsonb;
  v_tier   text;
  v_target text;
  v_at     timestamptz := coalesce(p_occurred_at, now());
  v_prev   uuid;
  v_cash   ledger.event;
  v_events jsonb;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if not app._is_owner() then
    raise exception 'not the owner' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('craving.logged', 'craving.resolved', 'clean.status', 'slip.logged',
                                     'checkin.morning', 'checkin.evening', 'note.captured', 'water.logged', 'water.corrected',
                                     'want.logged', 'want.resolved', 'spend.judgement',
                                     'plan.block_done', 'plan.block_skipped',
                                     'quit.started', 'slip.corrected', 'cash.explained', 'quit.corrected') then
    return jsonb_build_object('accepted', 0, 'duplicates', 0,
             'rejected', jsonb_build_array(jsonb_build_object('index', 0, 'kind', p_kind, 'reason', 'kind_not_allowed_from_app')),
             'ids', '[]'::jsonb, 'settled', '[]'::jsonb);
  end if;
  select key_hash into v_hash from ops.device where name = 'app' and source = 'app' and revoked_at is null;
  if v_hash is null then
    raise exception 'the app device is missing';
  end if;
  -- A day the payload names must be a real calendar day: 2026-02-30 passes
  -- the schema's pattern, and a stored one would blank the screens that read
  -- it (seventh pass).
  if p_payload ? 'date' and app._date(p_payload ->> 'date') is null then
    return app._refuse(p_kind, 'date_must_be_a_real_day');
  end if;
  select default_tier into v_tier from ledger.event_kind where kind = p_kind;
  v_event := jsonb_build_object(
    'kind', p_kind,
    'occurred_at', to_char(coalesce(p_occurred_at, now()) at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
    'payload', coalesce(p_payload, '{}'::jsonb),
    -- A cash answer is once per question and answer: the same tap twice is
    -- one line (seventh pass).
    'idem', coalesce(p_idem, case when p_kind = 'cash.explained'
                                  then 'cash-' || (p_payload ->> 'txn_event_id') || '-' || (p_payload ->> 'answer') end,
                     gen_random_uuid()::text));
  if v_tier is null then
    v_event := v_event || jsonb_build_object('tier', 'self_reported');
  end if;
  if p_kind = 'water.corrected' and (p_payload ->> 'supersedes') ~ '^[0-9a-fA-F-]{36}$' then
    select e.kind into v_target from ledger.event e where e.id = (p_payload ->> 'supersedes')::uuid;
    if v_target is not null and v_target <> 'water.logged' then
      return jsonb_build_object('accepted', 0, 'duplicates', 0,
               'rejected', jsonb_build_array(jsonb_build_object('index', 0, 'kind', p_kind, 'reason', 'supersedes_must_name_a_water_line')),
               'ids', '[]'::jsonb, 'settled', '[]'::jsonb);
    end if;
    v_event := v_event || jsonb_build_object('supersedes', p_payload ->> 'supersedes');
  end if;
  -- quit.started: the last use is a time no later than the moment it is
  -- stated, and the line supersedes the one before it.
  if p_kind = 'quit.started' then
    if app._ts(p_payload ->> 'last_use_at') is null then
      return app._refuse(p_kind, 'last_use_at_must_be_a_time');
    end if;
    if app._ts(p_payload ->> 'last_use_at') > v_at + interval '5 minutes' then
      return app._refuse(p_kind, 'last_use_at_after_now');
    end if;
    select e.id into v_prev from ledger.event e
     where e.kind = 'quit.started' and e.occurred_at <= v_at
       and not exists (select 1 from ledger.event v where v.supersedes = e.id and v.kind <> 'quit.started')
     order by e.occurred_at desc, e.received_at desc limit 1;
    if v_prev is not null then
      v_event := v_event || jsonb_build_object('supersedes', v_prev);
    end if;
  end if;
  -- slip.corrected names the slip it undoes: a slip.logged line, or a clean
  -- mark that said slipped. It is carried as supersedes (CLEAN_MODEL 6).
  if p_kind = 'slip.corrected' then
    v_target := null;
    if (p_payload ->> 'slip_id') ~ '^[0-9a-fA-F-]{36}$' then
      select case when e.kind = 'slip.logged' or (e.kind = 'clean.status' and e.payload ->> 'clean' = 'false')
                  then 'slip' else e.kind end
        into v_target from ledger.event e where e.id = (p_payload ->> 'slip_id')::uuid;
    end if;
    if v_target is distinct from 'slip' then
      return app._refuse(p_kind, 'slip_id_must_name_a_slip');
    end if;
    v_event := v_event || jsonb_build_object('supersedes', p_payload ->> 'slip_id');
  end if;
  -- quit.corrected names the "Last one done" line it voids (eighth pass). It
  -- is carried as supersedes; the line before it, if any, decides again.
  if p_kind = 'quit.corrected' then
    v_target := null;
    if (p_payload ->> 'quit_id') ~ '^[0-9a-fA-F-]{36}$' then
      select e.kind into v_target from ledger.event e where e.id = (p_payload ->> 'quit_id')::uuid;
    end if;
    if v_target is distinct from 'quit.started' then
      return app._refuse(p_kind, 'quit_id_must_name_a_last_use');
    end if;
    v_event := v_event || jsonb_build_object('supersedes', p_payload ->> 'quit_id',
                                             'idem', 'quit-void-' || (p_payload ->> 'quit_id'));
  end if;
  -- cash.explained names a money line. "The pen" also writes the slip, on the
  -- day of the cash, in the same call (CLEAN_MODEL 9).
  if p_kind = 'cash.explained' then
    if (p_payload ->> 'txn_event_id') ~ '^[0-9a-fA-F-]{36}$' then
      select * into v_cash from ledger.event e where e.id = (p_payload ->> 'txn_event_id')::uuid;
    end if;
    if v_cash.id is null or v_cash.kind not in ('pay.tapped', 'bank.notified', 'txn.synced') then
      return app._refuse(p_kind, 'txn_event_id_must_name_a_money_line');
    end if;
    if p_payload ->> 'answer' = 'pen' then
      v_events := jsonb_build_array(v_event, jsonb_build_object(
        'kind', 'slip.logged',
        'occurred_at', to_char(v_cash.occurred_at at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
        'payload', jsonb_strip_nulls(jsonb_build_object('substance', 'weed', 'what', 'Cash for the pen', 'via', 'cash',
                                                        'cash_event_id', v_cash.id::text, 'client', p_payload ->> 'client')),
        -- One slip per cash question, however often or however "the pen" is answered.
        'idem', 'pen-' || v_cash.id::text));
    end if;
  end if;
  v_body := jsonb_build_object('events', coalesce(v_events, jsonb_build_array(v_event)));
  return ledger.ingest(v_hash, v_body);
end
$$;

-- ---------------------------------------------------------------------------
-- The tick. The body of 20261209150000_money_rules_fixes.sql (N13 reads a mark's day with app._date) with
-- the morning reminder (clean_ask, 11:00, once,
-- inside the budget), the cash check (asked once, into nudge.question, never a push)
-- and their acted-on updates.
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

  -- The attention budget: 8 a day across every rule but N2, N6 and N9. One
  -- cause (a slot or an event) counts once however many devices it goes to.
  select 8 - count(distinct (n.rule_key, coalesce(n.slot, n.about_event_id::text)))
    into v_budget
    from nudge.sent n
   where n.rule_key not in ('N2', 'N6', 'N9')
     and ((n.sent_at at time zone 'Australia/Brisbane') - interval '4 hours')::date = v_day;

  -- N3: 7:45am and no alarm stopped since 5am.
  select * into v_rule from nudge.rule where key = 'N3';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > 0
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

  -- N13: 9pm, unless the evening check-in is already in, or both substances
  -- already carry a clean mark for the day (the Clean screen is the evening
  -- path in the quit week). A mark counts for the day it names.
  select * into v_rule from nudge.rule where key = 'N13';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > 0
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
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > 0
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
      if v_n > 0 then v_budget := v_budget - 1; end if;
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
           (select jsonb_agg(jsonb_build_object('label', a.label, 'kind', 'cash.explained',
                                                'payload', jsonb_build_object('txn_event_id', c.id, 'answer', a.answer)) order by a.n)
              from (values (1, 'Food', 'food'), (2, 'Gift', 'gift'), (3, 'Ellie', 'ellie'), (4, 'Other', 'other'), (5, 'The pen', 'pen'))
                   as a(n, label, answer)),
           p_now
      from money.cash(v_day - 7, v_day, p_now) c
     where c.id is not null
       and not exists (select 1 from nudge.question q where q.rule_key = 'cash_check' and q.about_event_id = any (c.sources))
    on conflict (rule_key, about_event_id) do nothing;
    get diagnostics v_n = row_count;
    v_asked := v_asked + v_n;
  end if;

  -- N7: Instagram plus TikTok reach 45 minutes today, then 60.
  select * into v_rule from nudge.rule where key = 'N7';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > 0 then
    select coalesce(sum(minutes), 0) into v_minutes from nudge.app_sessions(v_day, p_now);
    foreach v_slot in array (case when v_minutes >= 60 then array['45', '60']
                                  when v_minutes >= 45 then array['45']
                                  else '{}'::text[] end) loop
      exit when v_budget <= 0;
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
  -- kind per day. Leaves two sends in the budget for N1.
  select * into v_rule from nudge.rule where key = 'N14';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) then
    for v_kind in
      select h.kind, h.gap_clock, h.silence
        from ops.feed_health(p_now) h
       where h.status = 'stale'
       order by h.kind
    loop
      exit when v_budget <= 2;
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
                            'owner_set', v_owner is not null, 'budget_left', v_budget);
end
$$;
revoke all on function nudge.tick(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The Inbox. The body of 20261209100000_screens.sql with the open questions added.
create or replace function app.inbox(p_limit integer default 50) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when not app._is_owner() then null else jsonb_build_object(
    'day_key', app._day_key(now()),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', e.id, 'occurred_at', e.occurred_at, 'text', e.payload ->> 'text',
                'via', e.payload ->> 'via', 'source', e.source, 'tier', e.tier) order by e.occurred_at desc), '[]'::jsonb)
              from (select * from ledger.event x where x.kind = 'note.captured'
                     order by x.occurred_at desc, x.received_at desc
                     limit least(greatest(coalesce(p_limit, 50), 1), 500)) e),
    'count_today', (select count(*) from ledger.event e where e.kind = 'note.captured' and e.day_key = app._day_key(now())),
    'count_all', (select count(*) from ledger.event e where e.kind = 'note.captured'),
    -- Open questions (the cash check): one tap each, asked once.
    'questions', app._questions(now())
  ) end
$$;
revoke all on function app.inbox(integer) from public, anon;
grant execute on function app.inbox(integer) to authenticated;

-- End of the clean count.

