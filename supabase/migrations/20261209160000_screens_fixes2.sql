-- Screens, Setup and Feeds: the second fix round of 9 December. Every
-- function is re-created whole; nothing is altered in place. In order:
--
--   app._refire, app._bridged  an Instagram or TikTok open inside 20 seconds of
--                          an open or close of the same app is the pause
--                          shortcut re-firing: the same open, not a new one
--   app._night             a later connect proves the earlier charge ended (a
--                          missed disconnect); a chain cannot span a later
--                          unchained connect; a charge that began before the
--                          previous morning's 6am belongs to the night before
--   app._app_sessions      a re-fire continues its session; a close that a
--                          re-fire follows does not end it
--   app.today_summary      opens since 8pm without re-fires; a bridged close is
--                          not an orphan
--   app.timeline           open segments (no end logged) hide no gap and their
--                          drawn end is not a point; a place segment with no
--                          return is drawn for three hours at most and says so
--   ops.bank_health        one row per PocketSmith account: last new rows (the
--                          ledger and pocketsmith_delivery), the balance date,
--                          a status
--   ops.pocketsmith_skipped bank rows the pull passed after three refusals
--   app.feeds              status straight from ops.feed_health; unreadable
--                          taps and alerts read as money.sightings reads them;
--                          per-bank rows; rejected bank rows with reasons
--   ops.setup_steps        one definition of every Setup step, read by both
--                          app.setup_status and ops.setup_evidence
--   app.setup_status       steps from ops.setup_steps
--   ops.setup_evidence     the same steps as booleans for verify:setup
--   ops.verify_feeds       also FAILs on a stale bank, on refused bank rows and
--                          on skipped rows still missing
--   ledger.reply           opens since 8pm without re-fires

-- ---------------------------------------------------------------------------
-- The pause re-fire (brief 8.4 pitfall 2). DOS Instagram Opened and DOS
-- TikTok Opened log every open, then stop before the pause when the last one
-- was under 20 seconds ago. That line is kept (append-only) and is the same
-- open as the one before it: it counts once, its session continues.
create function app._refire(p_app text, p_at timestamptz) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (select 1 from ledger.event p
                  where p.kind in ('app.opened', 'app.closed')
                    and lower(p.payload ->> 'app') = lower(p_app)
                    and p.occurred_at <  p_at
                    and p.occurred_at >= p_at - interval '20 seconds')
$$;
revoke all on function app._refire(text, timestamptz) from public, anon, authenticated;

-- A close that a re-fire open of the same app follows inside 20 seconds (by
-- p_now) does not end the session. A close with no app name is bridged by
-- either app.
create function app._bridged(p_app text, p_at timestamptz, p_now timestamptz) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (select 1 from ledger.event r
                  where r.kind = 'app.opened'
                    and (p_app is null or lower(r.payload ->> 'app') = lower(p_app))
                    and r.occurred_at >  p_at
                    and r.occurred_at <= p_at + interval '20 seconds'
                    and r.occurred_at <= p_now)
