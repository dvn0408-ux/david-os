-- The night rule (sixth pass, 9 December). One helper, app._charges, cuts the
-- charger events into charges and chains; app._night reads it to find the
-- night, its span, the pieces taken off it and the pick-ups, and Today, the
-- morning mode, the Timeline and the reply channel all read app._night.
-- Nothing else decides where a night starts or what it counts. The fifth
-- pass (points 8 to 11) keeps the phone used in bed on the cable inside the
-- night, takes off app sessions with both ends logged, and marks a pick-up
-- of unknown length as estimated. The sixth pass (points 12 to 17):
--   12 a logged unplug and reconnect both inside 11pm to 6am is a pick-up
--      whatever its length: the gap is taken off and never moves the dock;
--   13 the wake end is the alarm stop; without one, the first unplug at or
--      after 5am with no reconnect inside 30 minutes. An unplug and
--      reconnect before it is a pick-up, taken off;
--   14 a reconnect with no unplug logged is a pick-up of unknown length:
--      estimated, "reconnected at HH:MM, unplug not logged";
--   15 a dock before 9pm, used by 11pm with no reconnect after the use:
--      estimated, "docked at HH:MM, used at HH:MM, no reconnect logged";
--   16 app lines are in-hand only when written from the iPhone (payload
--      client = 'iphone', written by /api/record); the app's own kinds join
--      the list;
--   17 the words: "off the charger and off TikTok and Instagram", never
--      "off the phone" (field names are unchanged).
-- The seventh pass (B): an unplug in the night that the phone did not come
-- back from that night (its reconnect starts a new chain: after 6am and more
-- than 30 minutes later; or no reconnect before the alarm stop, or by the
-- end of the night) ends the span at that unplug, measured. A morning plug-in
-- or a later wake never stretches the night. The Timeline draws a night as
-- off the charger only once it has ended, as Today counts it. The eighth
-- pass: the last two ways hold only when no later unplug (by p_now) follows
-- it without a connect between; a second unplug says a reconnect was missed,
-- and the night stays estimated.
-- Every function is re-created whole from its latest body (app._night and
-- app.timeline from 20261209180000, ledger.reply from 20261209160000);
-- nothing is altered in place. In order:
--
--   app._in_hand_kinds  the kinds written only while he holds the phone or
--                       acts (new)
--   app._in_hand        that list, from the phone, or from the app on the
--                       iPhone (new)
--   app._charges        charges and chains (new)
--   app._night          the night, the dock, the wake end, the span, what is
--                       taken off, pick-ups and the time off the charger
--   app.timeline        draws the night as app._night gives it, and the
--                       charges outside it
--   ledger.reply        the alarm reply states an estimated night as one

-- ---------------------------------------------------------------------------
-- In-hand evidence: an event written only while David holds the phone or
-- acts. Not in-hand: bank alerts, the bank feed, the heartbeat, steps sent by
-- an automation, and the alarm stop (it can be stopped from the Lock Screen
-- while docked: it is the wake, not a break). The phone's kinds, and the
-- app's own (point 16: clean marks, craving verdicts, slips, wants, spend
-- judgements, water corrections). checkin.* and plan.* are read from the
-- registry, so a new kind of either joins the list.
create function app._in_hand_kinds() returns text[]
language sql stable
set search_path = ''
as $$
  select coalesce(array_agg(k.kind order by k.kind), '{}')
    from ledger.event_kind k
   where k.kind in ('app.opened', 'app.closed', 'app.pause_choice', 'place.left', 'place.arrived',
                    'note.captured', 'water.logged', 'craving.logged', 'pay.tapped', 'test.ping',
                    'clean.status', 'craving.resolved', 'slip.logged', 'want.logged', 'spend.judgement',
                    'water.corrected')
      or k.kind like 'checkin.%'
      or k.kind like 'plan.%'
$$;
revoke all on function app._in_hand_kinds() from public, anon, authenticated;

-- Written from the iPhone: the phone's own shortcuts (source iphone), or the
-- installed app on the iPhone (source app with payload client 'iphone', set
-- by /api/record from the request; point 16). The app on the Mac, an app
-- line written before the client key existed, Claude and the bank feed
-- never count.
create function app._in_hand(p_kind text, p_source text, p_payload jsonb) returns boolean
language sql stable
set search_path = ''
as $$
  select (p_source = 'iphone' or (p_source = 'app' and coalesce(p_payload ->> 'client', '') = 'iphone'))
     and p_kind = any(app._in_hand_kinds())
$$;
revoke all on function app._in_hand(text, text, jsonb) from public, anon, authenticated;
-- Callers also filter on the kind list first, so the (kind, occurred_at)
-- index is used: a function with its own search_path is never inlined.

