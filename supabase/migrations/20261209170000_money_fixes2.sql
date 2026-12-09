-- Money, second fix pass (9 December). Functions are re-created whole.
--
--   money.merchant_map     bare keywords: the whole merchant text apart from
--                          digits and company or web noise ("NEDS", "NEDS PTY
--                          LTD" are the bookmaker; "NEDS BUTCHER" is not).
--   money.merchant_keyword the map keyword a merchant text matches; category_of
--                          reads it.
--   money.merchant_floor   the least two merchant texts must share to be one
--                          purchase: the first word (or its first four letters),
--                          shared words, or the same map keyword. Null on
--                          either side cannot be judged and passes.
--   money.is_own_transfer_payee  OSKO, PayID or a transfer to his own name or
--                          one of his account titles.
--   money.parse_alert      the merchant runs from the matched "at" to the card
--                          or account tail ("on your card", "ending", "using",
--                          a date, the end); an "at the" or "to the" inside the
--                          name never cuts it.
--   money.sightings        account_guessed: the tap's card was unreadable and
--                          the default card was assumed.
--   money.txn_all          a tap on the guessed card pairs with an alert or a
--                          feed row on any of his accounts, the default card
--                          preferred; a pending row and its posted twin pair
--                          whatever order they arrived in (same pull too), when
--                          the amounts are equal, the posted row is dated 0 to
--                          5 days after (a day before only when it arrived
--                          later) and the merchant floor holds; a pending row
--                          older than 7 days, not re-delivered for 7 days and
--                          never posted is 'released' and out of spending; a
--                          flagged transfer leg takes its unflagged equal and
--                          opposite leg on another of his accounts as a transfer
--                          when that leg's payee is an own-account transfer, and
--                          otherwise leaves it as spending marked for review.
--                          New last column: review.
--   money.txn              lists released rows.
--   app.money_summary      latest rows carry review; findings gain
--                          transfer_or_spend and released_hold.
--   ops.verify_money       a released hold passes; a pending row older than 7
--                          days that was re-delivered within 7 days still fails,
--                          so the check clears 7 days after the last sighting.

-- ---------------------------------------------------------------------------
-- 1. The merchant map: bare keywords.
alter table money.merchant_map add column if not exists bare boolean not null default false;
comment on column money.merchant_map.bare is 'The keyword must be the whole merchant text once digits and company or web noise (pty, ltd, com, au, online) are dropped. For names that are also common words in other trades.';
insert into money.merchant_map (pattern, category, whole_word, bare) values ('neds', 'betting', true, true)
on conflict (pattern) do update set category = excluded.category, whole_word = excluded.whole_word, bare = excluded.bare;

-- The map keyword a merchant text matches, longest first. Null when none.
create or replace function money.merchant_keyword(p_merchant text) returns text
language sql stable
set search_path = ''
as $$
  with n as (
    select ' ' || trim(regexp_replace(lower(p_merchant), '[^a-z0-9]+', ' ', 'g')) || ' ' as t
  ),
  b as (
    select ' ' || trim(regexp_replace(regexp_replace(n.t, '\m(pty|ltd|limited|co|com|net|org|au|aus|australia|www|online|app|[0-9]+)\M', ' ', 'g'),
                                      '\s+', ' ', 'g')) || ' ' as t
      from n
  )
  select m.pattern
    from money.merchant_map m, n, b
   where p_merchant is not null
     and case when m.bare then b.t = ' ' || m.pattern || ' '
              else position((' ' || m.pattern || case when m.whole_word then ' ' else '' end) in n.t) > 0 end
   order by length(m.pattern) desc, m.pattern
   limit 1
$$;

create or replace function money.category_of(p_merchant text) returns text
language sql stable
set search_path = ''
as $$
  select m.category from money.merchant_map m where m.pattern = money.merchant_keyword(p_merchant)
$$;

-- ---------------------------------------------------------------------------
-- 2. Merchant floor and own-account transfers.
-- A merchant text reduced for comparison: no "PENDING -" prefix, no payment
-- processor prefix ("SQ *", "SMP*", "PAYPAL *"), lower case, letters and digits.
create or replace function money.merchant_norm(p_text text) returns text
language sql immutable
set search_path = ''
as $$
  select nullif(trim(regexp_replace(
           regexp_replace(
             regexp_replace(lower(p_text), '^\s*pending\s*[-:]?\s*', ''),
             '^\s*[a-z0-9]{1,8}\s?\*\s*', ''),
           '[^a-z0-9]+', ' ', 'g')), '')
$$;

create or replace function money.merchant_floor(a text, b text) returns boolean
language sql stable
set search_path = ''
as $$
  with w as (
    select split_part(money.merchant_norm(a), ' ', 1) as fa, split_part(money.merchant_norm(b), ' ', 1) as fb
  )
  select case
    when money.merchant_norm(a) is null or money.merchant_norm(b) is null then true
    when w.fa = w.fb then true
    when length(w.fa) >= 4 and length(w.fb) >= 4 and left(w.fa, 4) = left(w.fb, 4) then true
    when money.merchant_score(regexp_replace(a, '(?i)^\s*pending\s*[-:]?\s*', ''), regexp_replace(b, '(?i)^\s*pending\s*[-:]?\s*', '')) >= 0.5 then true
    when money.merchant_keyword(a) is not null and money.merchant_keyword(a) = money.merchant_keyword(b) then true
    else false end
    from w
$$;

-- A payee that reads as a move to or from one of his own accounts: an OSKO,
-- PayID or transfer word, and his name or one of his account titles.
create or replace function money.is_own_transfer_payee(p_text text) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(
    p_text ~* '\m(osko|payid|pay id|transfer|xfer|tfr|trf|internal|fast payment|npp)\M'
    and (p_text ~* '\m(d|david)\.?\s+([a-z]+\s+)?nguyen\M'
         or p_text ~* '\mnguyen\s*,?\s*(d|david)\M'
         or exists (select 1 from money.account_alias a where position(lower(a.title) in lower(p_text)) > 0)),
    false)
$$;

-- ---------------------------------------------------------------------------
-- 3. The parser. The merchant runs from the "at" (or "to", "from") after the
-- amount to the card or account tail: "on/with/from/for/at/to your|my|card|
-- account", "ending", "using", "via", "on <date>", a sentence end, a comma.
-- Words such as "at the" or "to the" inside a name are part of it.
create or replace function money.parse_alert(p_app text, p_text text) returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  c_fig       constant text := '(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:[.,]\d{1,2})?)';
  c_money     constant text := '(?:\$|AUD\s?|A\$)\s?';
  c_verb      constant text := '(?:spent|spend|purchase|payment|paid|charged|charge|transaction|debit|debited|withdrawal|withdrew|received|credited|refund|refunded|deposit|deposited)';
  v_amt_text  text;
  v_amount    numeric;
  v_figures   integer;
  v_by_verb   boolean := false;
  v_after     text;
  v_merchant  text;
  v_card      text;
  v_direction text;
  v_declined  boolean;
  v_conf      text;
begin
  if p_text is null or length(trim(p_text)) = 0 then return null; end if;

  v_amt_text := substring(p_text from '(?i)' || c_verb || '(?:\s+of)?\s*:?\s*(' || c_money || c_fig || ')');
  if v_amt_text is null then
    v_amt_text := substring(p_text from '(?i)(' || c_money || c_fig || ')\s*(?:was\s+|has\s+been\s+)?' || c_verb || '\M');
  end if;
  v_by_verb := v_amt_text is not null;
  if v_amt_text is null then
    v_amt_text := substring(p_text from '(?i)(' || c_money || c_fig || ')\s+at\s');
  end if;
  if v_amt_text is null then
    v_amt_text := substring(p_text from '(?i)(' || c_money || c_fig || '|' || c_fig || '\s?AUD)');
  end if;
  v_amount := money.parse_amount(coalesce(v_amt_text, p_text));
  if v_amount is null then return null; end if;
  v_figures := (select count(*) from regexp_matches(p_text, c_money || '\d', 'gi'));

  v_after := case when v_amt_text is null or position(v_amt_text in p_text) = 0 then p_text
                  else substring(p_text from position(v_amt_text in p_text) + length(v_amt_text)) end;
  v_merchant := substring(v_after from '(?i)\m(?:at|to|from)\s+(.+)$');
  if v_merchant is null then
    v_merchant := substring(p_text from '(?i)\m(?:at|to|from)\s+(.+)$');
  end if;
  if v_merchant is not null then
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:using|via)\s+.*$', '');
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:on|with|from|for|at|to|in)\s+(?:your|my|card|account|acct|the\s+(?:card|account)|a\s+card)\M.*$', '');
    v_merchant := regexp_replace(v_merchant, '(?i)\s+on\s+(?:the\s+)?\d.*$', '');
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:card\s+)?ending\M.*$', '');
    v_merchant := regexp_replace(v_merchant, '(?i)\s+for\s+(?:\$|AUD|A\$|\d).*$', '');
    v_merchant := regexp_replace(v_merchant, '\.(\s.*)?$', '');
    v_merchant := regexp_replace(v_merchant, '[,;\n].*$', '');
    v_merchant := regexp_replace(v_merchant, '\s+-\s+.*$', '');
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:received|approved|declined|successful|completed|processed|was\s+successful)\s*$', '');
    v_merchant := regexp_replace(v_merchant, '^[^[:alnum:]]+|[^[:alnum:])]+$', '', 'g');
    v_merchant := nullif(left(trim(v_merchant), 200), '');
  end if;

  v_card := substring(p_text from '(?i)(?:ending(?:\s+in|\s+with)?\s*|\*{2,}\s*|(?<![a-z])x)(\d{4})(?!\d)');
  v_direction := case when p_text ~* '(received|credited|deposit|refund|paid you|paid into|credit of)' then 'credit' else 'debit' end;
  v_declined := p_text ~* '(declined|not approved|unsuccessful)';
  v_conf := case when v_merchant is not null
                  and (v_by_verb or v_figures <= 1)
                  and p_text ~* '(spent|purchase|paid|payment|transaction|debit|charged|\mat\M|\$)' then 'high' else 'low' end;

  return jsonb_strip_nulls(jsonb_build_object(
    'amount', v_amount, 'merchant', v_merchant, 'card', v_card,
    'direction', v_direction, 'declined', v_declined, 'confidence', v_conf,
    'app', lower(nullif(trim(p_app), ''))));
