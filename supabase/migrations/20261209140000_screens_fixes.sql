-- Screens and ledger-core fixes from the 9 December reviews and the morning's
-- phone findings. Every function is re-created whole; nothing is altered in
-- place. In order:
--
--   app._is_owner          strict: no owner recorded means nobody is the owner
--   app._ids               an event-id array with no null members
--   ledger.event triggers  ENABLE ALWAYS, so replica mode cannot delete a line
--   ops.prune_ingest       the 90-day rule now covers rejected items too
--   water.corrected        a new kind: undoes one water.logged line it names
--   app._water             bottles = logged (one per 60 s) + corrections, floor 0
--   app._night             the dock is chosen from every charge that overlaps the
--                          window; a desk charge before the dock is not the dock
--   app._app_sessions      an open with no close also ends at the day's end
--   app.today_summary      tonight, open_now, water from app._water, the
--                          Survival card from the minimum list, no nulls in
--                          event_ids
--   app.timeline           wider charger window, a charge ends at the next
--                          charger event, the 90-minute rule only where nothing
--                          is known, bank rows typed and kept out of gaps
--   app.feeds              the bank feed's liveness is delivery or the last pull,
--                          not the bank date; future-stamped lines do not count
--                          as seen; the last pull's outcome
--   app.setup_status       a failing check is never proven; Lock Screen controls;
--                          the PocketSmith step by delivery or the pull
--   app.record             water.corrected allowed, its supersedes carried through
--   ledger.reply           the five replacement lines are the pack's; opens since
--                          8pm count both apps
--   app.clean_summary      owner-gated like every other screen
--   plan.block_template    David's decided week replaces the draft rows

-- ---------------------------------------------------------------------------
-- The owner, strictly. A missing owner_user_id lets nobody in. Never null:
-- callers write `if not app._is_owner()` and `case when not app._is_owner()`,
-- where a null would fall through to the owner's branch.
create or replace function app._is_owner() returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(auth.uid() = (select value::uuid from ops.setting where key = 'owner_user_id'), false)
$$;
revoke all on function app._is_owner() from public, anon, authenticated;

-- Event ids as a JSON array, nulls dropped (jsonb_strip_nulls keeps array members).
create function app._ids(variadic p_ids uuid[]) returns jsonb
language sql immutable
set search_path = ''
as $$ select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from unnest(p_ids) x where x is not null $$;
revoke all on function app._ids(uuid[]) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Append-only in every session mode. ENABLE ORIGIN triggers are skipped when
-- session_replication_role is replica; ALWAYS triggers are not.
alter table ledger.event enable always trigger event_no_update_delete;
alter table ledger.event enable always trigger event_no_truncate;

-- ---------------------------------------------------------------------------
-- Retention: raw bodies and the rejected items copied from them both go at 90 days.
create function ops.prune_ingest() returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_raw    integer;
  v_errors integer;
begin
  delete from ledger.raw_ingest where received_at < now() - interval '90 days';
  get diagnostics v_raw = row_count;
  delete from ops.ingest_error where received_at < now() - interval '90 days';
  get diagnostics v_errors = row_count;
  return jsonb_build_object('raw_ingest', v_raw, 'ingest_error', v_errors);
end
$$;
revoke all on function ops.prune_ingest() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'raw-ingest-retention') then
    perform cron.unschedule('raw-ingest-retention');
  end if;
  perform cron.schedule('raw-ingest-retention', '17 18 * * *', 'select ops.prune_ingest()');   -- 4:17am Brisbane
end
$$;

-- ---------------------------------------------------------------------------
-- A wrong bottle is undone by a correction line, never by an edit. The line
-- names the water.logged line it undoes and counts for that line's day.
insert into ledger.event_kind (kind, area, default_tier, sources, payload_schema, expected_gap, note) values
('water.corrected', 'body', 'self_reported', '{app}',
  jsonb_build_object('type', 'object', 'required', to_jsonb(array['bottles', 'supersedes']),
    'properties', '{"bottles":{"type":"integer","minimum":-5,"maximum":-1},
      "supersedes":{"type":"string","pattern":"^[0-9a-fA-F-]{36}$"}}'::jsonb),
  null, 'Undoes a water.logged line it names. Counts for the day of that line.')
on conflict (kind) do update set payload_schema = excluded.payload_schema, sources = excluded.sources, note = excluded.note;