-- ---------------------------------------------------------------------------
-- Charges and chains (the night rule, points 1, 2, 3 and 8). One row per
-- connect, from a day before p_from to p_now.
--
-- A charge ends at the first of: its own unplug (end_kind 'unplug'); an
-- in-hand event that shows the phone came off the cable ('in_hand', no
-- unplug logged); the next connect ('connect', no unplug logged); else the
-- clock ('open').
--
-- Point 8: the phone can be used in bed on the cable, so in-hand evidence
-- ends a charge only when the phone must have come off the cable. An
-- in-hand event ends a charge when no unplug of the charge's own was logged
-- after it (a logged unplug proves the phone was on the cable until then)
-- and one of these holds:
--   it is a place event or an Apple Pay tap (he took the phone out);
--   it falls between 6am and 6pm (a desk charge picked up in the day);
--   the next connect came before the 6am after it (he plugged in again
--   that night, so the phone had come off the cable: REG5 A).
-- TikTok in bed on the cable with no reconnect that night therefore leaves
-- the charge running to the morning, and the morning after reads the same
-- whatever is logged the next evening.
--
-- A connect continues the chain before it (link) when:
--   'double_fire'    it follows the connect before it inside 30 minutes with
--                    no in-hand evidence between: the automation firing
--                    twice, no pick-up;
--   'missed_pickup'  it follows the connect before it by more than 30
--                    minutes with no in-hand evidence and no unplug between,
--                    and that connect is at or after p_from (chains may
--                    start no earlier than 06:00 the morning before): a
--                    pick-up whose unplug was missed, one pick-up;
--   'pickup'         it follows a logged unplug that was in the night (11pm
--                    to 6am local), and either it came inside 30 minutes or
--                    it is in the same night too, whatever the length (point
--                    12): a pick-up with both ends known. The gap never
--                    starts a chain, so it never moves the dock.
-- Any other connect starts a chain ('start'): a logged unplug outside the
-- night (a desk charge unplugged before bed) or any in-hand evidence between
-- two connects (point 2) ends the chain. unplug_at is the charge's own
-- unplug. prev_unplug_at and prev_unplug_id are the unplug a 'pickup' or a
-- 'start' followed, so the caller can take known pick-up minutes off.
-- Ninth pass: an unplug that follows another unplug by under a minute with
-- no plug-in between them is the automation firing twice (N4: 01:00:00 and
-- 01:00:20). It is ignored everywhere the night reads an unplug, as a
-- double connect is linked as 'double_fire' below. Without this the second
-- line reads as "a reconnect was missed" (eighth pass B) and a couch night
-- falls to estimated.
create function app._repeat_unplug(p_at timestamptz, p_received timestamptz, p_id uuid) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from ledger.event d
     where d.kind = 'charger.disconnected'
       and d.occurred_at > p_at - interval '1 minute' and d.occurred_at <= p_at
       and (d.occurred_at, d.received_at, d.id) < (p_at, p_received, p_id)
       and not exists (select 1 from ledger.event c
                        where c.kind = 'charger.connected'
                          and (c.occurred_at, c.received_at, c.id) > (d.occurred_at, d.received_at, d.id)
                          and (c.occurred_at, c.received_at, c.id) < (p_at, p_received, p_id)))
$$;
revoke all on function app._repeat_unplug(timestamptz, timestamptz, uuid) from public, anon, authenticated;

create function app._charges(p_from timestamptz, p_now timestamptz)
returns table (id uuid, start_at timestamptz, end_at timestamptz, end_kind text, end_id uuid,
               unplug_at timestamptz, link text, prev_unplug_at timestamptz, prev_unplug_id uuid,
               chain_id uuid, chain_start timestamptz)