$$;
revoke all on function app._bridged(text, timestamptz, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The night that ends on the morning of p_day (brief section 10, "Night" and
-- "Wake"). Charger events are read in order. A connect inside 30 minutes of
-- the charger event before it (a pick-up's reconnect, or the automation
-- firing twice) continues a chain; any other connect starts one, and a later
-- start proves the chain before it ended, even when its disconnect was never
-- logged. Each charge ends at the next charger event. The chain covering the
-- most of 11pm to 6am is the night's; the dock begins at the first charge in
-- that chain that reaches into the window, so a desk charge earlier in the
-- evening is not the dock, and a charge that began before 6pm can be. A chain
-- must start after 6am the morning before: anything earlier is the night
-- before's, so no night runs longer than the day it is judged in. Pick-ups
-- are disconnects between the dock and the wake alarm. Time off the phone is
-- the dock to the alarm stop, never called sleep. Wake is the first alarm
-- stop between 5am and 11am, confirmed by 300 or more steps within 60
-- minutes, a place.left home within 60 minutes, or a water tap within 20
-- minutes. Null fields mean unmeasured.
create or replace function app._night(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with win as (
    select app._at(p_day - 1, time '06:00') as c_from,   -- the night before ends here; its charges are its own
           app._at(p_day - 1, time '23:00') as w_start,
           app._at(p_day,     time '06:00') as w_end,
           app._at(p_day,     time '05:00') as a_from,
           app._at(p_day,     time '11:00') as a_to
  ),
  -- Charger events up to now, each with its neighbours. A day of history
  -- before c_from is enough to know whether the first connect is chained.
  ev as (
    select e.id, e.kind, e.occurred_at,
           lag(e.occurred_at)  over w as prev_at,
           lead(e.occurred_at) over w as next_at
      from ledger.event e, win
     where e.kind in ('charger.connected', 'charger.disconnected')
       and e.occurred_at <= p_now
       and e.occurred_at >= win.c_from - interval '1 day'
    window w as (order by e.occurred_at, e.received_at, e.id)
  ),
  -- Every connect with its own charge (to the next charger event, else the clock).
  conn as (
    select ev.id, ev.occurred_at as start_at,
           coalesce(ev.next_at, p_now) as charge_end,
           (ev.prev_at is not null and ev.occurred_at - ev.prev_at <= interval '30 minutes') as chained
      from ev
     where ev.kind = 'charger.connected'
  ),
  starts as (
    select c.id, c.start_at,
           (select min(n.start_at) from conn n where not n.chained and n.start_at > c.start_at) as next_start
      from conn c, win
     where not c.chained and c.start_at >= win.c_from and c.start_at < win.w_end
  ),
  -- A chain ends where its last charge ends, never past the next start.
  chains as (
    select s.id, s.start_at, s.next_start,
           (select max(m.charge_end) from conn m
             where m.start_at >= s.start_at and (s.next_start is null or m.start_at < s.next_start)) as end_at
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
      from chain ch, win w, conn c
     where c.start_at >= ch.start_at and (ch.next_start is null or c.start_at < ch.next_start)
       and c.charge_end > w.w_start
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
-- app). A re-fire open (app._refire) is not a new session, and a close that a
-- re-fire follows inside 20 seconds does not end one. An open with no close
-- is capped at 20 minutes and flagged; it also ends where the same app opens
-- again, and never runs past the day's end at 4am. A close with no open is
-- counted by the caller.
create or replace function app._app_sessions(p_day date, p_now timestamptz default now())
returns table (app text, start_at timestamptz, end_at timestamptz, minutes integer, flagged boolean, open_id uuid, close_id uuid)
language sql stable
set search_path = ''
as $$
  with opens as (
    select e.id, e.occurred_at, lower(e.payload ->> 'app') as app
      from ledger.event e
     where e.kind = 'app.opened' and e.day_key = p_day and e.occurred_at <= p_now
       and not app._refire(e.payload ->> 'app', e.occurred_at)
  ),
  paired as (
    select o.id, o.app, o.occurred_at as start_at, c.id as close_id, c.occurred_at as next_close,
           (select min(o2.occurred_at) from opens o2 where o2.app = o.app and o2.occurred_at > o.occurred_at) as next_open
      from opens o
      left join lateral (select x.id, x.occurred_at from ledger.event x
                          where x.kind = 'app.closed' and x.occurred_at > o.occurred_at and x.occurred_at <= p_now
                            and (lower(x.payload ->> 'app') = o.app or x.payload ->> 'app' is null)
                            and not app._bridged(o.app, x.occurred_at, p_now)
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
-- Today. Unchanged from 20261209140000 except: opens since 8pm leave out
-- re-fires, and a close bridged by a re-fire is not an orphan.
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
-- The Timeline. Unchanged from 20261209140000 except open segments: a charge
-- with no disconnect seen, an app session with no close, a walk or gym visit
-- with no return. They carry `open: true`, hide no unknown gap, and their
-- drawn end is not a point of the waking day.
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
           case when c.next_kind = 'charger.disconnected' then c.next_id end as end_id,
           c.next_kind
      from connects c
  ),
  clipped as (
    select c.id, c.end_id, c.next_kind, greatest(c.start_at, v_start) as s, least(c.end_at, v_cut) as e, c.start_at as raw_start, c.end_at as raw_end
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
                         then 'Off the phone' else 'On the charger' end
                    || case when next_kind = 'charger.connected' then ' (no unplug logged)' else '' end,
           'tier', 'measured',
           -- No disconnect seen: still on the charger, or ended by a later connect. Either way its end is not an event.
           'open', end_id is null,
           'event_ids', app._ids(id, end_id))), '[]'::jsonb)
    into v_segments
    from clipped;

  -- App sessions.
  v_segments := v_segments || coalesce((
    select jsonb_agg(jsonb_build_object(
             'start_at', s.start_at, 'end_at', s.end_at, 'type', 'app_session',
             'label', format('%s, %s min%s', initcap(s.app), s.minutes, case when s.flagged then ' (no close seen)' else '' end),
             'tier', 'measured', 'open', s.flagged, 'event_ids', app._ids(s.open_id, s.close_id)))
      from app._app_sessions(v_day, p_now) s), '[]'::jsonb);

  -- Walks and gym sessions from place events. One with no return logged is
  -- drawn for at most three hours and says so; it is open, so it hides no gap.
  v_segments := v_segments || coalesce((
    select jsonb_agg(jsonb_build_object(
             'start_at', l.occurred_at,
             'end_at', coalesce(a.occurred_at, least(l.occurred_at + interval '3 hours', v_cut)),
             'type', case when lower(l.payload ->> 'place') = 'home' then 'walk' else 'gym' end,
             'label', case when lower(l.payload ->> 'place') = 'home' then 'Out of the house' else 'At the gym' end
                      || case when a.id is null then case when lower(l.payload ->> 'place') = 'home' then ' (no return logged)'
                                                          else ' (no departure logged)' end else '' end,
             'tier', 'measured', 'open', a.id is null, 'event_ids', app._ids(l.id, a.id)))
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
  -- known about it. A pair of points inside a measured segment with both
  -- ends logged (a gym session, a walk, an app session, the night dock) is
  -- not a gap; a daytime charge is, because the charger says nothing about
  -- what he did. An open segment (no end logged) hides nothing, and its drawn
  -- end is not a point: the time after its start is unknown until the next event.
  v_wstart := coalesce((v_night ->> 'wake_at')::timestamptz,
                       (select max((s ->> 'end_at')::timestamptz) from jsonb_array_elements(v_segments) s
                         where s ->> 'type' = 'off_phone' and not coalesce((s ->> 'open')::boolean, false)
                           and (s ->> 'end_at')::timestamptz < app._at(v_day, time '12:00')),
                       (select min((s ->> 'start_at')::timestamptz) from jsonb_array_elements(v_segments) s
                         where not coalesce((s ->> 'back_dated')::boolean, false)));
  v_wend := least(v_cut, coalesce((select min((s ->> 'start_at')::timestamptz) from jsonb_array_elements(v_segments) s
                                    where s ->> 'type' = 'off_phone' and (s ->> 'start_at')::timestamptz >= app._at(v_day, time '20:00')), v_cut));

  with segs as (
    select (s ->> 'start_at')::timestamptz as s_at, (s ->> 'end_at')::timestamptz as e_at, s ->> 'type' as type,
           coalesce((s ->> 'open')::boolean, false) as open
      from jsonb_array_elements(v_segments) s
     where not coalesce((s ->> 'back_dated')::boolean, false)
  ),
  points as (
    select s_at as t from segs
    union select e_at from segs where not open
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
                      where g.type <> 'charger' and not g.open and g.s_at < g.e_at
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
-- One row per PocketSmith transaction account (ops.setting
-- pocketsmith_accounts, written by every pull). last_rows_at is when the
-- account last gave the ledger a new row: the later of the newest feed row
-- the ledger received for it (by account_id, else by name) and its entry in
-- ops.setting pocketsmith_delivery (since the second fix pass: the start of
-- the latest pull at which the account delivered a new, accepted row; rows
-- fetched again never move it). balance_date is PocketSmith's current_balance_date
-- for the account at the last pull (ops.setting pocketsmith_balance_dates;
-- VERIFY on the real feed that it moves on a quiet account). A bank is stale
-- when both stop: no new row for 96 hours and a balance date more than three
-- Brisbane days old (a long weekend with a quiet account stays ok). Never:
-- neither has ever been seen.
create function ops.bank_health(p_now timestamptz default now())
returns table (account_id text, name text, last_rows_at timestamptz, last_event_id uuid, n_rows bigint,
               balance_date date, status text)
language plpgsql stable
set search_path = ''
as $$
declare
  v_accounts jsonb;
  v_dates    jsonb;
  v_delivery jsonb;
  v_today    date := (p_now at time zone 'Australia/Brisbane')::date;
begin
  begin
    select s.value::jsonb into v_accounts from ops.setting s where s.key = 'pocketsmith_accounts';
  exception when others then
    v_accounts := null;
  end;
  begin
    select s.value::jsonb into v_dates from ops.setting s where s.key = 'pocketsmith_balance_dates';
  exception when others then
    v_dates := null;
  end;
  begin
    select s.value::jsonb into v_delivery from ops.setting s where s.key = 'pocketsmith_delivery';
  exception when others then
    v_delivery := null;
  end;
  if v_accounts is null or jsonb_typeof(v_accounts) <> 'array' then
    return;
  end if;
  if v_delivery is not null and jsonb_typeof(v_delivery) <> 'object' then
    v_delivery := null;
  end if;
  if v_dates is not null and jsonb_typeof(v_dates) <> 'object' then
    v_dates := null;
  end if;
  return query
    with a as (
      select x ->> 'id' as aid, coalesce(x ->> 'name', x ->> 'title') as nm
        from jsonb_array_elements(v_accounts) x
       where jsonb_typeof(x) = 'object' and x ? 'id'
    ),
    r as (
      select a.aid, a.nm,
             greatest(l.at, case when coalesce(v_delivery ->> a.aid, '') ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)$'
                                 then case when (v_delivery ->> a.aid)::timestamptz <= p_now
                                           then (v_delivery ->> a.aid)::timestamptz end end) as at,
             l.eid, l.n,
             case when left(coalesce(v_dates ->> a.aid, ''), 10) ~ '^\d{4}-\d{2}-\d{2}$'
                  then left(v_dates ->> a.aid, 10)::date end as bdate
        from a
        cross join lateral (
          select max(e.received_at) as at, count(*) as n,
                 (array_agg(e.id order by e.received_at desc, e.occurred_at desc))[1] as eid
            from ledger.event e
           where e.kind = 'txn.synced' and e.received_at <= p_now and e.occurred_at <= p_now
             and (e.payload ->> 'account_id' = a.aid or (a.nm is not null and e.payload ->> 'account' = a.nm))
        ) l
    )
    select r.aid, r.nm, r.at, r.eid, r.n, r.bdate,
           case when r.at is null and r.bdate is null then 'never'
                when (r.bdate is null or r.bdate < v_today - 3)
                 and (r.at is null or r.at < p_now - interval '96 hours') then 'stale'
                else 'ok' end
      from r
     order by r.nm, r.aid;
end
$$;
revoke all on function ops.bank_health(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Bank rows the pull skipped (ops.setting pocketsmith_skipped, written by
-- pull-pocketsmith since the second fix pass): a row refused three pulls in a
-- row is passed so the cursor can move. `rows` are the skipped rows not yet
-- in the ledger (PocketSmith ids, dates and reasons; no payee or amount);
-- `dropped` counts older ones that no longer fit the setting. Null when the
-- setting is absent or unreadable; `open` is true while anything is missing.
create function ops.pocketsmith_skipped() returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v jsonb;
begin
  begin
    select s.value::jsonb into v from ops.setting s where s.key = 'pocketsmith_skipped';
  exception when others then
    return null;
  end;
  if v is null or jsonb_typeof(v) <> 'object' then
    return null;
  end if;
  return jsonb_build_object(
    'total', case when jsonb_typeof(v -> 'total') = 'number' then (v ->> 'total')::numeric::int else 0 end,
    'dropped', case when jsonb_typeof(v -> 'dropped') = 'number' then (v ->> 'dropped')::numeric::int else 0 end,
    'rows', case when jsonb_typeof(v -> 'rows') = 'array' then v -> 'rows' else '[]'::jsonb end,
    'open', (jsonb_typeof(v -> 'rows') = 'array' and jsonb_array_length(v -> 'rows') > 0)
            or (jsonb_typeof(v -> 'dropped') = 'number' and (v ->> 'dropped')::numeric > 0),
    'tier', 'measured');
end
$$;
revoke all on function ops.pocketsmith_skipped() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Feeds. Each kind's status, clocks and last-seen time come straight from
-- ops.feed_health, the rows N14 and verify:feeds read: one definition. An
-- unreadable tap or alert is one money.sightings reads with no amount (or an
-- alert it cannot parse): it is kept in the ledger and listed here, and it is
-- never a purchase. `banks` is ops.bank_health. `rejected` counts the bank
-- rows ingest refused in the last 7 days, by reason; the rows themselves
-- carry payees and amounts and are not returned. `pull` is the last pull's
-- outcome as the pull records it. `skipped` is ops.pocketsmith_skipped: bank
-- rows the pull passed after three refusals, which the ledger does not hold.
create or replace function app.feeds() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_pull       timestamptz;
  v_result     jsonb;
  v_error      jsonb;
  v_feeds      jsonb;
  v_checks     jsonb;
  v_unreadable jsonb;
  v_banks      jsonb;
  v_rejected   jsonb;
  v_skipped    jsonb;
begin
  if not app._is_owner() then
    return null;
  end if;

  select f.last_pull_at into v_pull from ops.feed_health(now()) f where f.kind = 'txn.synced';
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
  v_skipped := ops.pocketsmith_skipped();

  select coalesce(jsonb_agg(jsonb_build_object(
           'kind', h.kind, 'area', h.area,
           'last_seen_at', case when h.events = 0 then null else h.measured_at end,
           'last_occurred_at', h.last_occurred_at,
           'last_delivered_at', h.last_delivered_at,
           'clock', case h.gap_clock when 'received' then 'received_at' else 'occurred_at' end,
           'last_event_id', (select x.id from ledger.event x
                              where x.kind = h.kind and x.occurred_at <= now() and x.received_at <= now()
                              order by x.occurred_at desc, x.received_at desc limit 1),
           'events', h.events,
           'expected_gap', h.expected_gap::text,
           'status', h.status,
           'tier', coalesce(k.default_tier, 'stated_per_event')) order by h.area, h.kind), '[]'::jsonb)
    into v_feeds
    from ops.feed_health(now()) h
    join ledger.event_kind k on k.kind = h.kind;

  select coalesce(jsonb_agg(jsonb_build_object(
           'check_key', c.check_key, 'verdict', c.verdict, 'ran_at', c.ran_at, 'detail', c.detail, 'duration_ms', c.duration_ms)
           order by c.check_key), '[]'::jsonb)
    into v_checks
    from (select distinct on (check_key) * from ops.check_run order by check_key, ran_at desc) c;

  -- Read as Money reads them, so Feeds and Money agree on what is a purchase.
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.event_id, 'kind', s.kind, 'occurred_at', s.at,
           'app', case when s.kind = 'pay.tapped' then 'Wallet' else e.payload ->> 'app' end,
           'raw', coalesce(e.payload ->> 'raw', e.payload ->> 'body'),
           'reason', case when s.kind = 'pay.tapped' then 'no_amount'
                          when s.parsed is null then 'not_parsed' else 'no_amount' end,
           'tier', s.tier) order by s.at desc), '[]'::jsonb)
    into v_unreadable
    from money.sightings s
    join ledger.event e on e.id = s.event_id
   where s.kind in ('pay.tapped', 'bank.notified')
     and s.at > now() - interval '7 days'
     and (s.amount is null or (s.kind = 'bank.notified' and s.parsed is null));

  select coalesce(jsonb_agg(jsonb_build_object(
           'account_id', b.account_id, 'name', b.name, 'last_rows_at', b.last_rows_at, 'last_event_id', b.last_event_id,
           'rows', b.n_rows, 'balance_date', b.balance_date, 'status', b.status, 'tier', 'measured')
           order by b.name, b.account_id), '[]'::jsonb)
    into v_banks
    from ops.bank_health(now()) b;

  select jsonb_build_object(
           'device', 'pocketsmith',
           'since', now() - interval '7 days',
           'count', coalesce(sum(x.n), 0),
           'last_at', max(x.last_at),
           'reasons', coalesce(jsonb_agg(jsonb_build_object('reason', x.reason, 'count', x.n, 'last_at', x.last_at)
                                         order by x.last_at desc) filter (where x.reason is not null), '[]'::jsonb),
           'tier', 'measured')
    into v_rejected
    from (select i.reason, count(*) as n, max(i.received_at) as last_at
            from ops.ingest_error i
            join ops.device d on d.id = i.device_id
           where d.source = 'pocketsmith' and i.received_at > now() - interval '7 days' and i.received_at <= now()
           group by i.reason) x;

  return jsonb_build_object('as_at', now(), 'parser_present', to_regprocedure('money.parse_alert(text,text)') is not null,
                            'feeds', v_feeds, 'checks', v_checks, 'unreadable', v_unreadable,
                            'banks', v_banks, 'rejected', v_rejected, 'skipped', v_skipped,
                            'pull', jsonb_build_object('last_pull_at', v_pull, 'last_result', v_result, 'last_error', v_error));
end
$$;

-- ---------------------------------------------------------------------------
-- Every Setup step, one definition (law 10). Setup draws it; verify:setup
-- reads it through ops.setup_evidence; both judge staleness with
-- ops.feed_health, the rows Feeds shows and N14 reads. The rule: a step is
-- waiting until its evidence exists; once proven it goes red only when a
-- feed it depends on has stopped (status stale: silent past the gap its
-- registry row names), never from behaviour. Kinds with no expected gap
-- (the heartbeat, app opens, taps, bank alerts, steps, notes, water,
-- check-ins) are behaviour, so their steps stay proven. The charger
-- automations are the phone's daily proof of life, so the ping step follows
-- charger.connected. The rules tick (3 minutes) and the nightly checks (a
-- PASS inside 26 hours; FAIL red, DID_NOT_RUN waiting) are jobs that stop,
-- judged on their own clocks. Evidence is any line the ledger holds (a key
-- only once it exists); p_now is the clock staleness is judged against.
create function ops.setup_steps(p_now timestamptz default now())
returns table (ord integer, key text, title text, how text, at timestamptz, state text, evidence text, feeds text[])
language sql stable
set search_path = ''
as $$
  with owner as (
    select case when s.value ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then s.value::uuid end as id
      from ops.setting s where s.key = 'owner_user_id'
  ),
  phone as (
    select d.id, d.name, d.created_at
      from ops.device d
     where d.source = 'iphone' and d.revoked_at is null and d.created_at <= p_now
     order by (d.name = 'iphone-17-pro') desc, d.created_at desc
     limit 1
  ),
  push as (
    select (select count(*) from ops.push_subscription s where s.user_id = (select id from owner) and s.revoked_at is null) as subscriptions,
           (select max(n.sent_at) from nudge.sent n join ops.push_subscription s on s.id = n.subscription_id
             where s.user_id = (select id from owner) and n.delivered) as last_delivered_at
  ),
  last_of as (
    -- Latest iphone event per kind, and per app for app.opened.
    select e.kind, lower(e.payload ->> 'app') as app, max(e.occurred_at) as at
      from ledger.event e
     where e.source = 'iphone'
     group by e.kind, lower(e.payload ->> 'app')
  ),
  health as (
    select h.kind, h.status, h.events, h.measured_at from ops.feed_health(p_now) h
  ),
  seen as (
    select (select max(at) from last_of where kind = 'heartbeat') as heartbeat,
           (select max(at) from last_of) as any_iphone,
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
           -- The bank feed by delivery or the last pull, never by the bank's date.
           (select measured_at from health where kind = 'txn.synced' and events > 0) as pocketsmith,
           (select s.value::timestamptz from ops.setting s
             where s.key = 'rules_last_tick' and s.value ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}') as tick,
           (select max(ran_at) from ops.check_run where check_key = 'verify:clock') as clock_check,
           (select verdict from ops.check_run where check_key = 'verify:clock' order by ran_at desc limit 1) as clock_verdict,
           (select u.email_confirmed_at from auth.users u where u.id = (select id from owner)) as confirmed
  ),
  steps as (
    select * from (values
      (1,  'app',        'App installed and signed in',    '4.1',
           (select coalesce(confirmed, p_now) from seen), null::interval, '{}'::text[],
           'Signed in on this device', 'Install the app from Safari and sign in with the emailed code', null::text),
      (2,  'alerts',     'Alerts on',                      '4.2',
           case when (select subscriptions from push) > 0 then (select last_delivered_at from push) end, null, '{}',
           'Registered; last alert delivered', 'Turn on alerts, then send the test alert', null),
      (3,  'phone_key',  'The phone''s key',               '4.3 step 2',
           (select created_at from phone), null, '{}',
           'Device ' || (select name from phone) || ' is active', 'Run scripts/new-device.sh make iphone-17-pro on the Mac, then tap DOS Config', null),
      (4,  'heartbeat',  'The phone is logging',           '4.3 step 5',
           (select heartbeat from seen), null, '{heartbeat}',
           'Heartbeat from DOS Config', 'Tap DOS Config on the phone', null),
      (5,  'ping',       'DOS Ping reaches the ledger',    '4.3 step 5',
           (select any_iphone from seen), null, '{charger.connected}',
           'A line from the phone', 'Tap DOS Ping on the phone', null),
      (6,  'craving',    'DOS Craving',                    '4.3, the craving test',
           (select craving from seen), null, '{craving.logged}',
           'A craving logged from the phone', 'Hold the Action Button, pick a need and a strength', null),
      (7,  'n6',         'The 10-minute follow-up, acted on', '4.3, the craving test, step 3',
           (select n6_acted from seen), null, '{}',
           'Did it pass? answered after the alert', 'Answer the "Did it pass?" alert on Clean', null),
      (8,  'charger',    'Charger automations',            '4.3 step 7',
           (select case when connected is not null and disconnected is not null then least(connected, disconnected) end from seen), null,
           '{charger.connected,charger.disconnected}',
           'Both a dock and a pick-up logged', 'Make the two charger automations by hand, then plug in and unplug', null),
      (9,  'action_button', 'Action Button runs DOS Craving', '4.4 step 1',
           (select craving from seen), null, '{craving.logged}',
           'A craving logged from the phone', 'Settings > Action Button > Shortcut > DOS Craving, then hold it', null),
      (10, 'wake',       'DOS Wake (alarm stopped)',       '4.3',
           (select wake from seen), null, '{alarm.stopped}',
           'Alarm stop logged', 'Make the alarm automation, then stop tomorrow''s alarm', null),
      (11, 'apps',       'Instagram and TikTok automations', '4.3',
           (select case when instagram is not null and tiktok is not null then least(instagram, tiktok) end from seen), null, '{app.opened,app.closed}',
           'Both apps logged an open',
           (select case when instagram is null and tiktok is null then 'Make the four app automations, then open each app once'
                        when instagram is null then 'TikTok seen; Instagram has not logged an open yet'
                        else 'Instagram seen; TikTok has not logged an open yet' end from seen), null),
      (12, 'tap',        'DOS Tap (Apple Pay)',            '4.3',
           (select tap from seen), null, '{pay.tapped}',
           'A tap logged from Wallet', 'Make the Wallet automation, then pay for something with the phone', null),
      (13, 'bank',       'DOS Bank (bank alerts)',         '4.3',
           (select bank from seen), null, '{bank.notified}',
           'A bank alert captured', 'Make a notification automation per bank app; best effort, never an exit test', null),
      (14, 'note',       'DOS Note (Lock Screen control)', '4.4 step 2',
           (select note from seen), null, '{note.captured}',
           'A note captured from the phone', 'Hold the Lock Screen, Customise, set a control to Shortcut > DOS Note, then hold it and speak one', null),
      (15, 'water',      'DOS Water (Lock Screen control)', '4.6',
           (select water from seen), null, '{water.logged}',
           'A bottle logged from the phone', 'Set the other Lock Screen control to Shortcut > DOS Water, then hold it once', null),
      (16, 'morning',    'DOS Morning',                    '4.7',
           (select morning from seen), null, '{checkin.morning}',
           'A morning check-in from the phone', 'Run DOS Morning once', null),
      (17, 'evening',    'DOS Evening',                    '4.7',
           (select evening from seen), null, '{checkin.evening}',
           'An evening check-in from the phone', 'Run DOS Evening once', null),
      (18, 'steps',      'DOS Steps (Apple Health)',       '4.3',
           (select steps from seen), null, '{health.steps}',
           'A step total from Health', 'Run DOS Steps once and allow Health access', null),
      (19, 'pocketsmith', 'PocketSmith feed',              '5.2',
           (select pocketsmith from seen), null, '{txn.synced}',
           'Transactions synced', 'Connect the banks in PocketSmith and enter the developer key', null),
      (20, 'tick',       'The rules tick',                 'Part 10',
           (select tick from seen), interval '3 minutes', '{}',
           'Tick ran', 'The one-minute tick has never run: tell Claude Code', null),
      (21, 'checks',     'Nightly checks',                 'Part 10',
           (select clock_check from seen), interval '26 hours', '{}',
           'verify:clock ' || coalesce((select clock_verdict from seen), ''),
           case (select clock_verdict from seen)
             when 'DID_NOT_RUN' then 'verify:clock ran but had nothing to judge yet'
             else 'No check has run yet: the nightly job starts at 3am' end,
           case (select clock_verdict from seen) when 'FAIL' then 'stale' when 'DID_NOT_RUN' then 'waiting' end)
    ) v(ord, key, title, how, at, fresh_for, feeds, seen_text, todo_text, force)
  ),
  scored as (
    select s.*,
           array(select h.kind from health h where h.kind = any (s.feeds) and h.status = 'stale' order by h.kind) as stopped
      from steps s
  ),
  stated as (
    select s.*,
           coalesce(s.force,
                    case when s.at is null then 'waiting'
                         when s.fresh_for is not null and p_now - s.at > s.fresh_for then 'stale'
                         when cardinality(s.stopped) > 0 then 'stale'
                         else 'proven' end) as state
      from scored s
  )
  select s.ord, s.key, s.title, s.how, s.at, s.state,
         case s.state when 'waiting' then s.todo_text
                      when 'proven' then s.seen_text
                      else case when cardinality(s.stopped) > 0 and s.force is null
                                then format('%s; %s silent past its gap (Feeds)', s.seen_text, array_to_string(s.stopped, ' and '))
                                else format('%s %s ago', s.seen_text, app._age(p_now - s.at)) end end,
         s.feeds
    from stated s
   order by s.ord
$$;
revoke all on function ops.setup_steps(timestamptz) from public, anon, authenticated;

-- Setup: the phone, the devices and push as before; the steps from ops.setup_steps.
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
  scored as (
    select * from ops.setup_steps(now())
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
    'rules_last_tick', (select s.value::timestamptz from ops.setting s
                         where s.key = 'rules_last_tick' and s.value ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'),
    'owner_set', (select value::uuid = auth.uid() from ops.setting where key = 'owner_user_id'),
    'as_at', now(),
    'steps', (select jsonb_agg(jsonb_build_object(
                'key', key, 'title', title, 'state', state, 'at', at, 'how', how,
                'evidence', evidence, 'feeds', to_jsonb(feeds)) order by ord)
              from scored),
    'proven', (select count(*) from scored where state = 'proven'),
    'of', (select count(*) from scored)
  ) end
$$;

-- What the server can prove about the phone, step by step, for verify:setup:
-- exactly the Setup screen's states (proven is true), under the names
-- verify:setup has stored since 9 December.
create or replace function ops.setup_evidence(p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(case s.key when 'n6' then 'n6_acted' else s.key end, s.state = 'proven' order by s.ord), '{}'::jsonb)
    from ops.setup_steps(p_now) s
   where s.key not in ('app', 'action_button', 'checks')
$$;

-- ---------------------------------------------------------------------------
-- verify:feeds. Every kind with an expected gap that has ever reported did so
-- within its gap, on the clock its registry row names (unchanged); no bank
-- is stale by ops.bank_health (one dead bank while the others sync); and the
-- pull had no bank row refused by ingest in the last 26 hours (a refused row
-- holds the pull's cursor for up to three pulls) and none skipped and still
-- missing from the ledger. DID_NOT_RUN when nothing has reported at all.
create or replace function ops.verify_feeds(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0          timestamptz := clock_timestamp();
  v_stale       jsonb;
  v_seen        integer;
  v_banks       integer;
  v_stale_banks jsonb;
  v_rejected    integer;
  v_reasons     jsonb;
  v_skipped     jsonb := ops.pocketsmith_skipped();
begin
  select count(*),
         coalesce(jsonb_agg(jsonb_build_object(
                    'kind', kind, 'measured_by', gap_clock, 'last_seen_at', last_occurred_at,
                    'last_delivered_at', last_delivered_at, 'last_pull_at', last_pull_at,
                    'silence', silence::text, 'expected_gap', expected_gap::text)
                  order by kind) filter (where status = 'stale'), '[]'::jsonb)
    into v_seen, v_stale
    from ops.feed_health(p_now)
   where expected_gap is not null and status <> 'never';

  select count(*) filter (where status <> 'never'),
         coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'name', name,
                                               'last_rows_at', last_rows_at, 'balance_date', balance_date)
                            order by name) filter (where status = 'stale'), '[]'::jsonb)
    into v_banks, v_stale_banks
    from ops.bank_health(p_now);

  select coalesce(sum(n), 0)::int,
         coalesce(jsonb_agg(jsonb_build_object('reason', reason, 'count', n, 'last_at', last_at) order by last_at desc), '[]'::jsonb)
    into v_rejected, v_reasons
    from (select i.reason, count(*) as n, max(i.received_at) as last_at
            from ops.ingest_error i
            join ops.device d on d.id = i.device_id
           where d.source = 'pocketsmith' and i.received_at > p_now - interval '26 hours' and i.received_at <= p_now
           group by i.reason) x;

  if v_seen = 0 and v_banks = 0 and v_rejected = 0 and not coalesce((v_skipped ->> 'open')::boolean, false) then
    return ops.record_check('verify:feeds', 'DID_NOT_RUN', '{"reason":"no feed has reported yet"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:feeds',
                          case when jsonb_array_length(v_stale) = 0 and jsonb_array_length(v_stale_banks) = 0 and v_rejected = 0
                                    and not coalesce((v_skipped ->> 'open')::boolean, false)
                               then 'PASS' else 'FAIL' end,
                          jsonb_build_object('feeds', v_seen, 'stale', v_stale,
                                             'banks', v_banks, 'stale_banks', v_stale_banks,
                                             'rejected_bank_rows', v_rejected, 'rejected_reasons', v_reasons,
                                             'skipped_rows', coalesce(v_skipped -> 'rows', '[]'::jsonb),
                                             'skipped_dropped', coalesce(v_skipped -> 'dropped', '0'::jsonb)),
                          v_t0, p_now);
end
$$;

-- ---------------------------------------------------------------------------
-- The reply channel. Unchanged from 20261209140000 except that opens since
-- 8pm leave out re-fires, so a re-fire's reply names the same ordinal.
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