-- Water for a day. A second tap inside 60 seconds of the one before is the
-- same bottle sighted twice (a held Lock Screen control fires twice): it is
-- kept in the ledger and counted once here. A correction subtracts from the
-- day of the line it names; two corrections of the same line count once.
-- Never below zero. No logged line at all is unmeasured, not zero.
create function app._water(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with logged as (
    select e.id, e.occurred_at, coalesce((e.payload ->> 'bottles')::int, 1) as bottles,
           lag(e.occurred_at) over (order by e.occurred_at, e.received_at, e.id) as prev_at
      from ledger.event e
     where e.kind = 'water.logged' and e.day_key = p_day and e.occurred_at <= p_now
  ),
  counted as (
    select l.*, (l.prev_at is null or l.occurred_at - l.prev_at > interval '60 seconds') as counts from logged l
  ),
  corrections as (
    select distinct on (c.supersedes) c.id, (c.payload ->> 'bottles')::int as bottles, c.supersedes
      from ledger.event c
      join ledger.event l on l.id = c.supersedes and l.kind = 'water.logged' and l.day_key = p_day
     where c.kind = 'water.corrected' and c.occurred_at <= p_now
     order by c.supersedes, c.occurred_at, c.received_at, c.id
  ),
  sums as (
    select (select count(*) from counted) as logged_n,
           (select count(*) from counted where not counts) as duplicates,
           (select coalesce(sum(bottles), 0) from counted where counts) as logged_bottles,
           (select coalesce(sum(bottles), 0) from corrections) as corrected_bottles
  )
  select jsonb_build_object(
    'bottles', case when s.logged_n = 0 then null else greatest(0, s.logged_bottles + s.corrected_bottles) end,
    'tier', case when s.logged_n = 0 then 'unmeasured' else 'self_reported' end,
    'logged', case when s.logged_n = 0 then null else s.logged_bottles end,
    'duplicates', s.duplicates,
    'corrected', case when s.logged_n = 0 then null else s.corrected_bottles end,
    'last_logged_id', (select c.id from counted c
                        where c.counts and not exists (select 1 from corrections x where x.supersedes = c.id)
                        order by c.occurred_at desc limit 1),
    'event_ids', (select coalesce(jsonb_agg(to_jsonb(i.id)), '[]'::jsonb)
                    from (select id from counted union all select id from corrections) i))
  from sums s
$$;
revoke all on function app._water(date, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The night that ends on the morning of p_day (brief section 10, "Night" and
-- "Wake"). Charges are chained when a disconnect reconnects within 30
-- minutes (a pick-up inside the dock). The chain covering the most of 11pm to
-- 6am is the night's; the dock begins at the first charge in that chain that
-- reaches into the window, so a desk charge earlier in the evening is not the
-- dock, and a charge that began before 6pm can be. Pick-ups are disconnects
-- between the dock and the wake alarm. Time off the phone is the dock to the
-- alarm stop, never called sleep. Wake is the first alarm stop between 5am and
-- 11am, confirmed by 300 or more steps within 60 minutes, a place.left home
-- within 60 minutes, or a water tap within 20 minutes. Null fields mean unmeasured.
create or replace function app._night(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with win as (
    select app._at(p_day - 2, time '23:00') as c_from,   -- a charge up to 24 hours before the window may still be the dock
           app._at(p_day - 1, time '23:00') as w_start,
           app._at(p_day,     time '06:00') as w_end,
           app._at(p_day,     time '05:00') as a_from,
           app._at(p_day,     time '11:00') as a_to
  ),
  -- Every connect before the window closes, with its own charge: to the next disconnect, else the clock.
  connects as (
    select c.id, c.occurred_at as start_at,
           coalesce((select min(d.occurred_at) from ledger.event d
                      where d.kind = 'charger.disconnected' and d.occurred_at > c.occurred_at and d.occurred_at <= p_now), p_now) as charge_end
      from ledger.event c, win
     where c.kind = 'charger.connected'
       and c.occurred_at >= win.c_from and c.occurred_at < win.w_end and c.occurred_at <= p_now
  ),
  -- A connect that does not follow a disconnect by under 30 minutes starts a chain.
  starts as (
    select c.*
      from connects c
     where not exists (select 1 from ledger.event d
                        where d.kind = 'charger.disconnected'
                          and d.occurred_at < c.start_at
                          and d.occurred_at >= c.start_at - interval '30 minutes')
  ),
  -- A chain ends at the first disconnect with no reconnect inside 30 minutes.
  chains as (
    select s.id, s.start_at,
           coalesce((select min(d.occurred_at) from ledger.event d
                      where d.kind = 'charger.disconnected'
                        and d.occurred_at > s.start_at and d.occurred_at <= p_now
                        and not exists (select 1 from ledger.event c2
                                         where c2.kind = 'charger.connected'
                                           and c2.occurred_at > d.occurred_at
                                           and c2.occurred_at <= d.occurred_at + interval '30 minutes'
                                           and c2.occurred_at <= p_now)), p_now) as end_at
      from starts s
  ),
  chain as (
    select ch.*, least(ch.end_at, w.w_end) - greatest(ch.start_at, w.w_start) as covered
      from chains ch, win w
     where least(ch.end_at, w.w_end) > greatest(ch.start_at, w.w_start)
     order by covered desc, ch.start_at asc
     limit 1
  ),
  -- The dock begins at the first charge in the chain that reaches into the window.
  dock as (
    select c.id, c.start_at, ch.end_at
      from chain ch, win w, connects c
     where c.start_at >= ch.start_at and c.start_at < ch.end_at and c.charge_end > w.w_start
     order by c.start_at asc
     limit 1
  ),
  wake as (
    select a.id, a.occurred_at
      from ledger.event a, win
     where a.kind = 'alarm.stopped'
       and a.occurred_at >= win.a_from and a.occurred_at < win.a_to and a.occurred_at <= p_now
     order by a.occurred_at asc
     limit 1
  ),
  pickups as (
    select count(*) as n
      from ledger.event d, dock, win
     where d.kind = 'charger.disconnected'
       and d.occurred_at > dock.start_at
       and d.occurred_at < coalesce((select occurred_at from wake), least(p_now, win.w_end))
  ),
  confirmed as (
    select exists (select 1 from ledger.event s, wake w
                    where s.kind = 'health.steps' and s.payload ->> 'date' = p_day::text
                      and s.occurred_at >= w.occurred_at and s.occurred_at <= w.occurred_at + interval '60 minutes'
                      and (s.payload ->> 'steps')::int >= 300)
        or exists (select 1 from ledger.event l, wake w
                    where l.kind = 'place.left' and lower(l.payload ->> 'place') = 'home'
                      and l.occurred_at >= w.occurred_at and l.occurred_at <= w.occurred_at + interval '60 minutes')
        or exists (select 1 from ledger.event t, wake w
                    where t.kind = 'water.logged'
                      and t.occurred_at >= w.occurred_at and t.occurred_at <= w.occurred_at + interval '20 minutes') as yes
  )
  select jsonb_build_object(
    'docked_at', (select start_at from dock),
    'dock_event_id', (select id from dock),
    'dock_end_at', (select end_at from dock),
    'pickups', case when exists (select 1 from dock) then (select n from pickups) end,
    'off_phone_minutes', case when exists (select 1 from dock) and exists (select 1 from wake)
                              then round(extract(epoch from (select occurred_at from wake) - (select start_at from dock)) / 60)::int end,
    'wake_at', (select occurred_at from wake),
    'wake_event_id', (select id from wake),
    'wake_confirmed', case when exists (select 1 from wake) then (select yes from confirmed) end,
    'tier', case when exists (select 1 from dock) and exists (select 1 from wake) then 'measured' else 'unmeasured' end)
$$;

-- ---------------------------------------------------------------------------
-- App sessions for a day (brief section 10). Each app.opened pairs with the
-- next app.closed for the same app (a close with no app name closes any open
-- app). An open with no close is capped at 20 minutes and flagged; it also
-- ends where the same app opens again, and never runs past the day's end at
-- 4am. A close with no open is counted by the caller.
create or replace function app._app_sessions(p_day date, p_now timestamptz default now())
returns table (app text, start_at timestamptz, end_at timestamptz, minutes integer, flagged boolean, open_id uuid, close_id uuid)
language sql stable
set search_path = ''
as $$
  with opens as (
    select e.id, e.occurred_at, lower(e.payload ->> 'app') as app
      from ledger.event e
     where e.kind = 'app.opened' and e.day_key = p_day and e.occurred_at <= p_now
  ),
  paired as (
    select o.id, o.app, o.occurred_at as start_at, c.id as close_id, c.occurred_at as next_close,
           (select min(o2.occurred_at) from opens o2 where o2.app = o.app and o2.occurred_at > o.occurred_at) as next_open
      from opens o
      left join lateral (select x.id, x.occurred_at from ledger.event x
                          where x.kind = 'app.closed' and x.occurred_at > o.occurred_at and x.occurred_at <= p_now
                            and (lower(x.payload ->> 'app') = o.app or x.payload ->> 'app' is null)
                          order by x.occurred_at asc limit 1) c on true
  ),
  ended as (
    select p.app, p.start_at, p.id, p.close_id,
           p.next_close is not null and (p.next_open is null or p.next_close <= p.next_open) as closed,
           case when p.next_close is not null and (p.next_open is null or p.next_close <= p.next_open) then p.next_close
                else least(p.start_at + interval '20 minutes', p_now, coalesce(p.next_open, p_now), app._at(p_day + 1, time '04:00')) end as end_at
      from paired p
  )
  select e.app, e.start_at, e.end_at,
         round(extract(epoch from e.end_at - e.start_at) / 60)::int as minutes,
         not e.closed as flagged,
         e.id as open_id,
         case when e.closed then e.close_id end as close_id
    from ended e
   order by e.start_at
$$;

-- ---------------------------------------------------------------------------
-- Today. Every key the page reads is kept. New: `tonight` (is the phone on
-- the charger now, by the latest charger event of the last 24 hours, the same
-- fact N1 reads), `apps.open_now`, water from app._water, and the Survival
-- card: on a Survival day the block slot of the Now card gives way to the
-- minimum list. The Now card order is otherwise the brief's: an open craving
-- or a slip follow-up; a risk event inside three hours (slot kept); an overdue
-- non-negotiable (the clean tap after 8pm, the morning check-in before 9am,
-- water after 1pm); the current block; else the next.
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
begin
  if not app._is_owner() then
    return null;
  end if;

  v_night := app._night(v_day, p_now);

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
                                  and o.occurred_at >= app._at(v_day, time '20:00')),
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
                                and not exists (select 1 from app._app_sessions(v_day, p_now) x where x.close_id = c.id)),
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
             and coalesce((m.payload ->> 'date')::date, m.day_key) = v_day
           order by m.occurred_at desc, m.received_at desc limit 1),
         (select (m.payload ->> 'clean')::boolean from ledger.event m
           where m.kind = 'clean.status' and m.payload ->> 'substance' = 'vape' and m.occurred_at <= p_now
             and coalesce((m.payload ->> 'date')::date, m.day_key) = v_day
           order by m.occurred_at desc, m.received_at desc limit 1)
    into v_weed, v_vape;

  if v_craving.id is not null then
    v_card := jsonb_build_object('kind', 'craving',
      'title', format('Craving at %s, %s. Did it pass?', to_char(v_craving.occurred_at at time zone 'Australia/Brisbane', 'FMHH12:MIam'), v_craving.need),
      'body', 'Ten minutes. Do one replacement, then answer.',
      'url', '/clean?craving=' || v_craving.id::text);
  elsif v_slip.id is not null then
    v_card := jsonb_build_object('kind', 'slip',
      'title', format('Slip logged at %s.', to_char(v_slip.occurred_at at time zone 'Australia/Brisbane', 'FMHH12:MIam')),
      'body', 'One slip is data. Back on plan at the next block.',
      'url', '/clean');
  -- Risk events inside three hours: plan.risk_event does not exist yet (slice 1b). The slot is kept here.
  elsif (v_clock >= time '20:00' or v_small) and (v_weed is null or v_vape is null) then
    v_card := jsonb_build_object('kind', 'clean_tap',
      'title', 'Mark today clean.',
      'body', case when v_weed is null and v_vape is null then 'One tap for weed, one for nicotine. Not marked is not a pass.'
                   when v_weed is null then 'Weed is not marked yet. Not marked is not a pass.'
                   else 'Nicotine is not marked yet. Not marked is not a pass.' end,
      'url', '/clean');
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
                case when v_weed is null or v_vape is null then 'clean' end], null);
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
    'quick_actions', '[{"title":"Craving","url":"/clean?log=1"},{"title":"Note","url":"/inbox?new=1"},{"title":"Check-in","url":"/?checkin=1"},{"title":"Water","url":"/?water=1"}]'::jsonb
  );