language sql stable
set search_path = ''
as $$
  with ev as (
    select e.id, e.kind, e.occurred_at, e.received_at,
           lag(e.kind)         over w as prev_kind,
           lag(e.occurred_at)  over w as prev_at,
           lag(e.id)           over w as prev_id,
           lead(e.kind)        over w as next_kind,
           lead(e.occurred_at) over w as next_at,
           lead(e.id)          over w as next_id
      from ledger.event e
     where e.kind in ('charger.connected', 'charger.disconnected')
       and e.occurred_at <= p_now
       and e.occurred_at >= p_from - interval '1 day'
       -- a repeat unplug (the automation firing twice) is no unplug (ninth pass)
       and not (e.kind = 'charger.disconnected' and app._repeat_unplug(e.occurred_at, e.received_at, e.id))
    window w as (order by e.occurred_at, e.received_at, e.id)
  ),
  conn as (
    select ev.*, h.occurred_at as hand_at, q.id as q_id, q.occurred_at as q_at
      from ev
      -- The first in-hand event after the connect: between two connects it
      -- ends the chain (point 2).
      left join lateral (select x.occurred_at
                           from ledger.event x
                          where x.kind = any(app._in_hand_kinds()) and app._in_hand(x.kind, x.source, x.payload)
                            and x.occurred_at > ev.occurred_at and x.occurred_at <= p_now
                          order by x.occurred_at, x.received_at
                          limit 1) h on true
      -- The first in-hand event that ends the charge (points 1 and 8).
      left join lateral (select x.id, x.occurred_at
                           from ledger.event x
                          where ev.next_kind is distinct from 'charger.disconnected'
                            and x.kind = any(app._in_hand_kinds()) and app._in_hand(x.kind, x.source, x.payload)
                            and x.occurred_at > ev.occurred_at and x.occurred_at <= p_now
                            and (ev.next_at is null or x.occurred_at < ev.next_at)
                            and (x.kind in ('place.left', 'place.arrived', 'pay.tapped')
                                 or ((x.occurred_at at time zone 'Australia/Brisbane')::time >= time '06:00'
                                     and (x.occurred_at at time zone 'Australia/Brisbane')::time < time '18:00')
                                 or (ev.next_kind = 'charger.connected'
                                     and ev.next_at < app._at(((x.occurred_at at time zone 'Australia/Brisbane') - interval '6 hours')::date + 1,
                                                              time '06:00')))
                          order by x.occurred_at, x.received_at
                          limit 1) q on true
     where ev.kind = 'charger.connected'
  ),
  linked as (
    select c.*,
           case
             when c.prev_kind is null then 'start'
             -- after a logged unplug in the night: inside 30 minutes, or in
             -- the same night (the night of a moment is its date less 6 hours)
             when c.prev_kind = 'charger.disconnected' then
               case when ((c.prev_at at time zone 'Australia/Brisbane')::time >= time '23:00'
                          or (c.prev_at at time zone 'Australia/Brisbane')::time < time '06:00')
                         and (c.occurred_at - c.prev_at <= interval '30 minutes'
                              or (((c.occurred_at at time zone 'Australia/Brisbane')::time >= time '23:00'
                                   or (c.occurred_at at time zone 'Australia/Brisbane')::time < time '06:00')
                                  and ((c.occurred_at at time zone 'Australia/Brisbane') - interval '6 hours')::date
                                    = ((c.prev_at at time zone 'Australia/Brisbane') - interval '6 hours')::date))
                    then 'pickup' else 'start' end
             -- the connect before it: in-hand evidence between them ends the chain
             when lag(c.hand_at) over cw < c.occurred_at then 'start'
             when c.occurred_at - c.prev_at <= interval '30 minutes' then 'double_fire'
             when c.prev_at >= p_from then 'missed_pickup'
             else 'start'
           end as link
      from conn c
    window cw as (order by c.occurred_at, c.received_at, c.id)
  ),
  grouped as (
    select l.*,
           count(*) filter (where l.link = 'start')
             over (order by l.occurred_at, l.received_at, l.id rows between unbounded preceding and current row) as grp
      from linked l
  )
  select g.id,
         g.occurred_at,
         coalesce(g.q_at, g.next_at, p_now),
         case when g.q_at is not null then 'in_hand'
              when g.next_kind = 'charger.disconnected' then 'unplug'
              when g.next_kind = 'charger.connected' then 'connect'
              else 'open' end,
         case when g.q_at is not null then g.q_id
              when g.next_kind = 'charger.disconnected' then g.next_id end,
         case when g.next_kind = 'charger.disconnected' then g.next_at end,
         g.link,
         case when g.prev_kind = 'charger.disconnected' then g.prev_at end,
         case when g.prev_kind = 'charger.disconnected' then g.prev_id end,
         first_value(g.id) over (partition by g.grp order by g.occurred_at, g.received_at, g.id),
         min(g.occurred_at) over (partition by g.grp)
    from grouped g
