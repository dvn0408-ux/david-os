-- Money, third fix pass (9 December). Functions are re-created whole from
-- their bodies in 20261209170000_money_fixes2.sql.
--
--   money.merchant_noise   words a bare keyword may carry and still be the
--                          bare name: company and web noise, Australian cities
--                          and states, payment processors, the trade word
--                          ("NEDS MELBOURNE AU", "PAYPAL *NEDS", "NEDS*BET"
--                          are the bookmaker; "NEDS BUTCHER" is not). Rows,
--                          not code.
--   money.merchant_keyword reads the noise table.
--   money.merchant_brand   brand aliases: a tap name and a bank descriptor
--                          that differ for one brand (Macca's, McDonald's,
--                          MCDONALDS; GYG, Guzman y Gomez; Uber Eats, UBER
--                          *EATS; Woolies, Woolworths). Rows, not code.
--   money.merchant_floor   also holds when both texts name the same brand.
--   money.pair_twins       pending rows and their posted twins paired as a
--                          whole: the most pairs, then the least total cost
--                          (exact amount, then merchant likeness, then date
--                          distance), by shortest augmenting paths. A pending
--                          row that took the nearest posted row is re-paired
--                          when that lets another pending row pair too.
--   money.txn_all          pairs twins with pair_twins, not two greedy passes.
--   app.money_summary      a tap or alert with no readable amount is not a
--                          purchase on Money: not in latest, not in any total
--                          or count. It stays on Feeds as unreadable and in
--                          verify:money as unjudged.

-- ---------------------------------------------------------------------------
-- 1. Noise words for bare keywords.
create table if not exists money.merchant_noise (
  word text primary key check (word ~ '^[a-z]+$' and length(word) between 2 and 30),
  kind text not null check (kind in ('company', 'web', 'place', 'processor', 'trade'))
);
alter table money.merchant_noise enable row level security;
revoke all on money.merchant_noise from public, anon, authenticated;
comment on table money.merchant_noise is 'Words dropped before a bare keyword is compared with the whole merchant text: company and web noise, Australian cities and states, payment processors, trade words. Digits are dropped in code.';
insert into money.merchant_noise (word, kind) values
  ('pty', 'company'), ('ltd', 'company'), ('limited', 'company'), ('co', 'company'), ('inc', 'company'),
  ('com', 'web'), ('net', 'web'), ('org', 'web'), ('www', 'web'), ('online', 'web'), ('app', 'web'),
  ('au', 'place'), ('aus', 'place'), ('australia', 'place'),
  ('qld', 'place'), ('nsw', 'place'), ('vic', 'place'), ('sa', 'place'), ('wa', 'place'), ('tas', 'place'), ('nt', 'place'), ('act', 'place'),
  ('brisbane', 'place'), ('melbourne', 'place'), ('sydney', 'place'), ('perth', 'place'), ('adelaide', 'place'),
  ('hobart', 'place'), ('darwin', 'place'), ('canberra', 'place'), ('richmond', 'place'), ('southbank', 'place'),
  ('paypal', 'processor'), ('pp', 'processor'), ('sq', 'processor'), ('square', 'processor'), ('smp', 'processor'),
  ('stripe', 'processor'), ('afterpay', 'processor'), ('zip', 'processor'), ('google', 'processor'), ('apple', 'processor'),
  ('bet', 'trade'), ('bets', 'trade'), ('betting', 'trade'), ('wager', 'trade'), ('wagering', 'trade'), ('sportsbook', 'trade')
on conflict (word) do update set kind = excluded.kind;

-- The map keyword a merchant text matches, longest first. Null when none. A
-- bare keyword must be the whole text once digits and noise words are gone.
create or replace function money.merchant_keyword(p_merchant text) returns text
language sql stable
set search_path = ''
as $$
  with n as (
    select ' ' || trim(regexp_replace(lower(p_merchant), '[^a-z0-9]+', ' ', 'g')) || ' ' as t
  ),
  b as (
    select ' ' || coalesce(string_agg(u.w, ' ' order by u.i), '') || ' ' as t
      from n, unnest(string_to_array(trim(n.t), ' ')) with ordinality as u(w, i)
     where u.w <> '' and u.w !~ '^[0-9]+$'
       and not exists (select 1 from money.merchant_noise x where x.word = u.w)
  )
  select m.pattern
    from money.merchant_map m, n, b
   where p_merchant is not null
     and case when m.bare then b.t = ' ' || m.pattern || ' '
              else position((' ' || m.pattern || case when m.whole_word then ' ' else '' end) in n.t) > 0 end
   order by length(m.pattern) desc, m.pattern
   limit 1
