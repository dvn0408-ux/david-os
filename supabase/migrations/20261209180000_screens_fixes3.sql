-- Screens: the third fix round of 9 December. Every function is re-created
-- whole from its 20261209160000 body; nothing is altered in place. In order:
--
--   app._bridged      a close with no app name is never bridged by the re-fire
--                     rule: it names no app, so no re-fire can follow it
--   app._night        a connect that follows a connect inside the same night
--                     (the earlier one after 6am the morning before, the later
--                     one before 11am) continues the chain: the unplug between
--                     them was missed, and it was a pick-up
--   app._app_sessions a close bridges by its own app name, never by the open's
--   app.timeline      a charge inside a night's dock is drawn off the phone,
--                     so the Timeline starts the night where Today does
--   ops.setup_steps   the wake step never goes red: a day without an alarm (a
--                     sleep-in) is behaviour; Feeds still shows the silence

-- ---------------------------------------------------------------------------
-- A close that a re-fire open of the same app follows inside 20 seconds (by
-- p_now) does not end the session. A close with no app name is never
-- bridged: app._refire matches by app name, so an open after a nameless
-- close is a new open, and the nameless close must end the session before it.
create or replace function app._bridged(p_app text, p_at timestamptz, p_now timestamptz) returns boolean
language sql stable
set search_path = ''
as $$
  select p_app is not null
     and exists (select 1 from ledger.event r
                  where r.kind = 'app.opened'
                    and lower(r.payload ->> 'app') = lower(p_app)
                    and r.occurred_at >  p_at
                    and r.occurred_at <= p_at + interval '20 seconds'
                    and r.occurred_at <= p_now)