end
$$;

-- ---------------------------------------------------------------------------
-- 4. Sightings. account_guessed: a tap whose card the phone could not read,
-- put on the default card for display. It is a preference, never a filter.
drop view if exists money.sightings;
create view money.sightings as
  with e as (
    select e.*,
           case when e.kind = 'bank.notified'
                then money.parse_alert(e.payload ->> 'app', coalesce(e.payload ->> 'raw', e.payload ->> 'body', e.payload ->> 'title'))
                when e.kind = 'pay.tapped' and e.payload ? 'raw'
                then money.parse_alert('wallet', e.payload ->> 'raw')
                end as parsed
      from ledger.event e
     where e.kind in ('pay.tapped', 'bank.notified', 'txn.synced')
       and not exists (select 1 from ledger.event s where s.supersedes = e.id)
  ),
  d as (
    select money.account_key((select value from ops.setting where key = 'default_card')) as default_card
  )
  select e.id as event_id,
         e.kind,
         e.source,
         e.occurred_at as at,
         e.received_at,
         case when e.kind = 'txn.synced' and e.payload ->> 'date' ~ '^\d{4}-\d{2}-\d{2}$' then (e.payload ->> 'date')::date else e.day_key end as day_key,
         case when e.kind = 'txn.synced' then money.account_key(e.payload ->> 'account')
              when e.kind = 'bank.notified' then money.account_key(coalesce(e.payload ->> 'app', e.parsed ->> 'card'))
              else coalesce(money.account_key(coalesce(e.payload ->> 'card', e.parsed ->> 'card')), d.default_card) end as account,
         case when e.kind = 'txn.synced' then e.payload ->> 'account'
              when e.kind = 'bank.notified' then coalesce(e.parsed ->> 'card', e.payload ->> 'app')
              else coalesce(e.payload ->> 'card', e.parsed ->> 'card') end as account_raw,
         case when e.kind = 'txn.synced' then money.account_kind(e.payload ->> 'account') end as account_kind,
         case when e.kind = 'txn.synced' then abs((e.payload ->> 'amount')::numeric)
              when e.kind = 'pay.tapped' then coalesce(money.parse_amount(e.payload ->> 'amount'), (e.parsed ->> 'amount')::numeric)
              else (e.parsed ->> 'amount')::numeric end as amount,
         case when e.kind = 'txn.synced' then (e.payload ->> 'amount')::numeric end as signed_amount,
         case when e.kind = 'txn.synced' then nullif(e.payload ->> 'payee', '')
              when e.kind = 'pay.tapped' then coalesce(nullif(e.payload ->> 'merchant', ''), e.parsed ->> 'merchant')
              else e.parsed ->> 'merchant' end as merchant,
         case when e.kind = 'txn.synced' then case when (e.payload ->> 'amount')::numeric < 0 then 'debit' else 'credit' end
              when e.kind = 'pay.tapped' then 'debit'
              else coalesce(e.parsed ->> 'direction', 'debit') end as direction,
         coalesce((e.parsed ->> 'declined')::boolean, false) as declined,
         case when e.kind = 'txn.synced' then coalesce((e.payload ->> 'pending')::boolean, false) end as pending,
         case when e.kind = 'txn.synced' then coalesce((e.payload ->> 'transfer')::boolean, false) else false end as transfer,
         case when e.kind = 'txn.synced' and e.payload ->> 'date' ~ '^\d{4}-\d{2}-\d{2}$' then (e.payload ->> 'date')::date end as feed_date,
         e.payload ->> 'pocketsmith_id' as pocketsmith_id,
         e.payload ->> 'updated_at' as updated_at,
         case when e.kind = 'txn.synced' then nullif(e.payload ->> 'category', '') end as feed_category,
         e.parsed,
         e.tier,
         (e.kind = 'pay.tapped' and money.account_key(coalesce(e.payload ->> 'card', e.parsed ->> 'card')) is null) as account_guessed
    from e, d;
