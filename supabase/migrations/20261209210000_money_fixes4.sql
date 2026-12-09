-- Money and rules, fourth fix pass (9 December). Functions are re-created
-- whole from their latest bodies: money.merchant_brand_of and money.txn_all
-- and app.money_summary from 20261209190000_money_fixes3.sql, ops.feed_health
-- from 20261209150000_money_rules_fixes.sql, nudge.app_sessions replaced by a
-- wrapper over app._app_sessions (20261209180000_screens_fixes3.sql).
--
--   money.merchant_brand   'mcdonald' alone is a surname, not the brand
--                          ("MCDONALD JONES HOMES"); 'mcdonald s' replaces it.
--   money.merchant_brand_except  phrases that cancel a brand ("RONALD
--                          MCDONALD HOUSE", "MCDONALD JONES"). Rows, not code.
--   money.merchant_brand_of  reads the exceptions; more apostrophe marks dropped.
--   money.txn_all          a tap whose amount was unreadable joins an alert
--                          (3 minutes, merchant floor) or a feed row no readable
--                          sighting took (merchant floor, same day window), so
--                          the bank's amount measures it and it counts once.
--   app.money_summary      a purchase with no readable amount stays out of every
--                          dollar total but is counted: in watched (month_total
--                          null, tier unmeasured, note 'amount unreadable') and
--                          as 'unreadable' on today, week and month.
--   nudge.app_sessions     one definition of a session: app._app_sessions (the
--                          screens' re-fire and bridged-close rules), so N7's
--                          sessions agree with Today.
--   ledger.event_kind.gap_rest_days  ISO weekdays (of the 4am day) whose time
--                          does not count against a kind's expected gap.
--                          alarm.stopped: 50 hours, Saturday and Sunday rest.
--   ops.feed_health        status judges the silence net of rest days; the
--                          silence column stays the real silence.

-- ---------------------------------------------------------------------------
-- 1. Brand aliases: phrases, exceptions.
delete from money.merchant_brand where phrase = 'mcdonald';
insert into money.merchant_brand (phrase, brand, note) values
  ('mcdonald s', 'mcdonalds', 'McDonald''s with an apostrophe the normaliser does not know')
on conflict (phrase) do update set brand = excluded.brand, note = excluded.note;

create table if not exists money.merchant_brand_except (
  phrase text primary key check (phrase ~ '^[a-z0-9]+( [a-z0-9]+)*$' and length(phrase) between 2 and 60),
  brand  text not null check (brand ~ '^[a-z0-9_]{2,40}$'),
  note   text
);
alter table money.merchant_brand_except enable row level security;
revoke all on money.merchant_brand_except from public, anon, authenticated;
comment on table money.merchant_brand_except is 'A phrase that, matched as whole words in the merchant text, means the text does not name the brand even if a brand phrase matches: a builder or a charity that shares the name.';
insert into money.merchant_brand_except (phrase, brand, note) values
  ('mcdonald jones', 'mcdonalds', 'McDonald Jones Homes, a builder'),
  ('ronald mcdonald', 'mcdonalds', 'Ronald McDonald House, a charity')
on conflict (phrase) do update set brand = excluded.brand, note = excluded.note;

-- The brand a merchant text names, longest phrase first, unless an exception
-- for that brand is in the text too. Null when none.
create or replace function money.merchant_brand_of(p_text text) returns text
language sql stable
set search_path = ''
as $$
  with n as (
    select ' ' || trim(regexp_replace(regexp_replace(lower(p_text), '[''`’‘ʼ]', '', 'g'), '[^a-z0-9]+', ' ', 'g')) || ' ' as t
  )
  select b.brand
    from money.merchant_brand b, n
   where p_text is not null
     and position(' ' || b.phrase || ' ' in n.t) > 0
     and not exists (select 1 from money.merchant_brand_except x
                      where x.brand = b.brand and position(' ' || x.phrase || ' ' in n.t) > 0)
   order by length(b.phrase) desc, b.phrase
   limit 1
$$;

-- ---------------------------------------------------------------------------
-- 2. The purchases. As in 190000, except that a tap whose amount was
-- unreadable is joined to the alert or feed row that measured it.
create or replace function money.txn_all(p_from date, p_to date, p_now timestamptz default now())
returns table (
  id uuid, at timestamptz, day_key date, merchant text, amount numeric, card text, account text,
  state text, confirmed boolean, category text, watched text, tier text, sources uuid[],
  excluded_as text, feed_id uuid, review text
)
language sql stable
set search_path = ''
as $$
  with s as (
    select * from money.sightings
     where day_key between p_from - 6 and p_to + 6
       and at <= p_now
       and received_at <= p_now
  ),
  feed_all as (
    select *,
           min(received_at) over (partition by pocketsmith_id) as first_seen,
           bool_or(pending) over (partition by pocketsmith_id) as was_pending
      from s where kind = 'txn.synced'
  ),
  feed_v as (
    select distinct on (pocketsmith_id) *
      from feed_all
     order by pocketsmith_id, updated_at desc nulls last, received_at desc
  ),
  -- A pending row and its posted twin under a new id: same account, same
  -- signed amount (or within 20 % where the trade settles variably), the
  -- merchant floor holds, and the posted row is dated 0 to 5 days after the
  -- pending row, whichever arrived first (the same pull included). A posted
  -- row dated the day before pairs only if it arrived later. A row that was
  -- ever pending under its own id already has its pending version.
  pp_cand as (
    select p.event_id as pending_id, q.event_id as posted_id,
           (q.signed_amount = p.signed_amount) as exact,
           money.merchant_score(regexp_replace(p.merchant, '(?i)^\s*pending\s*-?\s*', ''), q.merchant) as score,
           abs(q.feed_date - p.feed_date) as dd,
           p.feed_date as p_date, p.first_seen as p_seen, q.feed_date as q_date, q.first_seen as q_seen
      from feed_v p
      join feed_v q on not q.pending and q.pocketsmith_id <> p.pocketsmith_id
     where p.pending
       and not q.was_pending
       and q.account_raw is not distinct from p.account_raw
       and sign(q.signed_amount) = sign(p.signed_amount)
       and (q.feed_date between p.feed_date and p.feed_date + 5
            or (q.feed_date = p.feed_date - 1 and q.first_seen > p.first_seen))
       and (q.signed_amount = p.signed_amount
            or (money.settles_variably(coalesce(q.feed_category, p.feed_category), q.merchant, p.merchant)
                and abs(q.amount - p.amount) <= 0.2 * p.amount))
       and money.merchant_floor(p.merchant, q.merchant)
  ),
  -- Paired as a whole, not greedily: the most pairs, then the least cost. Cost:
  -- an inexact amount 1000, merchant unlikeness up to 100, a day apart 1.
  pp_ranked as (
    select c.*,
           dense_rank() over (order by c.p_date, c.p_seen, c.pending_id) as po,
           dense_rank() over (order by c.q_date, c.q_seen, c.posted_id) as qo
      from pp_cand c
  ),
  pp as (
    select x.pending_id, x.posted_id
      from money.pair_twins((
             select jsonb_agg(jsonb_build_object(
                      'p', r.pending_id, 'q', r.posted_id, 'po', r.po, 'qo', r.qo,
                      'c', case when r.exact then 0 else 1000 end + (1 - coalesce(r.score, 0)) * 100 + r.dd))
               from pp_ranked r)) x
  ),
  feed as (
    select f.*,
           coalesce((select array_agg(x.pending_id) from pp x where x.posted_id = f.event_id), '{}'::uuid[]) as absorbed,
           -- A hold the bank let go: pending, dated more than 7 days ago, not
           -- delivered again for 7 days, and no posted twin (it was not absorbed).
           (f.pending
            and f.feed_date < ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date - 7
            and f.received_at < p_now - interval '7 days') as released
      from feed_v f
     where not exists (select 1 from pp x where x.pending_id = f.event_id)
  ),
  inst as (
    select * from s where kind in ('pay.tapped', 'bank.notified')
  ),
  -- A tap and an alert within 3 minutes for the same amount are one purchase:
  -- on the same card, or any card when the tap's card was unreadable. A tap
  -- whose amount was unreadable joins an alert within 3 minutes when both
  -- name a merchant and the merchant floor holds; the alert's amount is then
  -- the purchase's amount. Equal amounts are preferred.
  ta_cand as (
    select a.event_id as alert_id, t.event_id as tap_id, abs(extract(epoch from a.at - t.at)) as dt,
           (t.amount is not null) as exact
      from inst a
      join inst t on t.kind = 'pay.tapped'
     where a.kind = 'bank.notified' and a.direction = 'debit' and not a.declined
       and a.amount is not null
       and (a.amount = t.amount
            or (t.amount is null
                and money.merchant_norm(t.merchant) is not null and money.merchant_norm(a.merchant) is not null
                and money.merchant_floor(a.merchant, t.merchant)))
       and abs(extract(epoch from a.at - t.at)) <= 180
       and (money.same_account(a.account, t.account) or t.account_guessed)
  ),
  ta_alert as (select distinct on (alert_id) * from ta_cand order by alert_id, exact desc, dt),
  ta_pair  as (select distinct on (tap_id) * from ta_alert order by tap_id, exact desc, dt),
  inst_g as (
    select i.*, case when i.kind = 'bank.notified' then coalesce(p.tap_id, i.event_id) else i.event_id end as gid
      from inst i left join ta_pair p on p.alert_id = i.event_id
  ),
  g as (
    select gid,
           min(at) as at,
           min(day_key) as day_key,
           coalesce(max(amount) filter (where kind = 'bank.notified'), max(amount) filter (where kind = 'pay.tapped')) as amount,
           coalesce(max(merchant) filter (where kind = 'bank.notified'), max(merchant) filter (where kind = 'pay.tapped')) as merchant,
           coalesce(max(account) filter (where kind = 'bank.notified'), max(account) filter (where kind = 'pay.tapped')) as account,
           coalesce(max(account_raw) filter (where kind = 'bank.notified'), max(account_raw) filter (where kind = 'pay.tapped')) as account_raw,
           bool_and(account_guessed) as account_guessed,
           bool_or(declined) as declined,
           bool_and(direction = 'credit') as credit,
           array_agg(event_id order by at) as sources
      from inst_g
     group by gid
  ),
  explained0 as materialized (
    select f.*,
           case when f.transfer then 'transfer'
                when money.is_transfer_payee(f.merchant) then 'repayment'
                when f.account_kind = 'investment' then 'investment'
                end as why,
           money.category_of(f.merchant) as cat
      from feed f
  ),
  -- One leg flagged as a transfer, the other not: the other leg is an equal
  -- and opposite amount on another of his accounts within 3 days, not a card
  -- purchase and not a known merchant. A flagged leg whose partner is flagged
  -- too is already a pair and takes no other leg. With an own-account payee
  -- (OSKO or PayID to his name or account) the other leg is a transfer;
  -- without it, it stays spending and is listed for review.
  half_cand as (
    select x.event_id as flagged_id, y.event_id as other_id,
           money.is_own_transfer_payee(y.merchant) as evidence,
           abs(x.feed_date - y.feed_date) as dd
      from explained0 x
      join explained0 y on y.why is null
                       and y.direction <> x.direction
                       and y.amount = x.amount
                       and y.account_raw is distinct from x.account_raw
                       and abs(y.feed_date - x.feed_date) <= 3
     where x.transfer
       and y.account in ('nab', 'ubank', 'commbank', 'westpac', 'up')
       and not (y.direction = 'debit' and y.account_kind = 'credit')
       and y.cat is null
       and not exists (select 1 from explained0 z
                        where z.transfer and z.event_id <> x.event_id
                          and z.direction <> x.direction and z.amount = x.amount
                          and z.account_raw is distinct from x.account_raw
                          and abs(z.feed_date - x.feed_date) <= 3)
  ),
  half_y as (select distinct on (other_id) * from half_cand order by other_id, evidence desc, dd),
  half   as materialized (select distinct on (flagged_id) * from half_y order by flagged_id, evidence desc, dd),
  explained as materialized (
    select f.*,
           case when f.why is not null then f.why
                when h.evidence then 'transfer' end as why2,
           (h.other_id is not null and not h.evidence and f.direction = 'debit') as half_check
      from explained0 f
      left join half h on h.other_id = f.event_id
  ),
  -- Neither leg flagged: an equal and opposite pair across two of his
  -- accounts within 3 days, neither explained, the debit not on a card,
  -- neither a known merchant, one to one.
  xfer_cand as (
    select d.event_id as debit_id, c.event_id as credit_id,
           abs(d.feed_date - c.feed_date) as dd, money.merchant_score(d.merchant, c.merchant) as score
      from explained d
      join explained c on c.why2 is null and c.direction = 'credit'
     where d.why2 is null and d.direction = 'debit'
       and c.account_raw is distinct from d.account_raw
       and c.amount = d.amount
       and abs(c.feed_date - d.feed_date) <= 3
       and coalesce(d.account_kind, 'deposit') <> 'credit'
       and d.cat is null
       and c.cat is null
  ),
  xfer_d as (select distinct on (debit_id) * from xfer_cand order by debit_id, dd, score desc),
  xfer   as materialized (select distinct on (credit_id) * from xfer_d order by credit_id, dd, score desc),
  xfer_ids as materialized (select debit_id as event_id from xfer union select credit_id from xfer),
  feed_x as materialized (
    select f.*,
           case when f.why2 is not null then f.why2
                when x.event_id is not null then 'transfer'
                when f.direction = 'credit' then 'credit'
                end as excluded_as
      from explained f
      left join xfer_ids x on x.event_id = f.event_id
  ),
  -- A feed row matches an earlier sighting: equal amount (or within 20 % where
  -- the trade settles variably), dated one day before to four days after, on
  -- the same account; or, for a tap whose card was unreadable, on any of his
  -- accounts where the merchant floor holds. The default card first, then the
  -- closest merchant text, then the nearest time.
  fg_cand as (
    select f.event_id as feed_id, g.gid,
           (f.amount = g.amount) as exact,
           (f.account is not distinct from g.account) as same_acct,
           money.merchant_score(f.merchant, g.merchant) as score,
           abs(extract(epoch from f.at - g.at)) as dt
      from feed_x f
      join g on g.amount is not null and not g.declined and not g.credit
     where f.excluded_as is null and f.direction = 'debit'
       and (money.same_account(f.account, g.account)
            or (g.account_guessed and money.merchant_floor(f.merchant, g.merchant)))
       and g.day_key between f.feed_date - 4 and f.feed_date + 1
       and (f.amount = g.amount
            or (money.settles_variably(f.feed_category, f.merchant, g.merchant)
                and abs(f.amount - g.amount) <= 0.2 * g.amount))
  ),
  fg_feed as (select distinct on (feed_id) * from fg_cand order by feed_id, exact desc, same_acct desc, score desc, dt),
  fg_pair0 as (select distinct on (gid) * from fg_feed order by gid, exact desc, same_acct desc, score desc, dt),
  -- A tap whose amount was unreadable (and no alert gave one) joins a feed
  -- row no readable sighting took: both name a merchant, the merchant floor
  -- holds, the same account (or any, when the tap's card was guessed), dated
  -- one day before to four days after. The feed row's amount is then the
  -- purchase's amount. One to one, the closest merchant, then the nearest time.
  fgu_cand as (
    select f.event_id as feed_id, g.gid,
           false as exact,
           (f.account is not distinct from g.account) as same_acct,
           money.merchant_score(f.merchant, g.merchant) as score,
           abs(extract(epoch from f.at - g.at)) as dt
      from feed_x f
      join g on g.amount is null and not g.declined and not g.credit
     where f.excluded_as is null and f.direction = 'debit'
       and not exists (select 1 from fg_pair0 p where p.feed_id = f.event_id)
       and money.merchant_norm(g.merchant) is not null and money.merchant_norm(f.merchant) is not null
       and money.merchant_floor(f.merchant, g.merchant)
       and (money.same_account(f.account, g.account) or g.account_guessed)
       and g.day_key between f.feed_date - 4 and f.feed_date + 1
  ),
  fgu_feed as (select distinct on (feed_id) * from fgu_cand order by feed_id, same_acct desc, score desc, dt),
  fgu_pair as (select distinct on (gid) * from fgu_feed order by gid, same_acct desc, score desc, dt),
  fg_pair as (
    select * from fg_pair0
    union all
    select * from fgu_pair
  ),
  refund_cand as (
    select c.event_id as credit_id, d.event_id as debit_id, money.merchant_score(c.merchant, d.merchant) as score
      from feed_x c
      join feed_x d on d.excluded_as is null and d.direction = 'debit'
     where c.excluded_as = 'credit'
       and money.same_account(c.account, d.account)
       and c.amount = d.amount
       and d.feed_date <= c.feed_date and c.feed_date - d.feed_date <= 30
       and money.merchant_score(c.merchant, d.merchant) >= 0.5
  ),
  refund_c as (select distinct on (credit_id) * from refund_cand order by credit_id, score desc),
  refund   as (select distinct on (debit_id) * from refund_c order by debit_id, score desc),
  rows_feed as (
    select f.event_id as id,
           coalesce(g.at, f.at) as at,
           coalesce(g.day_key, f.feed_date) as day_key,
           coalesce(f.merchant, g.merchant) as merchant,
           f.amount,
           coalesce(f.account_raw, g.account_raw, f.account, g.account) as card,
           coalesce(f.account, g.account) as account,
           case when f.excluded_as is not null then 'excluded'
                when r.debit_id is not null then 'refunded'
                when f.released then 'released'
                when f.pending then 'pending'
                else 'posted' end as state,
           true as confirmed,
           f.feed_category as feed_category,
           coalesce(f.merchant, g.merchant) as cat_text,
           array_remove(array[f.event_id] || f.absorbed || coalesce(g.sources, '{}'::uuid[]), null) as sources,
           f.excluded_as,
           f.event_id as feed_id,
           case when f.excluded_as is not null or r.debit_id is not null then null
                when f.released then 'released, check'
                when f.half_check then 'check: transfer or spend?' end as review
      from feed_x f
      left join fg_pair p on p.feed_id = f.event_id
      left join g on g.gid = p.gid
      left join refund r on r.debit_id = f.event_id
  ),
  rows_inst as (
    select g.gid as id, g.at, g.day_key, g.merchant, g.amount, coalesce(g.account_raw, g.account) as card, g.account,
           case when g.declined then 'reversed'
                when g.credit then 'excluded'
                when g.amount is not null and g.at < p_now - interval '5 days' then 'reversed'
                else 'seen' end as state,
           false as confirmed,
           null::text as feed_category,
           g.merchant as cat_text,
           g.sources,
           case when g.credit then 'credit' end as excluded_as,
           null::uuid as feed_id,
           null::text as review
      from g
     where not exists (select 1 from fg_pair p where p.gid = g.gid)
  ),
  refund_credits as (
    select credit_id from refund
  ),
  all_rows as (
    select * from rows_feed
    union all
    select * from rows_inst
  )
  select a.id, a.at, a.day_key, a.merchant, a.amount, a.card, a.account,
         a.state, a.confirmed,
         coalesce(a.feed_category, m.cat, 'uncategorised') as category,
         case when m.cat = any (money.watched_categories()) then m.cat end as watched,
         'measured'::text as tier,
         a.sources,
         case when a.id in (select credit_id from refund_credits) then 'refund' else a.excluded_as end as excluded_as,
         a.feed_id,
         a.review
    from all_rows a
    cross join lateral (select money.category_of(a.cat_text) as cat) m
   where a.day_key between p_from and p_to
   order by a.at desc
$$;


revoke all on all functions in schema money from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. The Money screen. A purchase with no readable amount (a tap no alert or
-- feed row has measured yet) is in no dollar total and not in latest, but it
-- is counted: unmeasured is never a pass. Today, week and month carry
-- 'unreadable', the number of such purchases in the period. A watched
-- category with one carries month_total null, known_total (the readable
-- part), unreadable, unreadable_ids (to open them), tier 'unmeasured' and the
-- note 'amount unreadable'. A purchase with no readable amount and no
-- merchant is in no category, so it shows only as unreadable.
create or replace function app.money_summary(p_now timestamptz default now()) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with me as (
    select auth.uid() as uid, (select value::uuid from ops.setting where key = 'owner_user_id') as owner
  ),
  clock as (
    select ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date as today
  ),
  bounds as (
    select today,
           (today - ((extract(isodow from today)::int - 1)))::date as week_start,
           date_trunc('month', today)::date as month_start,
           (date_trunc('month', today) + interval '1 month')::date - 1 as month_end
      from clock
  ),
  t_all as (
    select x.* from bounds b, money.txn_all(b.month_start - 7, b.today, p_now) x
     where x.excluded_as is null
       and x.state in ('seen', 'pending', 'posted', 'reversed', 'refunded', 'released')
  ),
  t as (
    select * from t_all where amount is not null
  ),
  counted as (
    select * from t where state in ('seen', 'pending', 'posted')
  ),
  unread as (
    select * from t_all where amount is null and state in ('seen', 'pending', 'posted')
  ),
  lim as (
    select value::numeric as month_limit from ops.setting where key = 'money_month_limit' and value ~ '^\d+(\.\d+)?$'
  ),
  month_spent as (
    select coalesce(sum(amount), 0) as spent from counted, bounds b where day_key between b.month_start and b.today
  ),
  westpac as (
    select value::date as last_day from ops.setting where key = 'westpac_last_day' and value ~ '^\d{4}-\d{2}-\d{2}$'
  ),
  findings as (
    select c.at, jsonb_build_object(
             'kind', 'westpac_spend', 'id', c.id, 'at', c.at, 'day_key', c.day_key, 'merchant', c.merchant,
             'amount', c.amount, 'state', c.state, 'tier', c.tier, 'sources', to_jsonb(c.sources),
             'text', format('%s on the Westpac card on %s. Nothing should be on it after %s.',
                            to_char(c.amount, 'FM$999G999G990.00'), to_char(c.day_key, 'FMDD Mon'), to_char(w.last_day, 'FMDD Mon'))) as f
      from counted c, westpac w
     where c.account = 'westpac' and c.day_key > w.last_day
    union all
    select c.at, jsonb_build_object(
             'kind', 'transfer_or_spend', 'id', c.id, 'at', c.at, 'day_key', c.day_key, 'merchant', c.merchant,
             'amount', c.amount, 'state', c.state, 'tier', c.tier, 'sources', to_jsonb(c.sources),
             'text', format('Check: transfer or spend? %s from %s on %s (%s). The same amount went into another of your accounts marked as a transfer. Counted as spending.',
                            to_char(c.amount, 'FM$999G999G990.00'), coalesce(c.card, c.account, 'an account'), to_char(c.day_key, 'FMDD Mon'),
                            coalesce(c.merchant, 'no payee'))) as f
      from counted c
     where c.review = 'check: transfer or spend?'
    union all
    select r.at, jsonb_build_object(
             'kind', 'released_hold', 'id', r.id, 'at', r.at, 'day_key', r.day_key, 'merchant', r.merchant,
             'amount', r.amount, 'state', r.state, 'tier', r.tier, 'sources', to_jsonb(r.sources),
             'text', format('Released, check: %s at %s on %s was held and never posted. Not counted.',
                            to_char(r.amount, 'FM$999G999G990.00'), coalesce(r.merchant, 'an unknown merchant'), to_char(r.day_key, 'FMDD Mon'))) as f
      from t r
     where r.state = 'released'
  ),
  watched_rows as (
    select c.watched, c.amount, null::uuid as unread_id from counted c, bounds b
     where c.watched is not null and c.day_key between b.month_start and b.today
    union all
    select u.watched, null::numeric, u.id from unread u, bounds b
     where u.watched is not null and u.day_key between b.month_start and b.today
  ),
  watched_g as (
    select watched,
           coalesce(sum(amount), 0) as known_total,
           count(*) as n,
           count(unread_id) as nu,
           coalesce(jsonb_agg(unread_id) filter (where unread_id is not null), '[]'::jsonb) as unread_ids
      from watched_rows
     group by watched
  )
  select case when (select uid from me) is null or (select uid from me) is distinct from (select owner from me) then null else jsonb_build_object(
    'day_key', (select today from bounds),
    'today', (select jsonb_build_object(
                'spent', coalesce(sum(amount), 0),
                'unconfirmed', coalesce(sum(amount) filter (where not confirmed), 0),
                'count', count(*),
                'unreadable', (select count(*) from unread u, bounds b2 where u.day_key = b2.today),
                'tier', 'measured')
              from counted, bounds b where day_key = b.today),
    'week', (select jsonb_build_object(
               'spent', coalesce(sum(amount), 0),
               'unconfirmed', coalesce(sum(amount) filter (where not confirmed), 0),
               'count', count(*),
               'unreadable', (select count(*) from unread u, bounds b2 where u.day_key between b2.week_start and b2.today),
               'tier', 'measured')
             from counted, bounds b where day_key between b.week_start and b.today),
    'month', (select jsonb_build_object(
                'spent', m.spent,
                'unconfirmed', (select coalesce(sum(amount) filter (where not confirmed), 0) from counted where day_key between b.month_start and b.today),
                'unreadable', (select count(*) from unread u where u.day_key between b.month_start and b.today),
                'limit', (select month_limit from lim),
                'pace_pct', case when (select month_limit from lim) is null or (select month_limit from lim) = 0 then null
                                 else round(100 * m.spent / (select month_limit from lim)) end,
                'elapsed_pct', round(100.0 * (b.today - b.month_start + 1) / (b.month_end - b.month_start + 1)),
                'days_left', b.month_end - b.today,
                'tier', case when (select month_limit from lim) is null then 'unmeasured' else 'measured' end)
              from month_spent m, bounds b),
    'latest', (select coalesce(jsonb_agg(jsonb_build_object(
                 'id', id, 'at', at, 'day_key', day_key, 'merchant', merchant, 'amount', amount, 'card', card,
                 'state', state, 'confirmed', confirmed, 'category', category, 'watched', watched,
                 'tier', tier, 'sources', to_jsonb(sources), 'review', review) order by at desc), '[]'::jsonb)
               from (select * from t order by at desc limit 30) l),
    'watched', (select coalesce(jsonb_agg(jsonb_build_object(
                  'category', watched,
                  'month_total', case when nu = 0 then known_total end,
                  'known_total', known_total,
                  'count', n,
                  'unreadable', nu,
                  'unreadable_ids', unread_ids,
                  'tier', case when nu = 0 then 'measured' else 'unmeasured' end,
                  'note', case when nu = 1 then 'amount unreadable'
                               when nu > 1 then nu || ' amounts unreadable' end)
                  order by (nu > 0) desc, known_total desc, watched), '[]'::jsonb)
                from watched_g),
    'findings', (select coalesce(jsonb_agg(f order by at desc), '[]'::jsonb) from findings),
    'feeds', jsonb_build_array(
               jsonb_build_object('source', 'taps', 'as_at', (select max(received_at) from ledger.event where kind = 'pay.tapped')),
               jsonb_build_object('source', 'alerts', 'as_at', (select max(received_at) from ledger.event where kind = 'bank.notified')),
               jsonb_build_object('source', 'pocketsmith', 'as_at', coalesce(
                 (select value::timestamptz from ops.setting where key = 'pocketsmith_last_pull' and value ~ '^\d{4}-\d{2}-\d{2}'),
                 (select max(received_at) from ledger.event where kind = 'txn.synced')),
                 'last_delivered_at', (select max(received_at) from ledger.event where kind = 'txn.synced'))),
    'default_card', (select value from ops.setting where key = 'default_card'),
    'nab', jsonb_build_object('available_credit', null, 'tier', 'unmeasured')
  ) end
$$;
revoke all on function app.money_summary(timestamptz) from public, anon;
grant execute on function app.money_summary(timestamptz) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. N7's sessions are Today's sessions: app._app_sessions decides (a pause
-- re-fire continues a session, a bridged close does not end one, a nameless
-- close always does, an open with no close is capped at 20 minutes and at the
-- day's 4am end). Same signature, so nudge.tick is unchanged. flagged now
-- means "no close seen", as on Today; N7 does not read it.
create or replace function nudge.app_sessions(p_day date, p_until timestamptz)
returns table (app text, started_at timestamptz, ended_at timestamptz, minutes numeric, flagged boolean)
language sql stable
set search_path = ''
as $$
  select s.app, s.start_at, s.end_at,
         round(extract(epoch from s.end_at - s.start_at) / 60, 1),
         s.flagged
    from app._app_sessions(p_day, p_until) s
   where s.app in ('instagram', 'tiktok')
$$;
revoke all on function nudge.app_sessions(date, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. Rest days in a kind's gap. A day without an alarm is behaviour (a
-- sleep-in, a weekend), not a broken automation. alarm.stopped is judged over
-- 50 hours, so one weekday sleep-in passes and two in a row do not, and the
-- time of Saturday's and Sunday's 4am days does not count, so a weekend with
-- no alarm passes too. A dead automation is still caught: by the second
-- weekday morning without a stop.
alter table ledger.event_kind add column if not exists gap_rest_days smallint[]
  check (gap_rest_days is null or gap_rest_days <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[]);
comment on column ledger.event_kind.gap_rest_days is 'ISO weekdays (1 Monday to 7 Sunday) of the 4am day whose time does not count against expected_gap. Null: every day counts.';
update ledger.event_kind set expected_gap = interval '50 hours', gap_rest_days = array[6, 7]::smallint[] where kind = 'alarm.stopped';

-- Feed health, one row per kind. As in 150000, except that status compares
-- the silence net of the kind's rest days with its gap. The silence column is
-- still the real silence, so Feeds and N14 say how long it really was.
create or replace function ops.feed_health(p_now timestamptz default now())
returns table (
  kind text, area text, expected_gap interval, gap_clock text,
  last_occurred_at timestamptz, last_delivered_at timestamptz, measured_at timestamptz,
  silence interval, status text, events bigint, last_pull_at timestamptz
)
language sql stable
set search_path = ''
as $$
  with pull as (
    select max(s.value::timestamptz) as at
      from ops.setting s
     where s.key = 'pocketsmith_last_pull'
       and s.value ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'
  )
  select k.kind, k.area, k.expected_gap, k.gap_clock,
         l.last_occurred_at, l.last_delivered_at,
         m.at as measured_at,
         p_now - m.at as silence,
         case when l.n = 0 then 'never'
              when k.expected_gap is not null and (p_now - m.at) - r.rest > k.expected_gap then 'stale'
              else 'ok' end as status,
         l.n as events,
         case when k.kind = 'txn.synced' and (select at from pull) <= p_now then (select at from pull) end as last_pull_at
    from ledger.event_kind k
    cross join lateral (
      select max(e.occurred_at) as last_occurred_at, max(e.received_at) as last_delivered_at, count(*) as n
        from ledger.event e
       where e.kind = k.kind and e.occurred_at <= p_now and e.received_at <= p_now
    ) l
    cross join lateral (
      select case when k.gap_clock = 'received'
                  then greatest(l.last_delivered_at,
                                case when k.kind = 'txn.synced' and (select at from pull) <= p_now then (select at from pull) end)
                  else l.last_occurred_at end as at
    ) m
    -- The rest-day time inside the silence: each 4am day whose ISO weekday is
    -- a rest day, clipped to the silence.
    cross join lateral (
      select coalesce(sum(greatest(interval '0',
                least(p_now, ((d.d + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane')
              - greatest(m.at, (d.d::timestamp + time '04:00') at time zone 'Australia/Brisbane'))), interval '0') as rest
        from generate_series(((m.at at time zone 'Australia/Brisbane') - interval '4 hours')::date::timestamp,
                             ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date::timestamp,
                             interval '1 day') as d0(x)
        cross join lateral (select d0.x::date as d) d
       where k.gap_rest_days is not null and m.at is not null and m.at < p_now
         and extract(isodow from d.d)::smallint = any (k.gap_rest_days)
    ) r
   where k.kind <> 'test.ping'
$$;
revoke all on function ops.feed_health(timestamptz) from public, anon, authenticated;