$$;
revoke all on function app._bridged(text, timestamptz, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The night that ends on the morning of p_day (brief section 10, "Night" and
-- "Wake"). Charger events are read in order. A connect continues a chain
-- when it comes inside 30 minutes of the charger event before it (a
-- pick-up's reconnect, or the automation firing twice), or when the event
-- before it is a connect made after 6am the morning before and it comes
-- between 11pm and 11am: the unplug between them was missed, and it was a
-- pick-up (a reconnect before 11pm is a new dock after an evening charge). Any
-- other connect starts a chain, and a later start proves the chain before it
-- ended, even when its disconnect was never logged. Each charge ends at the
-- next charger event. The chain covering the most of 11pm to 6am is the
-- night's; the dock begins at the first charge in that chain that reaches
-- into the window (a charge ended by a later connect, with no unplug logged
-- between, reaches as far as the next unplug), so a desk charge earlier in
-- the evening is not the dock, and a charge that began before 6pm can be. A chain must start after 6am
-- the morning before: anything earlier is the night before's, so no night
-- runs longer than the day it is judged in. Pick-ups between the dock and
-- the wake alarm are the disconnects logged, plus each reconnect that
-- followed a connect by more than 30 minutes (its unplug was missed). Time
-- off the phone is the dock to the alarm stop, never called sleep. Wake is
-- the first alarm stop between 5am and 11am, confirmed by 300 or more steps
-- within 60 minutes, a place.left home within 60 minutes, or a water tap
-- within 20 minutes. Null fields mean unmeasured.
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
           lag(e.kind)         over w as prev_kind,
           lead(e.occurred_at) over w as next_at,
           min(e.occurred_at) filter (where e.kind = 'charger.disconnected')
             over (w rows between 1 following and unbounded following) as next_unplug_at
      from ledger.event e, win
     where e.kind in ('charger.connected', 'charger.disconnected')
       and e.occurred_at <= p_now
       and e.occurred_at >= win.c_from - interval '1 day'
    window w as (order by e.occurred_at, e.received_at, e.id)
  ),
  -- Every connect with its own charge (to the next charger event, else the
  -- clock) and how far the phone stayed on the charger as far as the ledger
  -- knows (to the next unplug logged, else the clock).
  conn as (
    select ev.id, ev.occurred_at as start_at,
           coalesce(ev.next_at, p_now) as charge_end,
           coalesce(ev.next_unplug_at, p_now) as reach_end,
           coalesce(ev.occurred_at - ev.prev_at <= interval '30 minutes'
                    or (ev.prev_kind = 'charger.connected' and ev.prev_at >= win.c_from
                        and ev.occurred_at >= win.w_start and ev.occurred_at < win.a_to), false) as chained,
           coalesce(ev.prev_kind = 'charger.connected' and ev.occurred_at - ev.prev_at > interval '30 minutes', false) as missed_unplug
      from ev, win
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
  -- The dock begins at the first charge in the chain that reaches into the
  -- window: a charge a later connect ended with no unplug logged between
  -- them reaches as far as the chain's next unplug.
  dock as (
    select c.id, c.start_at, ch.end_at, ch.next_start
      from chain ch, win w, conn c
     where c.start_at >= ch.start_at and (ch.next_start is null or c.start_at < ch.next_start)
       and least(c.reach_end, ch.end_at) > w.w_start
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
    select (select count(*)
              from ledger.event d, dock, win
             where d.kind = 'charger.disconnected'
               and d.occurred_at > dock.start_at
               and d.occurred_at < coalesce((select occurred_at from wake), least(p_now, win.w_end)))
         + (select count(*)
              from conn c, dock, win
             where c.missed_unplug and c.chained
               and c.start_at > dock.start_at
               and (dock.next_start is null or c.start_at < dock.next_start)
               and c.start_at < coalesce((select occurred_at from wake), least(p_now, win.w_end))) as n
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
-- re-fire of its own app follows inside 20 seconds does not end one; a close
-- with no app name always ends one. An open with no close is capped at 20
-- minutes and flagged; it also ends where the same app opens again, and
-- never runs past the day's end at 4am. A close with no open is counted by
-- the caller.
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
                            and not app._bridged(x.payload ->> 'app', x.occurred_at, p_now)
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
-- Every Setup step, one definition (law 10). Setup draws it; verify:setup
-- reads it through ops.setup_evidence; both judge staleness with
-- ops.feed_health, the rows Feeds shows and N14 reads. The rule: a step is
-- waiting until its evidence exists; once proven it goes red only when a
-- feed it depends on has stopped (status stale: silent past the gap its
-- registry row names), never from behaviour. Kinds with no expected gap
-- (the heartbeat, app opens, taps, bank alerts, steps, notes, water,
-- check-ins) are behaviour, so their steps stay proven. The alarm stop is
-- behaviour too, though its registry row has a gap: a day without an alarm
-- (a weekend sleep-in) is not a broken automation, so the wake step names
-- no feed and stays proven once proven; Feeds still shows the alarm's
-- silence against its gap, as information. The charger
-- automations are the phone's daily proof of life, so the ping step follows
-- charger.connected. The rules tick (3 minutes) and the nightly checks (a
-- PASS inside 26 hours; FAIL red, DID_NOT_RUN waiting) are jobs that stop,
-- judged on their own clocks. Evidence is any line the ledger holds (a key
-- only once it exists); p_now is the clock staleness is judged against.
create or replace function ops.setup_steps(p_now timestamptz default now())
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
           (select wake from seen), null, '{}',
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


-- ---------------------------------------------------------------------------
-- The Timeline. Unchanged from 20261209160000 except that a charge inside a
-- night's dock (from app._night's dock to the end of its chain, for the
-- night that ends this morning and the one that begins tonight) is drawn as
-- off the phone, so the Timeline starts the night where Today does: a dock
-- at 10:20pm whose unplug was missed before an 11pm reconnect is off the
-- phone from 10:20pm on both.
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
           'type', case when is_off then 'off_phone' else 'charger' end,
           'label', case when is_off then 'Off the phone' else 'On the charger' end
                    || case when next_kind = 'charger.connected' then ' (no unplug logged)' else '' end,
           'tier', 'measured',
           -- No disconnect seen: still on the charger, or ended by a later connect. Either way its end is not an event.
           'open', end_id is null,
           'event_ids', app._ids(id, end_id))), '[]'::jsonb)
    into v_segments
    from (select c.*,
                 coalesce((c.raw_start < app._at(v_day, time '06:00') and c.raw_end > app._at(v_day - 1, time '23:00'))
                       or (c.raw_start < app._at(v_day + 1, time '06:00') and c.raw_end > app._at(v_day, time '23:00'))
                       -- inside a night's dock: from the dock to the wake (else 6am), within the dock's chain
                       or (c.raw_start >= (v_night ->> 'docked_at')::timestamptz
                           and c.raw_start < least((v_night ->> 'dock_end_at')::timestamptz,
                                                   coalesce((v_night ->> 'wake_at')::timestamptz, app._at(v_day, time '06:00'))))
                       or (c.raw_start >= (v_tonight ->> 'docked_at')::timestamptz
                           and c.raw_start < least((v_tonight ->> 'dock_end_at')::timestamptz,
                                                   coalesce((v_tonight ->> 'wake_at')::timestamptz, app._at(v_day + 1, time '06:00')))),
                          false) as is_off
            from clipped c) typed;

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