revoke all on money.sightings from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. Purchases rebuilt from sightings. A pure function of the ledger and p_now.
drop function if exists money.txn_all(date, date, timestamptz);
create function money.txn_all(p_from date, p_to date, p_now timestamptz default now())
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
           abs(q.feed_date - p.feed_date) as dd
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
  pp_p as (select distinct on (pending_id) * from pp_cand order by pending_id, exact desc, score desc, dd),
  pp   as (select distinct on (posted_id) * from pp_p order by posted_id, exact desc, score desc, dd),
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
  -- on the same card, or any card when the tap's card was unreadable.
  ta_cand as (
    select a.event_id as alert_id, t.event_id as tap_id, abs(extract(epoch from a.at - t.at)) as dt
      from inst a
      join inst t on t.kind = 'pay.tapped'
     where a.kind = 'bank.notified' and a.direction = 'debit'
       and a.amount is not null and a.amount = t.amount
       and abs(extract(epoch from a.at - t.at)) <= 180
       and (money.same_account(a.account, t.account) or t.account_guessed)
  ),
  ta_alert as (select distinct on (alert_id) * from ta_cand order by alert_id, dt),
  ta_pair  as (select distinct on (tap_id) * from ta_alert order by tap_id, dt),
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
  fg_pair as (select distinct on (gid) * from fg_feed order by gid, exact desc, same_acct desc, score desc, dt),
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