$$;
revoke all on function app._charges(timestamptz, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The night that ends on the morning of p_day (the night rule, points 3 to
-- 6 and 8 to 10). Chains come from app._charges and may start no earlier
-- than 6am the morning before; the night is the chain covering the most of
-- 11pm to 6am (ties to the earlier). The dock is the chain's first connect
-- (never a reconnect after a logged unplug, nor a double fire: point 12)
-- at or after 8pm, else its first at or after 6pm (both measured), else the
-- chain's start, which is estimated: "plugged in since HH:MM, no unplug
-- logged". The wake end (point 13; 5am to 11am) is the alarm stop, or an
-- unplug before it with no reconnect before it (he was up); with no alarm
-- stop, the first unplug with no reconnect inside 30 minutes (as logged so
-- far). An unplug and reconnect before the wake end is a pick-up, taken off.
-- An unplug in the night that the phone did not come back from that night
-- (its reconnect starts a new chain, or none came before the alarm or by
-- the end of the night) ends the span at that unplug (seventh pass, B).
--
-- A dock before 9pm with in-hand evidence after it by 11pm and no reconnect
-- after that evidence is estimated (point 15): "docked at HH:MM, used at
-- HH:MM, no reconnect logged". The phone may have come off the cable then.
--
-- The span runs from the dock to the wake end; while the night can still
-- end (before 11am) and has not, to the clock. Inside it, everything that
-- says he held the phone:
--   taken off (point 9): each unplug with its reconnect, both logged, and
--     each app session with both ends logged (app._app_sessions, the same
--     sessions Today and the Timeline show). Overlapping pieces are merged
--     first, so no minute is taken off twice;
--   length unknown (point 10): any other in-hand event (an app open and its
--     pause choice belong to their session, and so does a close inside
--     one), an app session with no close, and an unplug with no reconnect.
--     One that lies inside a piece taken off is that piece. Any other makes
--     the night estimated: "picked up at HH:MM on the charger, length
--     unknown" (or "unplugged at HH:MM, no reconnect logged");
--     A reconnect with no unplug logged (a missed pick-up) is a pick-up of
--     unknown length too (point 14): "reconnected at HH:MM, unplug not
--     logged", whatever lies around it;
--   pick-ups: every one of these, clustered: evidence within 10 minutes of
--     the last is the same pick-up.
-- Off the charger (and off TikTok and Instagram, point 17) is the span less
-- the pieces taken off; the field keeps its name, off_phone_minutes. 'pieces' is what is
-- left, split at each reconnect; 'subtracted' is what was taken off;
-- 'unknown' lists the pick-ups of unknown length. The Timeline draws
-- 'pieces' and the unplugged pieces, Today shows this object, and the
-- replies read it: one calculation. wake_at stays the alarm stop (the wake
-- the Timeline draws and steps or water confirm); never called sleep. Null
-- fields mean unmeasured.
create or replace function app._night(p_day date, p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with win as (
    select app._at(p_day - 1, time '06:00') as c_from,
           app._at(p_day - 1, time '18:00') as d18,
           app._at(p_day - 1, time '20:00') as d20,
           app._at(p_day - 1, time '23:00') as w_start,
           app._at(p_day,     time '06:00') as w_end,
           app._at(p_day,     time '05:00') as a_from,
           app._at(p_day,     time '11:00') as a_to
  ),
  ch as (
    select c.* from win, app._charges(win.c_from, p_now) c
  ),
  chains as (
    select c.chain_id, min(c.start_at) as start_at, max(c.end_at) as end_at
      from ch c
     group by c.chain_id
  ),
  chain as (
    select x.*, least(x.end_at, w.w_end) - greatest(x.start_at, w.w_start) as covered
      from chains x, win w
     where x.start_at >= w.c_from and x.start_at < w.w_end
       and least(x.end_at, w.w_end) > greatest(x.start_at, w.w_start)
     order by covered desc, x.start_at asc
     limit 1
  ),
  -- The dock is never a reconnect after a logged unplug, nor the second of
  -- a double fire (point 12: a gap never moves the dock). A chain always
  -- begins with a 'start', so there is always one to choose.
  dock as (
    select c.id, c.start_at, k.end_at as chain_end,
           case when c.start_at >= w.d18 then 'measured' else 'estimated' end as tier
      from ch c, chain k, win w
     where c.chain_id = k.chain_id
       and c.link not in ('pickup', 'double_fire')
     order by (c.start_at >= w.d20) desc, (c.start_at >= w.d18) desc, c.start_at asc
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
  -- The unplug that ends the night (point 13): with an alarm stop, one
  -- before it with no reconnect before it; without one, the first with no
  -- reconnect inside 30 minutes (as logged by p_now).
  unplug as (
    select u.id, u.occurred_at
      from ledger.event u, win, dock
     where u.kind = 'charger.disconnected'
       and not app._repeat_unplug(u.occurred_at, u.received_at, u.id)
       and u.occurred_at > dock.start_at
       and u.occurred_at >= win.a_from and u.occurred_at < win.a_to and u.occurred_at <= p_now
       and case when exists (select 1 from wake)
                then u.occurred_at < (select w.occurred_at from wake w)
                     and not exists (select 1 from ledger.event r, wake w
                                      where r.kind = 'charger.connected'
                                        and r.occurred_at > u.occurred_at and r.occurred_at <= w.occurred_at)
                else not exists (select 1 from ledger.event r
                                  where r.kind = 'charger.connected'
                                    and r.occurred_at > u.occurred_at and r.occurred_at <= u.occurred_at + interval '30 minutes'
                                    and r.occurred_at <= p_now)
           end
     order by u.occurred_at asc
     limit 1
  ),
  -- Seventh pass (B): an unplug in the night (11pm to 6am) after which the
  -- phone did not come back to the cable that night ends the span there, and
  -- the night is measured to it. It did not come back when the reconnect
  -- after it starts a new chain (more than 30 minutes later and after 6am:
  -- a morning plug-in, never a pick-up), when no reconnect came before the
  -- alarm stop, or, with no alarm, when none has come and the night is over
  -- (6am, and 30 minutes after the unplug, have passed). A later wake or a
  -- morning charge never stretches the night past it. Before the night is
  -- over and with no reconnect yet, it stays open (to the clock).
  -- Eighth pass (B): the last two ways (no reconnect before the alarm stop,
  -- or none at all) hold only when no other unplug follows this one (by
  -- p_now) without a connect between them. A second unplug with no plug-in
  -- before it says a reconnect was missed: the phone went back on the cable
  -- at a time the ledger does not know, so the night stays on the estimated
  -- path ("unplugged at 01:00, no reconnect logged"). A phone that died off
  -- the charger and was plugged in on boot with no connect logged (D2) has
  -- the same ledger, and is estimated too (decided 9 December). A repeat
  -- unplug under a minute after the first (the automation firing twice, no
  -- plug-in between) is not a second unplug (ninth pass, N4).
  gone as (
    select u.id, u.occurred_at
      from ledger.event u, win, dock
     where u.kind = 'charger.disconnected'
       and not app._repeat_unplug(u.occurred_at, u.received_at, u.id)
       and u.occurred_at > dock.start_at and u.occurred_at < win.w_end and u.occurred_at <= p_now
       and ((u.occurred_at at time zone 'Australia/Brisbane')::time >= time '23:00'
            or (u.occurred_at at time zone 'Australia/Brisbane')::time < time '06:00')
       and (exists (select 1 from ch c where c.prev_unplug_id = u.id and c.link = 'start')
            or (not exists (select 1 from ledger.event d
                             where d.kind = 'charger.disconnected'
                               and d.occurred_at > u.occurred_at and d.occurred_at <= p_now
                               and not app._repeat_unplug(d.occurred_at, d.received_at, d.id)
                               and not exists (select 1 from ledger.event r
                                                where r.kind = 'charger.connected'
                                                  and r.occurred_at > u.occurred_at and r.occurred_at < d.occurred_at))
                and ((exists (select 1 from wake)
                      and not exists (select 1 from ledger.event r, wake w
                                       where r.kind = 'charger.connected'
                                         and r.occurred_at > u.occurred_at and r.occurred_at <= w.occurred_at))
                     or (not exists (select 1 from wake)
                         and p_now >= greatest(win.w_end, u.occurred_at + interval '30 minutes')
                         and not exists (select 1 from ledger.event r
                                          where r.kind = 'charger.connected'
                                            and r.occurred_at > u.occurred_at and r.occurred_at <= p_now)))))
     order by u.occurred_at asc
     limit 1
  ),
  off_end as (
    select x.id, x.at, x.kind
      from (select w.id, w.occurred_at as at, 'wake'::text as kind from wake w
            union all
            select u.id, u.occurred_at, 'unplug' from unplug u
            union all
            select g.id, g.occurred_at, 'unplug' from gone g) x
     order by x.at, (x.kind = 'wake') desc
     limit 1
  ),
  -- The span: the dock to the wake end; to the clock while the night is open.
  span as (
    select d.start_at as s,
           coalesce((select o.at from off_end o), case when p_now < w.a_to then p_now end) as e
      from dock d, win w
  ),
  sp as (
    select * from span where e is not null
  ),
  sess as (
    select x.* from app._app_sessions(p_day - 1, p_now) x
    union all
    select x.* from app._app_sessions(p_day, p_now) x
  ),
  -- Evidence that he held the phone inside the span. cut: taken off;
  -- unknown: a pick-up of unknown length.
  item as (
    select c.prev_unplug_at as a, c.start_at as b, true as cut, false as unknown,
           'unplugged'::text as kind, null::text as what, app._ids(c.prev_unplug_id, c.id) as ids
      from ch c, sp
     where c.prev_unplug_at > sp.s and c.start_at <= sp.e
    union all
    select c.unplug_at, c.unplug_at, false, true, 'unplugged', null, app._ids(c.end_id)
      from ch c, sp
     where c.unplug_at > sp.s and c.unplug_at < sp.e
       and not exists (select 1 from ch r where r.prev_unplug_at = c.unplug_at and r.start_at <= sp.e)
    union all
    select c.start_at, c.start_at, false, true, 'missed_pickup', null, app._ids(c.id)
      from ch c, sp
     where c.link = 'missed_pickup' and c.start_at > sp.s and c.start_at < sp.e
    union all
    select x.start_at, case when x.flagged then x.start_at else x.end_at end, not x.flagged, x.flagged,
           'app', x.app, app._ids(x.open_id, x.close_id)
      from sess x, sp
     where (not x.flagged and x.start_at < sp.e and x.end_at > sp.s)
        or (x.flagged and x.start_at > sp.s and x.start_at < sp.e)
    union all
    select p.occurred_at, p.occurred_at, false, true, 'in_hand', p.kind, app._ids(p.id)
      from ledger.event p, sp
     where p.kind = any(app._in_hand_kinds()) and app._in_hand(p.kind, p.source, p.payload)
       and p.occurred_at > sp.s and p.occurred_at < sp.e
       and p.kind not in ('app.opened', 'app.pause_choice')
       and not (p.kind = 'app.closed'
                and exists (select 1 from sess x where p.occurred_at >= x.start_at and p.occurred_at <= x.end_at))
  ),
  cut as (
    select greatest(i.a, sp.s) as a, least(i.b, sp.e) as b, i.kind, i.what, i.ids
      from item i, sp
     where i.cut and least(i.b, sp.e) > greatest(i.a, sp.s)
  ),
  cut_o as (
    select k.a, k.b, max(k.b) over (order by k.a, k.b rows between unbounded preceding and 1 preceding) as pm
      from cut k
  ),
  cut_g as (
    select o.a, o.b,
           count(*) filter (where o.pm is null or o.a > o.pm)
             over (order by o.a, o.b rows between unbounded preceding and current row) as g
      from cut_o o
  ),
  merged as (
    select min(g.a) as a, max(g.b) as b from cut_g g group by g.g
  ),
  -- A missed pick-up stays unknown inside a piece taken off: its unplug was
  -- never logged, so the piece does not say how long it was.
  unk as (
    select i.* from item i
     where i.unknown
       and (i.kind = 'missed_pickup' or not exists (select 1 from merged m where i.a >= m.a and i.a <= m.b))
  ),
  -- Point 15: a dock before 9pm, in-hand evidence after it by 11pm, and no
  -- reconnect after that evidence (inside the span).
  used as (
    select min(p.occurred_at) as at
      from ledger.event p, dock d, sp, win w
     where d.start_at < app._at(p_day - 1, time '21:00')
       and p.kind = any(app._in_hand_kinds()) and app._in_hand(p.kind, p.source, p.payload)
       and p.occurred_at > d.start_at and p.occurred_at <= w.w_start and p.occurred_at <= p_now
       and not exists (select 1 from ledger.event r
                        where r.kind = 'charger.connected'
                          and r.occurred_at > p.occurred_at and r.occurred_at <= sp.e)
  ),
  pick_o as (
    select p.a, max(p.b) over (order by p.a, p.b rows between unbounded preceding and 1 preceding) as pm
      from (select greatest(i.a, sp.s) as a, least(i.b, sp.e) as b from item i, sp) p
  ),
  pickups as (
    select count(*) filter (where o.pm is null or o.a > o.pm + interval '10 minutes') as n from pick_o o
  ),
  -- What is left of the span, split at each reconnect (a double fire is no reconnect).
  bound as (
    select sp.s as t from sp
    union select sp.e from sp
    union select m.a from merged m
    union select m.b from merged m
    union select c.start_at from ch c, sp where c.link <> 'double_fire' and c.start_at > sp.s and c.start_at < sp.e
  ),
  seg as (
    select b.t, lead(b.t) over (order by b.t) as nt from bound b
  ),
  piece as (
    select g.t as a, g.nt as b, g.nt = sp.e as at_end,
           (select c.id from ch c where c.start_at <= g.t order by c.start_at desc, c.id limit 1) as start_id,
           (select c.id from ch c where c.start_at = g.nt and c.link <> 'double_fire' order by c.id limit 1) as conn_id,
           (select (k.ids ->> 0)::uuid from cut k where k.a = g.nt order by k.b, k.ids ->> 0 limit 1) as cut_id
      from seg g, sp
     where g.nt is not null and g.nt > g.t
       and not exists (select 1 from merged m where m.a <= g.t and m.b >= g.nt)
  ),
  ev_tier as (
    select case when (select d.tier from dock d) = 'estimated' or exists (select 1 from unk)
                     or (select u.at from used u) is not null then 'estimated'
                else 'measured' end as t
  ),
  lab as (
    select coalesce(nullif(concat_ws('; ',
             case when d.tier = 'estimated'
                  then 'plugged in since ' || to_char(d.start_at at time zone 'Australia/Brisbane', 'HH24:MI') || ', no unplug logged' end,
             (select 'docked at ' || to_char(d.start_at at time zone 'Australia/Brisbane', 'HH24:MI')
                     || ', used at ' || to_char(u.at at time zone 'Australia/Brisbane', 'HH24:MI') || ', no reconnect logged'
                from used u where u.at is not null),
             (select case when u.kind = 'unplugged'
                          then 'unplugged at ' || to_char(u.a at time zone 'Australia/Brisbane', 'HH24:MI') || ', no reconnect logged'
                          when u.kind = 'missed_pickup'
                          then 'reconnected at ' || to_char(u.a at time zone 'Australia/Brisbane', 'HH24:MI') || ', unplug not logged'
                          else 'picked up at ' || to_char(u.a at time zone 'Australia/Brisbane', 'HH24:MI') || ' on the charger, length unknown' end
                from unk u order by u.a limit 1)), ''),
             'docked at ' || to_char(d.start_at at time zone 'Australia/Brisbane', 'HH24:MI')) as text
      from dock d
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
  ),
  measured as (
    select exists (select 1 from dock) and exists (select 1 from off_end) as yes
  )
  select jsonb_build_object(
    'docked_at', (select start_at from dock),
    'dock_event_id', (select id from dock),
    'dock_end_at', (select chain_end from dock),
    'dock_tier', (select tier from dock),
    'label', (select text from lab),
    'span_end_at', (select e from sp),
    'span_tier', case when exists (select 1 from sp) then (select t from ev_tier) end,
    'pickups', case when exists (select 1 from sp) then (select n from pickups) end,
    'pickup_minutes', case when (select yes from measured)
                           then round(extract(epoch from (select coalesce(sum(m.b - m.a), interval '0') from merged m)) / 60)::int end,
    'off_phone_minutes', case when (select yes from measured)
                              then round(extract(epoch from (select coalesce(sum(p.b - p.a), interval '0') from piece p)) / 60)::int end,
    'off_end_at', case when exists (select 1 from dock) then (select at from off_end) end,
    'pieces', (select coalesce(jsonb_agg(jsonb_build_object(
                 'start_at', p.a, 'end_at', p.b,
                 'end_kind', case when p.at_end then coalesce((select kind from off_end), 'now')
                                  when p.conn_id is not null then 'connect' else 'picked_up' end,
                 'open', p.at_end and not exists (select 1 from off_end),
                 'event_ids', app._ids(p.start_id, case when p.at_end then (select id from off_end)
                                                       else coalesce(p.conn_id, p.cut_id) end)) order by p.a), '[]'::jsonb)
                 from piece p),
    'subtracted', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                     'kind', k.kind, 'app', k.what, 'start_at', k.a, 'end_at', k.b,
                     'minutes', round(extract(epoch from k.b - k.a) / 60)::int, 'event_ids', k.ids)) order by k.a), '[]'::jsonb)
                     from cut k),
    'unknown', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                  'kind', u.kind, 'what', u.what, 'at', u.a, 'event_ids', u.ids)) order by u.a), '[]'::jsonb)
                  from unk u),
    'wake_at', (select occurred_at from wake),
    'wake_event_id', (select id from wake),
    'wake_confirmed', case when exists (select 1 from wake) then (select yes from confirmed) end,
    'tier', case when (select yes from measured) then (select t from ev_tier) else 'unmeasured' end)