$$;
comment on column money.merchant_map.bare is 'The keyword must be the whole merchant text once digits and the words in money.merchant_noise are dropped. For names that are also common words in other trades.';

-- ---------------------------------------------------------------------------
-- 2. Brand aliases for the merchant floor.
create table if not exists money.merchant_brand (
  phrase text primary key check (phrase ~ '^[a-z0-9]+( [a-z0-9]+)*$' and length(phrase) between 2 and 60),
  brand  text not null check (brand ~ '^[a-z0-9_]{2,40}$'),
  note   text
);
alter table money.merchant_brand enable row level security;
revoke all on money.merchant_brand from public, anon, authenticated;
comment on table money.merchant_brand is 'A phrase that names a brand, matched as whole words in the merchant text (lower case, apostrophes dropped, other marks as spaces). Two texts naming the same brand pass the merchant floor: a tap name and a bank descriptor that differ.';
insert into money.merchant_brand (phrase, brand) values
  ('maccas', 'mcdonalds'), ('mcdonalds', 'mcdonalds'), ('mcdonald', 'mcdonalds'), ('mc donalds', 'mcdonalds'),
  ('gyg', 'guzman_y_gomez'), ('guzman y gomez', 'guzman_y_gomez'), ('guzman', 'guzman_y_gomez'),
  ('uber eats', 'uber_eats'), ('ubereats', 'uber_eats'),
  ('woolies', 'woolworths'), ('woolworths', 'woolworths'), ('woolworth', 'woolworths')
on conflict (phrase) do update set brand = excluded.brand;

-- The brand a merchant text names, longest phrase first. Null when none.
create or replace function money.merchant_brand_of(p_text text) returns text
language sql stable
set search_path = ''
as $$
  with n as (
    select ' ' || trim(regexp_replace(regexp_replace(lower(p_text), '[''`’]', '', 'g'), '[^a-z0-9]+', ' ', 'g')) || ' ' as t
  )
  select b.brand
    from money.merchant_brand b, n
   where p_text is not null
     and position(' ' || b.phrase || ' ' in n.t) > 0
   order by length(b.phrase) desc, b.phrase
   limit 1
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
    when money.merchant_brand_of(a) is not null and money.merchant_brand_of(a) = money.merchant_brand_of(b) then true
    else false end
    from w
$$;

-- ---------------------------------------------------------------------------
-- 3. Pairing pending rows with their posted twins, as a whole.
-- Input: a json array of candidate pairs {p, q, c, po, qo}: pending id, posted
-- id, cost, and the order of each row (date, first seen, id). Output: the
-- pairs of a matching with the most pairs and, among those, the least total
-- cost. Each connected group of candidates is solved alone by successive
-- shortest augmenting paths (Bellman-Ford on the residual graph), so a pending
-- row that took the nearest posted row gives it up when that lets another
-- pending row pair too. Ties break by row order, so the answer is the same on
-- every run. Pure: no table is read.
create or replace function money.pair_twins(p_cand jsonb) returns table (pending_id uuid, posted_id uuid)
language plpgsql immutable
set search_path = ''
as $$
declare
  v_p    uuid[];
  v_q    uuid[];
  ea     int[];
  eb     int[];
  ec     numeric[];
  mp     int[];
  mq     int[];
  dp     numeric[];
  dq     numeric[];
  fromq  int[];
  par    int[];
  v_root int[];
  ord    int[];
  ce     int[];
  cp     int[];
  cq     int[];
  n int; m int; k int; i int; j int; e int; r int; s int; t int; x int; y int;
  best int; jprev int; changed boolean;