end
$$;

-- ---------------------------------------------------------------------------
-- The Timeline: the day replayed. Segments are typed; a point event is a
-- segment with start_at = end_at. Any waking gap over 90 minutes with no
-- event, and not inside a measured segment, is unknown. Bank-feed rows are
-- stamped 4am on the bank's date, so they are typed (purchase, credit,
-- transfer) but say nothing about when he was awake: they set no waking start
-- and sit in no gap. The waking day runs from the alarm stop (else the end of
-- the morning dock, else the first phone event) to tonight's dock (else now,
-- else the end of the day).
create or replace function app.timeline(p_day date default null, p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_day      date := coalesce(p_day, app._day_key(p_now));
  v_start    timestamptz;
  v_end      timestamptz;
  v_cut      timestamptz;
  v_night    jsonb;
  v_segments jsonb := '[]'::jsonb;
  v_gaps     jsonb := '[]'::jsonb;
  v_wstart   timestamptz;
  v_wend     timestamptz;
begin
  if not app._is_owner() then
    return null;
  end if;
  v_start := app._at(v_day, time '04:00');
  v_end   := v_start + interval '24 hours';
  v_cut   := least(v_end, p_now);
  v_night := app._night(v_day, p_now);

  -- Charger intervals that overlap the day, wherever they began. Off the
  -- phone when they cover part of a night window (11pm to 6am either side),
  -- else just on the charger. An interval ends at the next charger event: a
  -- disconnect ends it with its id; a second connect proves a missed
  -- disconnect, so the interval ends there with no end id.
  with connects as (
    select c.id, c.occurred_at as start_at, nx.occurred_at as next_at, nx.kind as next_kind, nx.id as next_id
      from ledger.event c
      left join lateral (select d.id, d.kind, d.occurred_at from ledger.event d
                          where d.kind in ('charger.disconnected', 'charger.connected')
                            and d.occurred_at > c.occurred_at and d.occurred_at <= v_cut
                          order by d.occurred_at, d.received_at limit 1) nx on true
     where c.kind = 'charger.connected' and c.occurred_at >= v_start - interval '36 hours' and c.occurred_at < v_cut
  ),
  bounded as (
    select c.id, c.start_at, coalesce(c.next_at, v_cut) as end_at,
           case when c.next_kind = 'charger.disconnected' then c.next_id end as end_id
      from connects c
  ),
  clipped as (
    select c.id, c.end_id, greatest(c.start_at, v_start) as s, least(c.end_at, v_cut) as e, c.start_at as raw_start, c.end_at as raw_end
      from bounded c
     where least(c.end_at, v_cut) > greatest(c.start_at, v_start)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'start_at', s, 'end_at', e,
           'type', case when (raw_start < app._at(v_day, time '06:00') and raw_end > app._at(v_day - 1, time '23:00'))
                          or (raw_start < app._at(v_day + 1, time '06:00') and raw_end > app._at(v_day, time '23:00'))
                        then 'off_phone' else 'charger' end,
           'label', case when (raw_start < app._at(v_day, time '06:00') and raw_end > app._at(v_day - 1, time '23:00'))
                          or (raw_start < app._at(v_day + 1, time '06:00') and raw_end > app._at(v_day, time '23:00'))
                         then 'Off the phone' else 'On the charger' end,
           'tier', 'measured',
           'event_ids', app._ids(id, end_id))), '[]'::jsonb)
    into v_segments
    from clipped;

  -- App sessions.
  v_segments := v_segments || coalesce((
    select jsonb_agg(jsonb_build_object(
             'start_at', s.start_at, 'end_at', s.end_at, 'type', 'app_session',
             'label', format('%s, %s min%s', initcap(s.app), s.minutes, case when s.flagged then ' (no close seen)' else '' end),
             'tier', 'measured', 'event_ids', app._ids(s.open_id, s.close_id)))
      from app._app_sessions(v_day, p_now) s), '[]'::jsonb);

  -- Walks and gym sessions from place events.
  v_segments := v_segments || coalesce((
    select jsonb_agg(jsonb_build_object(
             'start_at', l.occurred_at, 'end_at', coalesce(a.occurred_at, v_cut),
             'type', case when lower(l.payload ->> 'place') = 'home' then 'walk' else 'gym' end,
             'label', case when lower(l.payload ->> 'place') = 'home' then 'Out of the house' else 'At the gym' end,
             'tier', 'measured', 'event_ids', app._ids(l.id, a.id)))
      from ledger.event l
      left join lateral (select x.id, x.occurred_at from ledger.event x
                          where x.occurred_at > l.occurred_at and x.occurred_at <= v_cut
                            and lower(x.payload ->> 'place') = lower(l.payload ->> 'place')
                            and x.kind = case when lower(l.payload ->> 'place') = 'home' then 'place.arrived' else 'place.left' end
                          order by x.occurred_at limit 1) a on true
     where l.day_key = v_day and l.occurred_at <= p_now
       and ((l.kind = 'place.left' and lower(l.payload ->> 'place') = 'home')
         or (l.kind = 'place.arrived' and lower(l.payload ->> 'place') = 'gym'))), '[]'::jsonb);

  -- Point events.
  v_segments := v_segments || coalesce((
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'start_at', e.occurred_at, 'end_at', e.occurred_at,
             'type', case e.kind
                       when 'alarm.stopped' then 'wake'
                       when 'pay.tapped' then 'purchase' when 'bank.notified' then 'purchase'
                       when 'txn.synced' then case when coalesce((e.payload ->> 'transfer')::boolean, false) then 'transfer'
                                                   when (e.payload ->> 'amount')::numeric > 0 then 'credit'
                                                   else 'purchase' end
                       when 'craving.logged' then 'craving' when 'craving.resolved' then 'craving'
                       when 'checkin.morning' then 'checkin' when 'checkin.evening' then 'checkin'
                       when 'note.captured' then 'note'
                       when 'plan.block_done' then 'block' when 'plan.block_skipped' then 'block'
                       else 'other' end,
             'label', case e.kind
                        when 'alarm.stopped' then 'Up at ' || to_char(e.occurred_at at time zone 'Australia/Brisbane', 'FMHH24:MI')
                        when 'pay.tapped' then coalesce('Paid ' || (e.payload ->> 'merchant'), 'Apple Pay tap')
                                              || coalesce(', $' || (e.payload ->> 'amount'), '')
                        when 'bank.notified' then 'Bank alert' || coalesce(' from ' || (e.payload ->> 'app'), '')
                        when 'txn.synced' then coalesce((e.payload ->> 'payee') || ', ', '')
                                              || case when coalesce((e.payload ->> 'transfer')::boolean, false) then 'transfer'
                                                      when (e.payload ->> 'amount')::numeric > 0 then 'credit'
                                                      else 'bank feed' end
                                              || coalesce(' $' || abs((e.payload ->> 'amount')::numeric)::text, '')
                        when 'craving.logged' then format('Craving: %s, %s of 5', e.payload ->> 'need', e.payload ->> 'intensity')
                        when 'craving.resolved' then case when (e.payload ->> 'passed')::boolean then 'Craving passed' else 'Craving did not pass' end
                        when 'checkin.morning' then 'Morning check-in, energy ' || (e.payload ->> 'energy')
                        when 'checkin.evening' then 'Evening check-in'
                        when 'note.captured' then 'Note: ' || left(e.payload ->> 'text', 80)
                        when 'plan.block_done' then coalesce((select t.title from plan.block_template t where t.id = e.payload ->> 'block_id'), 'Block') || ' done'
                        when 'plan.block_skipped' then coalesce((select t.title from plan.block_template t where t.id = e.payload ->> 'block_id'), 'Block') || ' skipped'
                        when 'water.logged' then 'Water'
                        when 'water.corrected' then 'Water: a bottle undone'
                        when 'health.steps' then (e.payload ->> 'steps') || ' steps'
                        when 'clean.status' then format('%s: %s', e.payload ->> 'substance', case when (e.payload ->> 'clean')::boolean then 'clean' else 'slipped' end)
                        when 'slip.logged' then 'Slip: ' || (e.payload ->> 'substance')
                        else e.kind end,
             'tier', e.tier,
             'back_dated', case when e.kind = 'txn.synced' then true end,
             'event_ids', jsonb_build_array(e.id))))
      from ledger.event e
     where e.day_key = v_day and e.occurred_at <= p_now
       and e.kind not in ('test.ping', 'heartbeat', 'charger.connected', 'charger.disconnected',
                          'app.opened', 'app.closed', 'place.left', 'place.arrived')), '[]'::jsonb);

  -- Unknown gaps in the waking day. The waking day needs evidence that it
  -- began: the alarm stop, the end of the morning dock, or the first event
  -- from the phone. A day with none has no waking gaps, because nothing is
  -- known about it. A pair of points inside a measured segment (a gym
  -- session, a walk, an app session, the night dock) is not a gap; a daytime
  -- charge is, because the charger says nothing about what he did.
  v_wstart := coalesce((v_night ->> 'wake_at')::timestamptz,
                       (select max((s ->> 'end_at')::timestamptz) from jsonb_array_elements(v_segments) s
                         where s ->> 'type' = 'off_phone' and (s ->> 'end_at')::timestamptz < app._at(v_day, time '12:00')),
                       (select min((s ->> 'start_at')::timestamptz) from jsonb_array_elements(v_segments) s
                         where not coalesce((s ->> 'back_dated')::boolean, false)));
  v_wend := least(v_cut, coalesce((select min((s ->> 'start_at')::timestamptz) from jsonb_array_elements(v_segments) s
                                    where s ->> 'type' = 'off_phone' and (s ->> 'start_at')::timestamptz >= app._at(v_day, time '20:00')), v_cut));

  with segs as (
    select (s ->> 'start_at')::timestamptz as s_at, (s ->> 'end_at')::timestamptz as e_at, s ->> 'type' as type
      from jsonb_array_elements(v_segments) s
     where not coalesce((s ->> 'back_dated')::boolean, false)
  ),
  points as (
    select s_at as t from segs
    union select e_at from segs
    union select v_wstart union select v_wend
  ),
  inside as (
    select t from points where v_wstart is not null and t >= v_wstart and t <= v_wend
  ),
  ordered as (
    select t, lead(t) over (order by t) as next_t from inside
  )
  select coalesce(jsonb_agg(jsonb_build_object('start_at', o.t, 'end_at', o.next_t) order by o.t), '[]'::jsonb)
    into v_gaps
    from ordered o
   where o.next_t is not null and o.next_t - o.t > interval '90 minutes'
     and not exists (select 1 from segs g
                      where g.type <> 'charger' and g.s_at < g.e_at
                        and g.s_at <= o.t and g.e_at >= o.next_t);

  return jsonb_build_object(
    'day_key', v_day,
    'day_start', v_start,
    'day_end', v_end,
    'as_at', p_now,
    'segments', (select coalesce(jsonb_agg(s order by (s ->> 'start_at')::timestamptz, (s ->> 'end_at')::timestamptz), '[]'::jsonb)
                   from jsonb_array_elements(v_segments) s),
    'unknown_gaps', v_gaps,
    'waking', jsonb_build_object('start_at', v_wstart, 'end_at', v_wend));