-- Purchases only. Released holds are listed (state released) but are not spending.
create or replace function money.txn(p_from date, p_to date, p_now timestamptz default now())
returns table (
  id uuid, at timestamptz, day_key date, merchant text, amount numeric, card text, account text,
  state text, confirmed boolean, category text, watched text, tier text, sources uuid[]
)
language sql stable
set search_path = ''
as $$
  select id, at, day_key, merchant, amount, card, account, state, confirmed, category, watched, tier, sources
    from money.txn_all(p_from, p_to, p_now)
   where excluded_as is null
     and state in ('seen', 'pending', 'posted', 'reversed', 'refunded', 'released')
$$;

revoke all on all functions in schema money from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. The Money screen. As before, plus: each latest row carries review; the
-- findings list transfer_or_spend (a debit whose equal and opposite leg is a
-- flagged transfer on another account, with no own-account payee: counted as
-- spending until he says otherwise) and released_hold (a pending row the bank
-- never posted: not counted).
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
  t as (
    select x.* from bounds b, money.txn_all(b.month_start - 7, b.today, p_now) x
     where x.excluded_as is null
       and x.state in ('seen', 'pending', 'posted', 'reversed', 'refunded', 'released')
  ),
  counted as (
    select * from t where state in ('seen', 'pending', 'posted')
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
  )
  select case when (select uid from me) is null or (select uid from me) is distinct from (select owner from me) then null else jsonb_build_object(
    'day_key', (select today from bounds),
    'today', (select jsonb_build_object(
                'spent', coalesce(sum(amount), 0),
                'unconfirmed', coalesce(sum(amount) filter (where not confirmed), 0),
                'count', count(*),
                'tier', 'measured')
              from counted, bounds b where day_key = b.today),
    'week', (select jsonb_build_object(
               'spent', coalesce(sum(amount), 0),
               'unconfirmed', coalesce(sum(amount) filter (where not confirmed), 0),
               'count', count(*),
               'tier', 'measured')
             from counted, bounds b where day_key between b.week_start and b.today),
    'month', (select jsonb_build_object(
                'spent', m.spent,
                'unconfirmed', (select coalesce(sum(amount) filter (where not confirmed), 0) from counted where day_key between b.month_start and b.today),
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
    'watched', (select coalesce(jsonb_agg(jsonb_build_object('category', watched, 'month_total', total, 'count', n) order by total desc), '[]'::jsonb)
                from (select watched, sum(amount) as total, count(*) as n
                        from counted, bounds b
                       where watched is not null and day_key between b.month_start and b.today
                       group by watched) w),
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
-- 7. verify:money. Every posted feed row of the last 7 days sits in exactly
-- one transaction; no sighting is in two; every tap or alert older than 5
-- days is matched or reversed; no pending row older than 7 days is still
-- pending. A hold not delivered again for 7 days is released (listed on
-- Money as "released, check") and passes, so a hold the bank lets go clears
-- the check 7 days after its last sighting, not 33 nights later.
create or replace function ops.verify_money(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0        timestamptz := clock_timestamp();
  v_today     date := ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date;
  v_feed_rows integer;
  v_unmapped  integer;
  v_doubled   integer;
  v_old       integer;
  v_unjudged  integer;
  v_unjudged_ids jsonb;
  v_pending   integer;
  v_pending_ids jsonb;
  v_released  integer;
  v_released_ids jsonb;
begin
  if to_regclass('pg_temp._txn') is not null then drop table pg_temp._txn; end if;
  create temp table _txn as
    select * from money.txn_all(v_today - 40, v_today, p_now);

  with posted as (
    select distinct on (pocketsmith_id) event_id
      from money.sightings
     where kind = 'txn.synced' and direction = 'debit' and not pending and not transfer
       and not money.is_transfer_payee(merchant)
       and feed_date between v_today - 7 and v_today
       and received_at <= p_now
     order by pocketsmith_id, updated_at desc nulls last, received_at desc
  )
  select count(*),
         count(*) filter (where (select count(*) from pg_temp._txn t where p.event_id = any (t.sources)) <> 1)
    into v_feed_rows, v_unmapped
    from posted p;

  select count(*) into v_doubled
    from (select unnest(sources) as e from pg_temp._txn) x
   group by e having count(*) > 1;
  v_doubled := coalesce(v_doubled, 0);

  select count(*),
         count(*) filter (where t.state = 'seen'),
         coalesce(jsonb_agg(t.id) filter (where t.state = 'seen'), '[]'::jsonb)
    into v_old, v_unjudged, v_unjudged_ids
    from pg_temp._txn t
   where t.excluded_as is null
     and not t.confirmed
     and t.at < p_now - interval '5 days'
     and t.at >= p_now - interval '30 days';

  select count(*), coalesce(jsonb_agg(t.id), '[]'::jsonb)
    into v_pending, v_pending_ids
    from pg_temp._txn t
    join money.sightings s on s.event_id = t.id
   where t.state = 'pending'
     and s.feed_date < v_today - 7;

  select count(*), coalesce(jsonb_agg(t.id), '[]'::jsonb)
    into v_released, v_released_ids
    from pg_temp._txn t
   where t.state = 'released';

  if v_feed_rows = 0 and v_old = 0 and v_pending = 0 and v_released = 0 then
    return ops.record_check('verify:money', 'DID_NOT_RUN', '{"reason":"no feed rows or old sightings to judge"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:money',
                          case when v_unmapped = 0 and v_doubled = 0 and v_unjudged = 0 and v_pending = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('posted_feed_rows', v_feed_rows, 'not_in_exactly_one_txn', v_unmapped,
                                             'sightings_in_two_txns', v_doubled,
                                             'old_sightings', v_old, 'old_sightings_unjudged', v_unjudged,
                                             'unjudged_ids', v_unjudged_ids,
                                             'pending_over_7_days', v_pending, 'pending_ids', v_pending_ids,
                                             'released_holds', v_released, 'released_ids', v_released_ids), v_t0, p_now);
end
$$;
revoke all on function ops.verify_money(timestamptz) from public, anon, authenticated;