$$;

-- ---------------------------------------------------------------------------
-- The Timeline. Unchanged from 20261209180000 except the charges and the
-- night (point 11) and the words (point 17). The nights this day touches (the one that ends this
-- morning and the one that begins tonight) are drawn as app._night gives
-- them: its pieces off the charger, with the night's tier and label, and each
-- unplug it took off as a pick-up. Only a night that has ended (tier measured
-- or estimated) is drawn as off the charger: an open night is unmeasured on
-- Today, so the Timeline draws its charge as on the charger and counts no
-- off-charger minutes for it until it ends (seventh pass). App sessions, drawn below, are the
-- sessions it took off. A night with no span (unmeasured) draws no
-- off-phone time. Every charge, or the part of it outside those spans, is
-- drawn as on the charger; one ended by a later connect or by in-hand
-- evidence says no unplug was logged.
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
  v_tonight  jsonb;
begin
  if not app._is_owner() then
    return null;
  end if;
  v_start := app._at(v_day, time '04:00');
  v_end   := v_start + interval '24 hours';
  v_cut   := least(v_end, p_now);
  v_night := app._night(v_day, p_now);
  v_tonight := app._night(v_day + 1, p_now);

  -- The nights: the pieces off the charger (and off TikTok and Instagram, point 17).
  select coalesce(jsonb_agg(jsonb_build_object(
           'start_at', greatest((p.piece ->> 'start_at')::timestamptz, v_start),
           'end_at', least((p.piece ->> 'end_at')::timestamptz, v_cut),
           'type', 'off_phone',
           'label', case when p.n ->> 'span_tier' = 'estimated' then 'Off the charger and off TikTok and Instagram, estimated: ' || (p.n ->> 'label')
                         else 'Off the charger and off TikTok and Instagram' || case when p.piece ->> 'end_kind' = 'connect' then ' (no unplug logged)' else '' end end,
           'tier', p.n ->> 'span_tier',
           'open', coalesce((p.piece ->> 'open')::boolean, false),
           'event_ids', p.piece -> 'event_ids')), '[]'::jsonb)
    into v_segments
    from (select x.n, q.piece
            from (values (v_night), (v_tonight)) x(n)
            cross join lateral jsonb_array_elements(coalesce(x.n -> 'pieces', '[]'::jsonb)) q(piece)
           where x.n ->> 'span_end_at' is not null and x.n ->> 'tier' in ('measured', 'estimated')) p
   where least((p.piece ->> 'end_at')::timestamptz, v_cut) > greatest((p.piece ->> 'start_at')::timestamptz, v_start);

  -- The nights: each unplug and reconnect they took off.
  v_segments := v_segments || coalesce((
    select jsonb_agg(jsonb_build_object(
             'start_at', greatest((k ->> 'start_at')::timestamptz, v_start),
             'end_at', least((k ->> 'end_at')::timestamptz, v_cut),
             'type', 'pickup',
             'label', format('Picked up, off the charger %s min', k ->> 'minutes'),
             'tier', 'measured', 'open', false, 'event_ids', k -> 'event_ids'))
      from (values (v_night), (v_tonight)) x(n)
      cross join lateral jsonb_array_elements(coalesce(x.n -> 'subtracted', '[]'::jsonb)) k
     where x.n ->> 'span_end_at' is not null and x.n ->> 'tier' in ('measured', 'estimated') and k ->> 'kind' = 'unplugged'
       and least((k ->> 'end_at')::timestamptz, v_cut) > greatest((k ->> 'start_at')::timestamptz, v_start)), '[]'::jsonb);

  -- Charges that overlap the day, wherever they began, less the nights' spans.
  v_segments := v_segments || coalesce((
    with spans as (
      select (x.n ->> 'docked_at')::timestamptz as s, (x.n ->> 'span_end_at')::timestamptz as e
        from (values (v_night), (v_tonight)) x(n)
       where x.n ->> 'span_end_at' is not null and x.n ->> 'tier' in ('measured', 'estimated')
    ),
    ch as (
      select c.id, c.end_id, c.end_kind, c.start_at as cs, least(c.end_at, v_cut) as ce
        from app._charges(v_start - interval '36 hours', v_cut) c
       where c.start_at < v_cut and least(c.end_at, v_cut) > v_start
    ),
    bounds as (
      select ch.*, t.t
        from ch
        cross join lateral (select ch.cs as t
                            union select ch.ce
                            union select sp.s from spans sp where sp.s > ch.cs and sp.s < ch.ce
                            union select sp.e from spans sp where sp.e > ch.cs and sp.e < ch.ce) t
    ),
    parts as (
      select b.*, lead(b.t) over (partition by b.id order by b.t) as nt from bounds b
    )
    select jsonb_agg(jsonb_build_object(
             'start_at', greatest(r.t, v_start), 'end_at', least(r.nt, v_cut),
             'type', 'charger',
             'label', 'On the charger'
                      || case when r.nt = r.ce and r.end_kind in ('connect', 'in_hand') then ' (no unplug logged)' else '' end,
             'tier', 'measured',
             -- No unplug or in-hand event seen: still on the charger, or ended by a later connect. Either way its end is not an event.
             'open', r.end_id is null,
             'event_ids', app._ids(r.id, r.end_id)))
      from parts r
     where r.nt is not null and r.nt > r.t
       and not exists (select 1 from spans sp where sp.s <= r.t and sp.e >= r.nt)
       and least(r.nt, v_cut) > greatest(r.t, v_start)), '[]'::jsonb);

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
-- The reply channel. Unchanged from 20261209160000 except the alarm reply:
-- an estimated night is stated as one, with its label, never as measured,
-- and the time is "off the charger and off TikTok and Instagram" (point 17).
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
                      then format(' %s h %s min off the charger and off TikTok and Instagram.', (v_night ->> 'off_phone_minutes')::int / 60, (v_night ->> 'off_phone_minutes')::int % 60)
                      when v_night ->> 'tier' = 'estimated'
                      then format(' Estimated %s h %s min off the charger and off TikTok and Instagram: %s.', (v_night ->> 'off_phone_minutes')::int / 60,
                                  (v_night ->> 'off_phone_minutes')::int % 60, v_night ->> 'label')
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