end
$$;

-- ---------------------------------------------------------------------------
-- Feeds. A phone kind is alive by its last occurred_at. The bank feed is
-- stamped 4am on the bank's date by design, so its liveness is delivery: the
-- latest received_at, or the last successful pull (ops.setting
-- pocketsmith_last_pull) when that is later, because a quiet weekend sends no
-- rows while the pull still runs. When the rules agent's ops.feed_health
-- exists (N14 and verify:feeds read it) its clocks are used; until then the
-- same rule is computed here. `pull` carries the last pull's outcome as the
-- pull function records it (counts and reasons, no payees).
create or replace function app.feeds() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_parse      boolean := to_regprocedure('money.parse_alert(text,text)') is not null;
  v_health     boolean := to_regprocedure('ops.feed_health(timestamptz)') is not null;
  v_pull       timestamptz;
  v_rows       jsonb;
  v_feeds      jsonb;
  v_checks     jsonb;
  v_unreadable jsonb := '[]'::jsonb;
  v_row        record;
  v_parsed     jsonb;
  v_result     jsonb;
  v_error      jsonb;
begin
  if not app._is_owner() then
    return null;
  end if;

  begin
    select s.value::timestamptz into v_pull from ops.setting s where s.key = 'pocketsmith_last_pull';
  exception when others then
    v_pull := null;
  end;
  begin
    select s.value::jsonb into v_result from ops.setting s where s.key = 'pocketsmith_last_result';
  exception when others then
    v_result := null;
  end;
  begin
    select s.value::jsonb into v_error from ops.setting s where s.key = 'pocketsmith_last_error';
  exception when others then
    v_error := null;
  end;

  -- Both clocks per kind, from the shared view when it exists.
  if v_health then
    execute $q$
      select coalesce(jsonb_agg(jsonb_build_object(
               'kind', f.kind, 'clock', f.gap_clock,
               'last_occurred_at', f.last_occurred_at, 'last_delivered_at', f.last_delivered_at, 'events', f.events)), '[]'::jsonb)
        from ops.feed_health(now()) f $q$
      into v_rows;
  else
    select coalesce(jsonb_agg(jsonb_build_object(
             'kind', k.kind, 'clock', case when k.kind = 'txn.synced' then 'received' else 'occurred' end,
             'last_occurred_at', l.last_occurred_at, 'last_delivered_at', l.last_delivered_at, 'events', l.n)), '[]'::jsonb)
      into v_rows
      from ledger.event_kind k
      cross join lateral (select max(e.occurred_at) as last_occurred_at, max(e.received_at) as last_delivered_at, count(*) as n
                            from ledger.event e
                           where e.kind = k.kind and e.occurred_at <= now() and e.received_at <= now()) l
     where k.kind <> 'test.ping';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'kind', k.kind, 'area', k.area,
           'last_seen_at', case when r.events = 0 then null else m.at end,
           'last_occurred_at', r.last_occurred_at,
           'last_delivered_at', r.last_delivered_at,
           'clock', case r.clock when 'received' then 'received_at' else 'occurred_at' end,
           'last_event_id', (select x.id from ledger.event x
                              where x.kind = k.kind and x.occurred_at <= now() and x.received_at <= now()
                              order by x.occurred_at desc, x.received_at desc limit 1),
           'events', r.events,
           'expected_gap', k.expected_gap::text,
           'status', case when r.events = 0 then 'never'
                          when k.expected_gap is not null and now() - m.at > k.expected_gap then 'stale'
                          else 'ok' end,
           'tier', coalesce(k.default_tier, 'stated_per_event')) order by k.area, k.kind), '[]'::jsonb)
    into v_feeds
    from jsonb_to_recordset(v_rows) as r(kind text, clock text, last_occurred_at timestamptz, last_delivered_at timestamptz, events bigint)
    join ledger.event_kind k on k.kind = r.kind
    cross join lateral (select case when r.clock = 'received'
                                    then greatest(r.last_delivered_at, case when r.kind = 'txn.synced' then v_pull end)
                                    else r.last_occurred_at end as at) m
   where k.kind <> 'test.ping';

  select coalesce(jsonb_agg(jsonb_build_object(
           'check_key', c.check_key, 'verdict', c.verdict, 'ran_at', c.ran_at, 'detail', c.detail, 'duration_ms', c.duration_ms)
           order by c.check_key), '[]'::jsonb)
    into v_checks
    from (select distinct on (check_key) * from ops.check_run order by check_key, ran_at desc) c;

  for v_row in
    select e.id, e.kind, e.occurred_at, e.payload
      from ledger.event e
     where e.kind in ('pay.tapped', 'bank.notified') and e.occurred_at > now() - interval '7 days'
     order by e.occurred_at desc
  loop
    if v_row.kind = 'pay.tapped' then
      if v_row.payload ? 'raw' and not v_row.payload ? 'amount' then
        v_unreadable := v_unreadable || jsonb_build_object('id', v_row.id, 'kind', v_row.kind, 'occurred_at', v_row.occurred_at,
                          'app', 'Wallet', 'raw', v_row.payload ->> 'raw');
      end if;
    else
      v_parsed := null;
      if v_parse then
        execute 'select money.parse_alert($1, $2)' into v_parsed
          using v_row.payload ->> 'app', coalesce(v_row.payload ->> 'raw', v_row.payload ->> 'body');
      end if;
      if v_parsed is null then
        v_unreadable := v_unreadable || jsonb_build_object('id', v_row.id, 'kind', v_row.kind, 'occurred_at', v_row.occurred_at,
                          'app', v_row.payload ->> 'app', 'raw', coalesce(v_row.payload ->> 'raw', v_row.payload ->> 'body'));
      end if;
    end if;
  end loop;

  return jsonb_build_object('as_at', now(), 'parser_present', v_parse,
                            'feeds', v_feeds, 'checks', v_checks, 'unreadable', v_unreadable,
                            'pull', jsonb_build_object('last_pull_at', v_pull, 'last_result', v_result, 'last_error', v_error));