begin
  if p_cand is null or jsonb_typeof(p_cand) <> 'array' or jsonb_array_length(p_cand) = 0 then return; end if;

  select array_agg(p order by po, p) into v_p
    from (select distinct (c ->> 'p')::uuid as p, (c ->> 'po')::numeric as po from jsonb_array_elements(p_cand) c) z;
  select array_agg(q order by qo, q) into v_q
    from (select distinct (c ->> 'q')::uuid as q, (c ->> 'qo')::numeric as qo from jsonb_array_elements(p_cand) c) z;
  n := cardinality(v_p); m := cardinality(v_q);

  select array_agg(pi order by pi, cost, qi), array_agg(qi order by pi, cost, qi), array_agg(cost order by pi, cost, qi)
    into ea, eb, ec
    from (select array_position(v_p, (c ->> 'p')::uuid) as pi,
                 array_position(v_q, (c ->> 'q')::uuid) as qi,
                 (c ->> 'c')::numeric as cost
            from jsonb_array_elements(p_cand) c) z;
  k := cardinality(ea);

  -- Connected groups: union-find over pending (1..n) and posted (n+1..n+m).
  par := array(select g from generate_series(1, n + m) g);
  for e in 1 .. k loop
    x := ea[e]; while par[x] <> x loop x := par[x]; end loop;
    y := n + eb[e]; while par[y] <> y loop y := par[y]; end loop;
    if x <> y then par[greatest(x, y)] := least(x, y); x := least(x, y); end if;
    par[ea[e]] := x; par[n + eb[e]] := x;
  end loop;
  v_root := array_fill(0, array[k]);
  for e in 1 .. k loop
    x := ea[e]; while par[x] <> x loop x := par[x]; end loop;
    v_root[e] := x;
  end loop;
  ord := array(select g from generate_series(1, k) g order by v_root[g], g);

  mp := array_fill(0, array[n]); mq := array_fill(0, array[m]);
  dp := array_fill(null::numeric, array[n]); dq := array_fill(null::numeric, array[m]);
  fromq := array_fill(0, array[m]);

  s := 1;
  while s <= k loop
    t := s;
    while t < k and v_root[ord[t + 1]] = v_root[ord[s]] loop t := t + 1; end loop;
    ce := ord[s:t];
    cp := array(select distinct ea[z] from unnest(ce) z);
    cq := array(select distinct eb[z] from unnest(ce) z);

    loop
      foreach i in array cp loop dp[i] := case when mp[i] = 0 then 0 end; end loop;
      foreach j in array cq loop dq[j] := null; fromq[j] := 0; end loop;
      -- Bellman-Ford: forward on an unmatched edge (+cost), back on a matched one (-cost).
      for r in 1 .. cardinality(cp) + cardinality(cq) + 1 loop
        changed := false;
        foreach e in array ce loop
          i := ea[e]; j := eb[e];
          if mp[i] <> j then
            if dp[i] is not null and (dq[j] is null or dp[i] + ec[e] < dq[j]) then
              dq[j] := dp[i] + ec[e]; fromq[j] := i; changed := true;
            end if;
          elsif dq[j] is not null and (dp[i] is null or dq[j] - ec[e] < dp[i]) then
            dp[i] := dq[j] - ec[e]; changed := true;
          end if;
        end loop;
        exit when not changed;
      end loop;
      best := 0;
      foreach j in array cq loop
        if mq[j] = 0 and dq[j] is not null and (best = 0 or dq[j] < dq[best]) then best := j; end if;
      end loop;
      exit when best = 0;
      -- Augment: walk back from the free posted row to a free pending row.
      j := best;
      loop
        i := fromq[j];
        jprev := mp[i];
        mp[i] := j; mq[j] := i;
        exit when jprev = 0;
        j := jprev;
      end loop;
    end loop;
    s := t + 1;
  end loop;

  for i in 1 .. n loop
    if mp[i] > 0 then
      pending_id := v_p[i]; posted_id := v_q[mp[i]];
      return next;
    end if;
  end loop;
end
$$;

-- ---------------------------------------------------------------------------
-- 4. Purchases rebuilt from sightings. A pure function of the ledger and p_now.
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

revoke all on all functions in schema money from public, anon, authenticated;

-- 5. The Money screen. As before, except that a tap or alert with no readable
-- amount is left out: not in latest, not in any total, count or finding. Feeds
-- lists it as unreadable; verify:money still counts it as unjudged.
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
       and x.amount is not null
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