end
$$;

-- ---------------------------------------------------------------------------
-- Setup: the existing keys, plus one ordered step per phone step in RUNBOOK
-- Part 4, each proven by evidence in the ledger, the nudge log or the
-- settings. Never by David's say-so. A step with a freshness window goes
-- stale when its evidence is older than the window. The nightly-checks step
-- is proven only by a PASS: a FAIL shows red as 'stale' with its verdict and
-- age (the three states the Setup page draws), a DID_NOT_RUN is 'waiting'.
-- DOS Note and DOS Water live on the Lock Screen controls (decision of 9 December).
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
    select * from dev where source = 'iphone' order by (name = 'iphone-17-pro') desc, created_at desc limit 1
  ),
  push as (
    select (select count(*) from ops.push_subscription s where s.user_id = auth.uid() and s.revoked_at is null) as subscriptions,
           (select max(n.sent_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid()) as last_sent_at,
           (select n.delivered from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid() order by n.sent_at desc limit 1) as last_delivered,
           (select max(n.opened_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid()) as last_opened_at,
           (select max(n.sent_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id where s.user_id = auth.uid() and n.delivered) as last_delivered_at
  ),
  last_of as (
    -- Latest iphone event per kind, and per app for app.opened.
    select e.kind, lower(e.payload ->> 'app') as app, max(e.occurred_at) as at
      from ledger.event e
     where e.source = 'iphone'
     group by e.kind, lower(e.payload ->> 'app')
  ),
  seen as (
    select (select max(at) from last_of where kind = 'heartbeat') as heartbeat,
           (select max(e.occurred_at) from ledger.event e where e.source = 'iphone' and e.kind <> 'test.ping') as any_iphone,
           (select max(e.occurred_at) from ledger.event e where e.source = 'iphone' and e.kind = 'test.ping') as ping,
           (select max(at) from last_of where kind = 'craving.logged') as craving,
           (select max(n.acted_at) from nudge.sent n where n.rule_key = 'N6' and n.acted_at is not null) as n6_acted,
           (select max(at) from last_of where kind = 'charger.connected') as connected,
           (select max(at) from last_of where kind = 'charger.disconnected') as disconnected,
           (select max(at) from last_of where kind = 'alarm.stopped') as wake,
           (select max(at) from last_of where kind = 'app.opened' and app = 'instagram') as instagram,
           (select max(at) from last_of where kind = 'app.opened' and app = 'tiktok') as tiktok,
           (select max(at) from last_of where kind = 'pay.tapped') as tap,
           (select max(at) from last_of where kind = 'bank.notified') as bank,
           (select max(at) from last_of where kind = 'note.captured') as note,
           (select max(at) from last_of where kind = 'water.logged') as water,
           (select max(at) from last_of where kind = 'checkin.morning') as morning,
           (select max(at) from last_of where kind = 'checkin.evening') as evening,
           (select max(at) from last_of where kind = 'health.steps') as steps,
           -- The bank feed by delivery or the last pull, never by the bank's date (rows are stamped 4am on it).
           (select case when count(*) > 0
                        then greatest(max(e.received_at),
                                      (select s.value::timestamptz from ops.setting s
                                        where s.key = 'pocketsmith_last_pull' and s.value ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}')) end
              from ledger.event e where e.kind = 'txn.synced') as pocketsmith,
           (select value::timestamptz from ops.setting where key = 'rules_last_tick') as tick,
           (select max(ran_at) from ops.check_run where check_key = 'verify:clock') as clock_check,
           (select verdict from ops.check_run where check_key = 'verify:clock' order by ran_at desc limit 1) as clock_verdict,
           (select email_confirmed_at from auth.users where id = auth.uid()) as confirmed
  ),
  steps as (
    select * from (values
      (1,  'app',        'App installed and signed in',    '4.1',
           (select coalesce(confirmed, now()) from seen), null::interval,
           'Signed in on this device', 'Install the app from Safari and sign in with the emailed code', null::text),
      (2,  'alerts',     'Alerts on',                      '4.2',
           case when (select subscriptions from push) > 0 then (select last_delivered_at from push) end, null,
           'Registered; last alert delivered', 'Turn on alerts, then send the test alert', null),
      (3,  'phone_key',  'The phone''s key',               '4.3 step 2',
           (select created_at from phone), null,
           'Device ' || (select name from phone) || ' is active', 'Run scripts/new-device.sh make iphone-17-pro on the Mac, then tap DOS Config', null),
      (4,  'heartbeat',  'The phone is logging',           '4.3 step 5',
           (select heartbeat from seen), interval '26 hours',
           'Heartbeat from DOS Config', 'Tap DOS Config on the phone', null),
      (5,  'ping',       'DOS Ping reaches the ledger',    '4.3 step 5',
           (select greatest(ping, any_iphone) from seen), interval '24 hours',
           'A line from the phone', 'Tap DOS Ping on the phone', null),
      (6,  'craving',    'DOS Craving',                    '4.3, the craving test',
           (select craving from seen), null,
           'A craving logged from the phone', 'Hold the Action Button, pick a need and a strength', null),
      (7,  'n6',         'The 10-minute follow-up, acted on', '4.3, the craving test, step 3',
           (select n6_acted from seen), null,
           'Did it pass? answered after the alert', 'Answer the "Did it pass?" alert on Clean', null),
      (8,  'charger',    'Charger automations',            '4.3 step 7',
           (select case when connected is not null and disconnected is not null then least(connected, disconnected) end from seen), interval '48 hours',
           'Both a dock and a pick-up logged', 'Make the two charger automations by hand, then plug in and unplug', null),
      (9,  'action_button', 'Action Button runs DOS Craving', '4.4 step 1',
           (select craving from seen), null,
           'A craving logged from the phone', 'Settings > Action Button > Shortcut > DOS Craving, then hold it', null),
      (10, 'wake',       'DOS Wake (alarm stopped)',       '4.3',
           (select wake from seen), interval '48 hours',
           'Alarm stop logged', 'Make the alarm automation, then stop tomorrow''s alarm', null),
      (11, 'apps',       'Instagram and TikTok automations', '4.3',
           (select case when instagram is not null and tiktok is not null then least(instagram, tiktok) end from seen), interval '7 days',
           'Both apps logged an open',
           (select case when instagram is null and tiktok is null then 'Make the four app automations, then open each app once'
                        when instagram is null then 'TikTok seen; Instagram has not logged an open yet'
                        else 'Instagram seen; TikTok has not logged an open yet' end from seen), null),
      (12, 'tap',        'DOS Tap (Apple Pay)',            '4.3',
           (select tap from seen), interval '7 days',
           'A tap logged from Wallet', 'Make the Wallet automation, then pay for something with the phone', null),
      (13, 'bank',       'DOS Bank (bank alerts)',         '4.3',
           (select bank from seen), interval '7 days',
           'A bank alert captured', 'Make a notification automation per bank app; best effort, never an exit test', null),
      (14, 'note',       'DOS Note (Lock Screen control)', '4.4 step 2',
           (select note from seen), null,
           'A note captured from the phone', 'Hold the Lock Screen, Customise, set a control to Shortcut > DOS Note, then hold it and speak one', null),
      (15, 'water',      'DOS Water (Lock Screen control)', '4.6',
           (select water from seen), null,
           'A bottle logged from the phone', 'Set the other Lock Screen control to Shortcut > DOS Water, then hold it once', null),
      (16, 'morning',    'DOS Morning',                    '4.7',
           (select morning from seen), null,
           'A morning check-in from the phone', 'Run DOS Morning once', null),
      (17, 'evening',    'DOS Evening',                    '4.7',
           (select evening from seen), null,
           'An evening check-in from the phone', 'Run DOS Evening once', null),
      (18, 'steps',      'DOS Steps (Apple Health)',       '4.3',
           (select steps from seen), interval '26 hours',
           'A step total from Health', 'Run DOS Steps once and allow Health access', null),
      (19, 'pocketsmith', 'PocketSmith feed',              '5.2',
           (select pocketsmith from seen), interval '48 hours',
           'Transactions synced', 'Connect the banks in PocketSmith and enter the developer key', null),
      (20, 'tick',       'The rules tick',                 'Part 10',
           (select tick from seen), interval '3 minutes',
           'Tick ran', 'The one-minute tick has never run: tell Claude Code', null),
      (21, 'checks',     'Nightly checks',                 'Part 10',
           (select clock_check from seen), interval '26 hours',
           'verify:clock ' || coalesce((select clock_verdict from seen), ''),
           case (select clock_verdict from seen)
             when 'DID_NOT_RUN' then 'verify:clock ran but had nothing to judge yet'
             else 'No check has run yet: the nightly job starts at 3am' end,
           case (select clock_verdict from seen) when 'FAIL' then 'stale' when 'DID_NOT_RUN' then 'waiting' end)
    ) v(ord, key, title, how, at, fresh_for, seen_text, todo_text, force)
  ),
  scored as (
    select s.*,
           coalesce(s.force,
                    case when s.at is null then 'waiting'
                         when s.fresh_for is null or now() - s.at <= s.fresh_for then 'proven'
                         else 'stale' end) as state
      from steps s
  )
  select case when not app._is_owner() then null else jsonb_build_object(
    'phone', (select jsonb_build_object(
                'name', name, 'made_at', created_at, 'last_seen_at', last_seen_at,
                'last_heartbeat_at', last_heartbeat_at, 'events', events, 'pings', pings)
              from phone),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object(
                  'name', name, 'source', source, 'made_at', created_at,
                  'last_seen_at', last_seen_at, 'events', events, 'pings', pings) order by created_at), '[]'::jsonb)
                from dev),
    'push', (select to_jsonb(push) from push),
    'rules_last_tick', (select tick from seen),
    'owner_set', (select value::uuid = auth.uid() from ops.setting where key = 'owner_user_id'),
    'as_at', now(),
    'steps', (select jsonb_agg(jsonb_build_object(
                'key', key, 'title', title, 'state', state, 'at', at, 'how', how,
                'evidence', case state when 'waiting' then todo_text
                                       when 'proven' then seen_text
                                       else format('%s %s ago', seen_text, app._age(now() - at)) end) order by ord)
              from scored),
    'proven', (select count(*) from scored where state = 'proven'),
    'of', (select count(*) from scored)
  ) end
$$;

-- ---------------------------------------------------------------------------
-- The app's writes. water.corrected joins the list; its `supersedes` is
-- carried onto the event so the ledger links the correction to the line it
-- undoes, and the line must be a water.logged line. Idempotency and schema
-- validation stay in ledger.ingest.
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
                                     'plan.block_done', 'plan.block_skipped') then
    return jsonb_build_object('accepted', 0, 'duplicates', 0,
             'rejected', jsonb_build_array(jsonb_build_object('index', 0, 'kind', p_kind, 'reason', 'kind_not_allowed_from_app')),
             'ids', '[]'::jsonb, 'settled', '[]'::jsonb);
  end if;
  select key_hash into v_hash from ops.device where name = 'app' and source = 'app' and revoked_at is null;
  if v_hash is null then
    raise exception 'the app device is missing';
  end if;
  select default_tier into v_tier from ledger.event_kind where kind = p_kind;
  v_event := jsonb_build_object(
    'kind', p_kind,
    'occurred_at', to_char(coalesce(p_occurred_at, now()) at time zone 'Australia/Brisbane', 'YYYY-MM-DD"T"HH24:MI:SS') || '+10:00',
    'payload', coalesce(p_payload, '{}'::jsonb),
    'idem', coalesce(p_idem, gen_random_uuid()::text));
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
  v_body := jsonb_build_object('events', jsonb_build_array(v_event));
  return ledger.ingest(v_hash, v_body);
end
$$;

-- ---------------------------------------------------------------------------
-- The reply channel. One card for the newest event when it is under 60
-- seconds old. The craving card's title is the why line; its body is the
-- replacement line the pack shows for the need (phone/make.py NEEDS, the same
-- five strings) and the record so far. app.opened: minutes used of the 60 and
-- the opens since 8pm across both tracked apps, the number Today shows.
-- alarm.stopped: the wake time and, when the night is measured, the time off
-- the phone. checkin.morning: the mode it set.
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
       and o.occurred_at >= app._at(e.day_key, time '20:00') and o.occurred_at <= e.occurred_at;
    return jsonb_build_object(
      'title', initcap(e.payload ->> 'app'),
      'body', format('%s of 60 minutes used today.', v_minutes)
              || case when e.occurred_at >= app._at(e.day_key, time '20:00')
                      then format(' %s open since 8pm.', app._ordinal(v_opens)) else '' end,
      'open', '/');
  end if;

  if e.kind = 'alarm.stopped' then
    v_night := app._night(e.day_key, p_now);
    return jsonb_build_object(
      'title', 'Up at ' || to_char(e.occurred_at at time zone 'Australia/Brisbane', 'FMHH24:MI') || '.',
      'body', 'Water, then the walk.'
              || case when v_night ->> 'tier' = 'measured'
                      then format(' %s h %s min off the phone.', (v_night ->> 'off_phone_minutes')::int / 60, (v_night ->> 'off_phone_minutes')::int % 60)
                      else '' end,
      'open', '/');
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
-- The Clean screen, owner-gated like every other screen. The body is that of
-- 20261209080000 with the guard changed.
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
  select case when not app._is_owner() then null else jsonb_build_object(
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

-- ---------------------------------------------------------------------------
-- The week David decided on 9 December (docs/DECISIONS.md, 9 Dec) replaces
-- the spec's draft rows. Monday to Thursday are gym days, 11 to 1; Friday
-- swaps the gym for a long walk. Work ends at 4; a walk and then learning or
-- building run to 6. Dinner 6:30. Evening check-in at 9. Dock at 10:15, read,
-- lights out by 11; a show only Friday and Saturday. Weekend alarm 8:30;
-- pickleball on the weekend (Saturday's sport or gym slot, Sunday's long
-- walk), the week planned Sunday evening (spec, "Weekend design"). Where the
-- decisions give no clock time the spec's draft time is kept. Block ids stay
-- weekday-HHMM-kind. An idempotent upsert: rows not in this set are removed,
-- so re-running it leaves the same 75 rows. The weekday is Postgres's: 0
-- Sunday to 6 Saturday. Block events name blocks by id (weekday-HHMM-kind).
comment on table plan.block_template is 'The weekly timetable, David''s decided week of 9 December (DECISIONS). id is weekday-HHMM-kind, which plan.block_done and plan.block_skipped events name as block_id.';

with rows (weekday, start_local, end_local, title, kind) as (
  -- Monday to Friday, shared.
  select d, b.start_local, b.end_local, b.title, b.kind
    from generate_series(1, 5) as d
   cross join (values
     (time '07:30', time '07:40', 'Up: stop the alarm, water, one-tap check-in', 'other'),
     (time '07:40', time '08:10', 'Fake-commute walk, morning light, podcast', 'walk'),
     (time '08:10', time '08:30', 'Coffee, top 3 written, five quiet minutes', 'other'),
     (time '08:30', time '11:00', 'Work block', 'work'),
     (time '16:00', time '16:30', 'Walk, steps check', 'walk'),
     (time '16:30', time '18:00', 'Learning or building', 'learning'),
     (time '18:30', time '19:30', 'Dinner with family', 'other'),
     (time '19:30', time '21:00', 'Ellie (two or three evenings a week), family, sport or free time', 'other'),
     (time '21:00', time '22:15', 'Evening check-in, gratitude, tomorrow''s plan, room reset', 'other')
   ) as b(start_local, end_local, title, kind)
  union all
  -- Monday to Thursday: gym days.
  select d, b.start_local, b.end_local, b.title, b.kind
    from generate_series(1, 4) as d
   cross join (values
     (time '11:00', time '13:00', 'Gym', 'gym'),
     (time '13:00', time '13:30', 'Lunch with protein', 'other'),
     (time '13:30', time '16:00', 'Work: prospecting, or deep work on the top priority', 'work'),
     (time '22:15', time '23:00', 'Wind-down: dock the phone at 10:15, read in bed, lights out by 11', 'winddown')
   ) as b(start_local, end_local, title, kind)
  union all
  -- Friday: the long walk instead of the gym; a show is allowed at night.
  select 5, b.start_local, b.end_local, b.title, b.kind
    from (values
     (time '11:00', time '12:00', 'Long walk or run (no gym on Friday)', 'walk'),
     (time '12:00', time '13:00', 'Lunch with protein, short walk', 'other'),
     (time '13:00', time '16:00', 'Work: prospecting, or deep work on the top priority', 'work'),
     (time '22:15', time '23:00', 'Wind-down: dock the phone at 10:15, a show or reading, lights out by 11', 'winddown')
   ) as b(start_local, end_local, title, kind)
  union all
  -- Saturday and Sunday, shared.
  select d, b.start_local, b.end_local, b.title, b.kind
    from (values (6), (0)) as w(d)
   cross join (values
     (time '08:30', time '08:40', 'Up: stop the alarm, water, one-tap check-in', 'other'),
     (time '08:40', time '09:10', 'Walk, morning light', 'walk')
   ) as b(start_local, end_local, title, kind)
  union all
  select 6, b.start_local, b.end_local, b.title, b.kind
    from (values
     (time '10:00', time '12:00', 'Pickleball, or the gym', 'other'),
     (time '21:00', time '22:15', 'Evening check-in, gratitude, tomorrow''s plan, room reset', 'other'),
     (time '22:15', time '23:00', 'Wind-down: dock the phone at 10:15, a show or reading, lights out by 11', 'winddown')
   ) as b(start_local, end_local, title, kind)
  union all
  select 0, b.start_local, b.end_local, b.title, b.kind
    from (values
     (time '10:00', time '12:00', 'Long walk, or pickleball', 'walk'),
     (time '21:00', time '22:15', 'Evening check-in, gratitude, the week''s plan for Monday, room reset', 'other'),
     (time '22:15', time '23:00', 'Wind-down: dock the phone at 10:15, read in bed, lights out by 11', 'winddown')
   ) as b(start_local, end_local, title, kind)
),
upsert as (
  insert into plan.block_template (id, weekday, start_local, end_local, title, kind)
  select format('%s-%s-%s', r.weekday, to_char(r.start_local, 'HH24MI'), r.kind), r.weekday, r.start_local, r.end_local, r.title, r.kind
    from rows r
  on conflict (id) do update
    set weekday = excluded.weekday, start_local = excluded.start_local, end_local = excluded.end_local,
        title = excluded.title, kind = excluded.kind
  returning id
)
delete from plan.block_template t
 where t.id not in (select id from upsert);
