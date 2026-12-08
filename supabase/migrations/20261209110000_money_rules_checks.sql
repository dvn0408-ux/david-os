-- Money, the rest of the slice-1 rules, and the nightly checks. Brief sections
-- 9.1 (three sightings, one transaction), 11 (rules are rows), 15 (checks).
--
--   ledger.event_kind   pay.tapped and bank.notified carry the phone's raw text;
--                       txn.synced carries the PocketSmith row; expected gaps set
--   ops.device          pocketsmith, the feed's own writer
--   money.*             parse_alert, merchant_map, sightings, txn (pure function)
--   app.money_summary   what the Money screen shows (owner only)
--   nudge.tick          N1, N6 and the canary as they were; N2, N3, N7, N9, N13,
--                       N14 added; quiet hours and the attention budget
--   ops.check_run       the verdict log (also created by the screens migration;
--                       whichever runs first makes it, the other is a no-op)
--   ops.verify_*        seven checks, each PASS, FAIL or DID_NOT_RUN
--   ops.run_checks      runs them all nightly at 3am Brisbane
--   ops.call_function   pg_net POST to an edge function; call_rules wraps it;
--                       pull-pocketsmith every three hours
--
-- Nothing here depends on the screens migration (20261209100000).

-- ---------------------------------------------------------------------------
-- 1. Event kinds. The phone never parses money text; the server does.
update ledger.event_kind
   set payload_schema = jsonb_build_object('type', 'object', 'required', '[]'::jsonb, 'properties', jsonb_build_object(
         'raw',      jsonb_build_object('type', 'string', 'maxLength', 4000),
         'merchant', jsonb_build_object('type', 'string', 'maxLength', 200),
         'amount',   jsonb_build_object('type', jsonb_build_array('number', 'string')),
         'card',     jsonb_build_object('type', 'string', 'maxLength', 100))),
       note = 'Provisional sighting. raw is the Wallet transaction as Shortcuts renders it; merchant, amount and card when the phone can read them'
 where kind = 'pay.tapped';

update ledger.event_kind
   set payload_schema = jsonb_build_object('type', 'object', 'required', '["app"]'::jsonb,
         'anyOf', jsonb_build_array(jsonb_build_object('required', '["raw"]'::jsonb), jsonb_build_object('required', '["body"]'::jsonb)),
         'properties', jsonb_build_object(
         'app',   jsonb_build_object('type', 'string', 'maxLength', 60),
         'raw',   jsonb_build_object('type', 'string', 'maxLength', 4000),
         'title', jsonb_build_object('type', 'string', 'maxLength', 500),
         'body',  jsonb_build_object('type', 'string', 'maxLength', 4000))),
       note = 'Provisional sighting. raw (or body) is the alert''s text, parsed on the server by money.parse_alert'
 where kind = 'bank.notified';

update ledger.event_kind
   set payload_schema = jsonb_build_object('type', 'object', 'required', '["pocketsmith_id","amount","date"]'::jsonb, 'properties', jsonb_build_object(
         'pocketsmith_id', jsonb_build_object('type', jsonb_build_array('integer', 'string')),
         'account',        jsonb_build_object('type', jsonb_build_array('string', 'null'), 'maxLength', 200),
         'amount',         jsonb_build_object('type', 'number'),
         'payee',          jsonb_build_object('type', jsonb_build_array('string', 'null'), 'maxLength', 500),
         'memo',           jsonb_build_object('type', jsonb_build_array('string', 'null'), 'maxLength', 2000),
         'date',           jsonb_build_object('type', 'string', 'pattern', '^\d{4}-\d{2}-\d{2}$'),
         'pending',        jsonb_build_object('type', 'boolean'),
         'transfer',       jsonb_build_object('type', 'boolean'),
         'category',       jsonb_build_object('type', jsonb_build_array('string', 'null'), 'maxLength', 200),
         'updated_at',     jsonb_build_object('type', 'string', 'maxLength', 60))),
       note = 'The settled record. amount keeps PocketSmith''s sign (debits negative). idem is pocketsmith:<id>:<updated_at>, so a row that moves from pending to posted is a new line'
 where kind = 'txn.synced';

-- Longest normal silence per kind. Null means no silence is abnormal.
update ledger.event_kind set expected_gap = null;
update ledger.event_kind set expected_gap = interval '26 hours' where kind in ('charger.connected', 'alarm.stopped', 'heartbeat', 'health.steps');
update ledger.event_kind set expected_gap = interval '3 days'   where kind = 'app.opened';
update ledger.event_kind set expected_gap = interval '48 hours' where kind = 'txn.synced';

-- ---------------------------------------------------------------------------
-- 2. The feed's own writer. Its key is random and discarded; pull-pocketsmith
-- reads the hash by name with the service role and calls ledger.ingest.
insert into ops.device (name, source, key_hash)
select 'pocketsmith', 'pocketsmith', encode(extensions.digest(extensions.gen_random_bytes(32), 'sha256'), 'hex')
 where not exists (select 1 from ops.device where name = 'pocketsmith' and revoked_at is null);

-- ---------------------------------------------------------------------------
-- 3. Money.
create schema if not exists money;
revoke all on schema money from public, anon, authenticated;

-- "$12.30", "1,234.50", "AUD 12.30" to a number. Null when it is not one.
create function money.parse_amount(p_text text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
declare
  v text;
begin
  if p_text is null then return null; end if;
  v := substring(p_text from '(?i)(?:\$|AUD\s?|A\$)\s?(\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)');
  if v is null then
    v := substring(p_text from '(?i)(\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)\s?AUD');
  end if;
  if v is null and p_text ~ '^\s*-?\d[\d,]*(\.\d+)?\s*$' then
    v := regexp_replace(p_text, '[^0-9.]', '', 'g');
  end if;
  if v is null then return null; end if;
  return abs(replace(v, ',', '')::numeric);
exception when others then
  return null;
end
$$;

-- A bank alert as text, read into a sighting. Null when no amount can be found.
--   {amount, merchant, card, direction, declined, confidence}
-- Generic rules: the first dollar amount; the merchant after "at", "to" or
-- "from" up to a period, "on", "with" or the end; credit when the text says
-- received, credited, deposit, refund or paid you. The real wordings of NAB,
-- ubank, CommBank and Up are VERIFY: the fixtures in money.test.sql are
-- plausible, not observed. Unreadable alerts are listed on Feeds.
create function money.parse_alert(p_app text, p_text text) returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  v_amount    numeric;
  v_amt_text  text;
  v_after     text;
  v_merchant  text;
  v_card      text;
  v_direction text;
  v_declined  boolean;
  v_conf      text;
begin
  if p_text is null or length(trim(p_text)) = 0 then return null; end if;
  v_amount := money.parse_amount(p_text);
  if v_amount is null then return null; end if;

  -- The merchant is looked for after the amount first, then anywhere.
  v_amt_text := substring(p_text from '(?i)((?:\$|AUD\s?|A\$)\s?\d[\d,]*(?:\.\d{1,2})?|\d[\d,]*(?:\.\d{1,2})?\s?AUD)');
  v_after := case when v_amt_text is null then p_text
                  else substring(p_text from position(v_amt_text in p_text) + length(v_amt_text)) end;
  v_merchant := substring(v_after from '(?i)\m(?:at|to|from)\s+(.+)$');
  if v_merchant is null then
    v_merchant := substring(p_text from '(?i)\m(?:at|to|from)\s+(.+)$');
  end if;
  if v_merchant is not null then
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:on|with|using|via|for|from|at)\s+.*$', '');
    v_merchant := regexp_replace(v_merchant, '\.(\s.*)?$', '');
    v_merchant := regexp_replace(v_merchant, '[,;\n].*$', '');
    v_merchant := regexp_replace(v_merchant, '\s+-\s+.*$', '');
    v_merchant := regexp_replace(v_merchant, '^[^[:alnum:]]+|[^[:alnum:])]+$', '', 'g');
    v_merchant := nullif(left(trim(v_merchant), 200), '');
  end if;

  v_card := substring(p_text from '(?i)(?:ending(?:\s+in|\s+with)?\s*|\*{2,}\s*|(?<![a-z])x)(\d{4})(?!\d)');
  v_direction := case when p_text ~* '(received|credited|deposit|refund|paid you|paid into|credit of)' then 'credit' else 'debit' end;
  v_declined := p_text ~* '(declined|not approved|unsuccessful)';
  v_conf := case when v_merchant is not null
                  and p_text ~* '(spent|purchase|paid|payment|transaction|debit|charged|\mat\M|\$)' then 'high' else 'low' end;

  return jsonb_strip_nulls(jsonb_build_object(
    'amount', v_amount, 'merchant', v_merchant, 'card', v_card,
    'direction', v_direction, 'declined', v_declined, 'confidence', v_conf,
    'app', lower(nullif(trim(p_app), ''))));
end
$$;

-- Which of his banks a card, app or account text names. Unknown text comes
-- back as itself; money.same_account treats unknown as compatible.
create function money.account_key(p_text text) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when p_text is null or trim(p_text) = '' then null
    when p_text ~* 'nab|national australia' then 'nab'
    when p_text ~* 'ubank|86 ?400' then 'ubank'
    when p_text ~* 'comm(bank|onwealth)|\mcba\M|netbank' then 'commbank'
    when p_text ~* 'westpac' then 'westpac'
    when p_text ~* '\mup\M' then 'up'
    else lower(trim(p_text)) end
$$;

create function money.same_account(a text, b text) returns boolean
language sql immutable
set search_path = ''
as $$
  select a is null or b is null or a = b
      or a not in ('nab', 'ubank', 'commbank', 'westpac', 'up')
      or b not in ('nab', 'ubank', 'commbank', 'westpac', 'up')
$$;

-- Card repayments, moves between his own accounts, BPAY to a card.
create function money.is_transfer_payee(p_text text) returns boolean
language sql immutable
set search_path = ''
as $$
  select coalesce(p_text ~* '(card payment|auto ?pay|bpay|payment.{0,12}thank you|thank you.{0,12}payment|transfer|\mtfr\M|internal|payment received|credit card pay)', false)
$$;

-- How alike two merchant texts are, 0 to 1, by shared words.
create function money.merchant_score(a text, b text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
declare
  wa text[]; wb text[]; n int; shared int;
begin
  if a is null or b is null then return 0; end if;
  wa := array(select w from unnest(regexp_split_to_array(lower(regexp_replace(a, '[^[:alnum:]]+', ' ', 'g')), '\s+')) w
               where w <> '' and w !~ '^\d+$' and w not in ('pty','ltd','au','aus','australia','card','purchase','the','and','of'));
  wb := array(select w from unnest(regexp_split_to_array(lower(regexp_replace(b, '[^[:alnum:]]+', ' ', 'g')), '\s+')) w
               where w <> '' and w !~ '^\d+$' and w not in ('pty','ltd','au','aus','australia','card','purchase','the','and','of'));
  if cardinality(wa) = 0 or cardinality(wb) = 0 then return 0; end if;
  n := greatest(cardinality(wa), cardinality(wb));
  shared := (select count(*) from unnest(wa) w where w = any (wb));
  if shared = 0 and (wa[1] = wb[1] or left(wa[1], 4) = left(wb[1], 4)) then return 0.5; end if;
  return round(shared::numeric / n, 2);
end
$$;

-- The merchant map: keyword, category, whether the category is watched.
-- Seeded with keyword lists; the feed's first 90 days teach it more.
create table money.merchant_map (
  pattern   text primary key check (pattern = lower(pattern) and length(pattern) between 2 and 60),
  category  text not null check (category ~ '^[a-z_]{2,40}$'),
  note      text
);
alter table money.merchant_map enable row level security;
comment on table money.merchant_map is 'Lower-case substring of a merchant text to its category. Watched categories: tobacco_vaping, alcohol, takeaway, games, betting, shopping.';

insert into money.merchant_map (pattern, category) values
  ('tobacco', 'tobacco_vaping'), ('vape', 'tobacco_vaping'), ('vapour', 'tobacco_vaping'), ('vapor', 'tobacco_vaping'),
  ('smoke', 'tobacco_vaping'), ('cigar', 'tobacco_vaping'), ('tsg ', 'tobacco_vaping'), ('freechoice', 'tobacco_vaping'),
  ('cignall', 'tobacco_vaping'), ('iqos', 'tobacco_vaping'), ('e-cig', 'tobacco_vaping'), ('ecig', 'tobacco_vaping'), ('tobacconist', 'tobacco_vaping'),
  ('bws', 'alcohol'), ('dan murphy', 'alcohol'), ('liquorland', 'alcohol'), ('liquor', 'alcohol'), ('bottle-o', 'alcohol'),
  ('bottleshop', 'alcohol'), ('cellarbrations', 'alcohol'), ('thirsty camel', 'alcohol'), ('vintage cellars', 'alcohol'), ('first choice liq', 'alcohol'),
  ('uber eats', 'takeaway'), ('ubereats', 'takeaway'), ('uber *eats', 'takeaway'), ('doordash', 'takeaway'), ('menulog', 'takeaway'), ('deliveroo', 'takeaway'),
  ('mcdonald', 'takeaway'), ('maccas', 'takeaway'), ('kfc', 'takeaway'), ('hungry jack', 'takeaway'), ('guzman', 'takeaway'),
  ('domino', 'takeaway'), ('subway', 'takeaway'), ('red rooster', 'takeaway'), ('oporto', 'takeaway'), ('grill''d', 'takeaway'),
  ('nando', 'takeaway'), ('zambrero', 'takeaway'), ('pizza', 'takeaway'), ('kebab', 'takeaway'), ('sushi', 'takeaway'), ('noodle', 'takeaway'),
  ('playstation', 'games'), ('sony interactive', 'games'), ('steam', 'games'), ('nintendo', 'games'), ('xbox', 'games'),
  ('eb games', 'games'), ('epic games', 'games'), ('riot games', 'games'),
  ('sportsbet', 'betting'), ('ladbrokes', 'betting'), ('tabcorp', 'betting'), ('tab ', 'betting'), ('bet365', 'betting'),
  ('pointsbet', 'betting'), ('neds', 'betting'), ('betfair', 'betting'), ('lotto', 'betting'), ('lottery', 'betting'),
  ('tatts', 'betting'), ('keno', 'betting'), ('unibet', 'betting'), ('dabble', 'betting'),
  ('amazon', 'shopping'), ('ebay', 'shopping'), ('jb hi-fi', 'shopping'), ('jb hifi', 'shopping'), ('kmart', 'shopping'),
  ('target', 'shopping'), ('big w', 'shopping'), ('myer', 'shopping'), ('david jones', 'shopping'), ('apple store', 'shopping'),
  ('the iconic', 'shopping'), ('asos', 'shopping'), ('culture kings', 'shopping'), ('rebel', 'shopping'), ('nike', 'shopping'),
  ('adidas', 'shopping'), ('temu', 'shopping'), ('shein', 'shopping'), ('kogan', 'shopping'), ('officeworks', 'shopping'),
  ('bp ', 'fuel'), ('shell', 'fuel'), ('caltex', 'fuel'), ('ampol', 'fuel'), ('7-eleven', 'fuel'), ('7 eleven', 'fuel'),
  ('puma energy', 'fuel'), ('united petroleum', 'fuel'), ('mobil', 'fuel'), ('coles express', 'fuel'),
  ('woolworths', 'groceries'), ('coles', 'groceries'), ('aldi', 'groceries'), ('iga ', 'groceries'),
  ('cafe', 'eating_out'), ('coffee', 'eating_out'), ('espresso', 'eating_out'), ('starbucks', 'eating_out'), ('gloria jean', 'eating_out'),
  ('restaurant', 'eating_out'), ('bistro', 'eating_out'), ('thai', 'eating_out'), ('indian', 'eating_out'), ('dining', 'eating_out'),
  ('hotel', 'travel'), ('motel', 'travel'), ('airbnb', 'travel'), ('hilton', 'travel'), ('marriott', 'travel'), ('accor', 'travel'),
  ('ibis', 'travel'), ('mantra', 'travel'), ('meriton', 'travel'), ('qantas', 'travel'), ('virgin australia', 'travel'), ('jetstar', 'travel'),
  ('goodlife', 'health'), ('chemist', 'health'), ('pharmacy', 'health'), ('priceline', 'health'),
  ('netflix', 'subscriptions'), ('spotify', 'subscriptions'), ('apple.com/bill', 'subscriptions'), ('paramount', 'subscriptions'),
  ('github', 'subscriptions'), ('supabase', 'subscriptions'), ('anthropic', 'subscriptions'), ('claude.ai', 'subscriptions'),
  ('vodafone', 'subscriptions'), ('disney', 'subscriptions'), ('vercel', 'subscriptions'), ('pocketsmith', 'subscriptions'),
  ('uber', 'transport'), ('didi', 'transport'), ('translink', 'transport'), ('go card', 'transport'), ('linkt', 'transport'), ('parking', 'transport');

create function money.watched_categories() returns text[]
language sql immutable
set search_path = ''
as $$ select array['tobacco_vaping', 'alcohol', 'takeaway', 'games', 'betting', 'shopping'] $$;

-- The category the merchant map gives a merchant text, longest keyword first. Null when none.
create function money.category_of(p_merchant text) returns text
language sql stable
set search_path = ''
as $$
  select m.category
    from money.merchant_map m
   where p_merchant is not null and position(m.pattern in lower(p_merchant)) > 0
   order by length(m.pattern) desc
   limit 1
$$;

-- Restaurants, fuel and hotels may settle for a different amount (tips, pre-authorisations).
create function money.settles_variably(p_feed_category text, p_merchant_a text, p_merchant_b text) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(p_feed_category ~* '(restaurant|dining|eating|cafe|takeaway|food|fuel|petrol|hotel|accommodation|travel)', false)
      or coalesce(money.category_of(p_merchant_a), '') in ('eating_out', 'takeaway', 'fuel', 'travel')
      or coalesce(money.category_of(p_merchant_b), '') in ('eating_out', 'takeaway', 'fuel', 'travel')
$$;

-- Every money event as one sighting. Superseded lines are left out. Feed rows
-- carry their own date as the day (a purchase is spending on the day it is
-- made); taps and alerts use the event's day key.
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
  )
  select e.id as event_id,
         e.kind,
         e.source,
         case when e.kind = 'txn.synced' and e.payload ->> 'date' ~ '^\d{4}-\d{2}-\d{2}$'
              then ((e.payload ->> 'date') || 'T12:00:00+10:00')::timestamptz
              else e.occurred_at end as at,
         e.received_at,
         case when e.kind = 'txn.synced' and e.payload ->> 'date' ~ '^\d{4}-\d{2}-\d{2}$' then (e.payload ->> 'date')::date else e.day_key end as day_key,
         case when e.kind = 'txn.synced' then money.account_key(e.payload ->> 'account')
              when e.kind = 'bank.notified' then money.account_key(coalesce(e.payload ->> 'app', e.parsed ->> 'card'))
              else money.account_key(coalesce(e.payload ->> 'card', e.parsed ->> 'card')) end as account,
         case when e.kind = 'txn.synced' then e.payload ->> 'account'
              when e.kind = 'bank.notified' then coalesce(e.parsed ->> 'card', e.payload ->> 'app')
              else coalesce(e.payload ->> 'card', e.parsed ->> 'card') end as account_raw,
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
         e.tier
    from e;

-- Purchases rebuilt from sightings. A pure function of the ledger: the same
-- events and clock give the same rows. txn_all keeps every feed row with the
-- reason it was excluded (transfer, repayment, credit, refund), for the
-- money check; txn is the purchases only.
create function money.txn_all(p_from date, p_to date, p_now timestamptz default now())
returns table (
  id uuid, at timestamptz, day_key date, merchant text, amount numeric, card text, account text,
  state text, confirmed boolean, category text, watched text, tier text, sources uuid[],
  excluded_as text, feed_id uuid
)
language sql stable
set search_path = ''
as $$
  with s as (
    select * from money.sightings
     where day_key between p_from - 6 and p_to + 6
       and at <= p_now
  ),
  -- The latest version of each feed row: pending then posted share a PocketSmith id.
  feed as (
    select distinct on (pocketsmith_id) *
      from s where kind = 'txn.synced'
     order by pocketsmith_id, updated_at desc nulls last, received_at desc
  ),
  inst as (
    select * from s where kind in ('pay.tapped', 'bank.notified')
  ),
  -- A tap and an alert on the same card within 3 minutes for the same amount are one purchase.
  ta_cand as (
    select a.event_id as alert_id, t.event_id as tap_id, abs(extract(epoch from a.at - t.at)) as dt
      from inst a
      join inst t on t.kind = 'pay.tapped'
     where a.kind = 'bank.notified' and a.direction = 'debit'
       and a.amount is not null and a.amount = t.amount
       and abs(extract(epoch from a.at - t.at)) <= 180
       and money.same_account(a.account, t.account)
  ),
  ta_alert as (select distinct on (alert_id) * from ta_cand order by alert_id, dt),
  ta_pair  as (select distinct on (tap_id) * from ta_alert order by tap_id, dt),
  inst_g as (
    select i.*, case when i.kind = 'bank.notified' then coalesce(p.tap_id, i.event_id) else i.event_id end as gid
      from inst i left join ta_pair p on p.alert_id = i.event_id
  ),
  -- One row per instant purchase. The alert's values beat the tap's.
  g as (
    select gid,
           min(at) as at,
           min(day_key) as day_key,
           coalesce(max(amount) filter (where kind = 'bank.notified'), max(amount) filter (where kind = 'pay.tapped')) as amount,
           coalesce(max(merchant) filter (where kind = 'bank.notified'), max(merchant) filter (where kind = 'pay.tapped')) as merchant,
           coalesce(max(account) filter (where kind = 'bank.notified'), max(account) filter (where kind = 'pay.tapped')) as account,
           coalesce(max(account_raw) filter (where kind = 'bank.notified'), max(account_raw) filter (where kind = 'pay.tapped')) as account_raw,
           bool_or(declined) as declined,
           bool_and(direction = 'credit') as credit,
           array_agg(event_id order by at) as sources
      from inst_g
     group by gid
  ),
  -- Transfers and repayments are never spending; credits are not purchases.
  feed_x as (
    select f.*,
           case when f.transfer then 'transfer'
                when money.is_transfer_payee(f.merchant) then 'repayment'
                when exists (select 1 from feed o
                              where o.event_id <> f.event_id
                                and o.account is distinct from f.account
                                and o.signed_amount = -f.signed_amount
                                and abs(o.feed_date - f.feed_date) <= 3) then 'transfer'
                when f.direction = 'credit' then 'credit'
                end as excluded_as
      from feed f
  ),
  -- A feed row matches an earlier sighting on the same account: equal amount
  -- (or within 20 % where the trade settles variably), dated one day before to
  -- four days after, closest merchant text, then nearest time.
  fg_cand as (
    select f.event_id as feed_id, g.gid,
           (f.amount = g.amount) as exact,
           money.merchant_score(f.merchant, g.merchant) as score,
           abs(extract(epoch from f.at - g.at)) as dt
      from feed_x f
      join g on g.amount is not null and not g.declined and not g.credit
     where f.excluded_as is null and f.direction = 'debit'
       and money.same_account(f.account, g.account)
       and g.day_key between f.feed_date - 4 and f.feed_date + 1
       and (f.amount = g.amount
            or (money.settles_variably(f.feed_category, f.merchant, g.merchant)
                and abs(f.amount - g.amount) <= 0.2 * g.amount))
  ),
  fg_feed as (select distinct on (feed_id) * from fg_cand order by feed_id, exact desc, score desc, dt),
  fg_pair as (select distinct on (gid) * from fg_feed order by gid, exact desc, score desc, dt),
  -- A credit on the same account for the same amount within 30 days is a refund of the debit.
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
           coalesce(f.account_raw, g.account_raw) as card,
           coalesce(f.account, g.account) as account,
           case when f.excluded_as is not null then 'excluded'
                when r.debit_id is not null then 'refunded'
                when f.pending then 'pending'
                else 'posted' end as state,
           true as confirmed,
           f.feed_category as feed_category,
           coalesce(f.merchant, g.merchant) as cat_text,
           array_remove(array[f.event_id] || coalesce(g.sources, '{}'::uuid[]), null) as sources,
           f.excluded_as,
           f.event_id as feed_id
      from feed_x f
      left join fg_pair p on p.feed_id = f.event_id
      left join g on g.gid = p.gid
      left join refund r on r.debit_id = f.event_id
  ),
  rows_inst as (
    select g.gid as id, g.at, g.day_key, g.merchant, g.amount, g.account_raw as card, g.account,
           case when g.declined then 'reversed'
                when g.credit then 'excluded'
                when g.amount is not null and g.at < p_now - interval '5 days' then 'reversed'
                else 'seen' end as state,
           false as confirmed,
           null::text as feed_category,
           g.merchant as cat_text,
           g.sources,
           case when g.credit then 'credit' end as excluded_as,
           null::uuid as feed_id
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
         coalesce(a.feed_category, money.category_of(a.cat_text), 'uncategorised') as category,
         case when money.category_of(a.cat_text) = any (money.watched_categories()) then money.category_of(a.cat_text) end as watched,
         'measured'::text as tier,
         a.sources,
         case when a.id in (select credit_id from refund_credits) then 'refund' else a.excluded_as end as excluded_as,
         a.feed_id
    from all_rows a
   where a.day_key between p_from and p_to
   order by a.at desc
$$;

create function money.txn(p_from date, p_to date, p_now timestamptz default now())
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
     and state in ('seen', 'pending', 'posted', 'reversed', 'refunded')
$$;

revoke all on all functions in schema money from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. The Money screen. Owner only; null for anyone else.
create function app.money_summary(p_now timestamptz default now()) returns jsonb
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
    select x.* from bounds b, money.txn(b.month_start - 7, b.today, p_now) x
  ),
  counted as (
    select * from t where state in ('seen', 'pending', 'posted')
  ),
  lim as (
    select value::numeric as month_limit from ops.setting where key = 'money_month_limit' and value ~ '^\d+(\.\d+)?$'
  ),
  month_spent as (
    select coalesce(sum(amount), 0) as spent from counted, bounds b where day_key between b.month_start and b.today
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
                 'tier', tier, 'sources', to_jsonb(sources)) order by at desc), '[]'::jsonb)
               from (select * from t order by at desc limit 30) l),
    'watched', (select coalesce(jsonb_agg(jsonb_build_object('category', watched, 'month_total', total, 'count', n) order by total desc), '[]'::jsonb)
                from (select watched, sum(amount) as total, count(*) as n
                        from counted, bounds b
                       where watched is not null and day_key between b.month_start and b.today
                       group by watched) w),
    'feeds', jsonb_build_array(
               jsonb_build_object('source', 'taps', 'as_at', (select max(received_at) from ledger.event where kind = 'pay.tapped')),
               jsonb_build_object('source', 'alerts', 'as_at', (select max(received_at) from ledger.event where kind = 'bank.notified')),
               jsonb_build_object('source', 'pocketsmith', 'as_at', coalesce(
                 (select value::timestamptz from ops.setting where key = 'pocketsmith_last_pull'),
                 (select max(received_at) from ledger.event where kind = 'txn.synced')))),
    'nab', jsonb_build_object('available_credit', null, 'tier', 'unmeasured')
  ) end
$$;
revoke all on function app.money_summary(timestamptz) from public, anon;
grant execute on function app.money_summary(timestamptz) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Rules as rows: the rest of slice 1.
insert into nudge.rule (key, title, body, url, enabled, exempt_quiet, acted_on_if, note) values
  ('N2', 'Phone off the dock', 'Phone is off the dock. Dock it.', '/',
   true, true, 'Charger connects within 10 minutes',
   'A pick-up between 11pm and 5am after the night''s dock, still off the charger 10 minutes later. Once a night. The body carries the time.'),
  ('N3', 'No wake logged', '7:45 and no wake logged. Minimum version: up, water, top 3.', '/',
   true, false, 'Alarm stopped or morning check-in within 30 minutes',
   'At 7:45am when no alarm has been stopped since 5am.'),
  ('N7', 'Instagram and TikTok', '45 of 60 minutes used.', '/',
   true, false, 'No further session over 5 minutes that day',
   'When Instagram plus TikTok reach 45 minutes today, and again at 60. Sessions pair opens with closes; an open with no close is capped at 20 minutes.'),
  ('N9', 'A watched purchase', 'A vaping purchase just landed. If that was a slip, log it. One slip is data.', '/clean?slip=1',
   true, true, 'A slip or a clean mark within 2 hours',
   'A tap or bank alert whose merchant is on the tobacco and vaping list, within 10 minutes. Exempt from quiet hours and the budget.'),
  ('N13', 'Evening check-in', 'Evening check-in: one tap for clean, 30 seconds of talk.', '/clean',
   true, false, 'Evening check-in or clean mark that night',
   'At 9pm, unless the evening check-in is already done.'),
  ('N14', 'A feed is silent', 'No events for longer than expected. Check the automation.', '/setup',
   true, false, 'The kind reports again',
   'A kind with an expected gap that has reported before and is silent longer than its gap. One per kind per day. The body names the kind and the hours.')
on conflict (key) do nothing;

-- Instagram and TikTok sessions for a day up to a clock. An open pairs with
-- the next close of the same app; an open with no close is capped at 20
-- minutes and flagged. A close with no open is ignored.
create function nudge.app_sessions(p_day date, p_until timestamptz)
returns table (app text, started_at timestamptz, ended_at timestamptz, minutes numeric, flagged boolean)
language sql stable
set search_path = ''
as $$
  with opens as (
    select o.id, o.payload ->> 'app' as app, o.occurred_at
      from ledger.event o
     where o.kind = 'app.opened' and o.day_key = p_day and o.occurred_at <= p_until
       and lower(o.payload ->> 'app') in ('instagram', 'tiktok')
  ),
  paired as (
    select o.app, o.occurred_at as started_at,
           (select min(c.occurred_at) from ledger.event c
             where c.kind = 'app.closed' and lower(c.payload ->> 'app') = lower(o.app)
               and c.occurred_at > o.occurred_at and c.occurred_at <= p_until) as closed_at,
           (select min(n.occurred_at) from opens n
             where lower(n.app) = lower(o.app) and n.occurred_at > o.occurred_at) as next_open_at
      from opens o
  )
  select lower(app),
         started_at,
         ended_at,
         round(extract(epoch from ended_at - started_at) / 60, 1) as minutes,
         (closed_at is null and next_open_at is null) as flagged
    from (select *, coalesce(least(closed_at, next_open_at), least(p_until, started_at + interval '20 minutes')) as ended_at
            from paired) x
$$;
revoke all on function nudge.app_sessions(date, timestamptz) from public, anon, authenticated;

-- The tick. N1, N6 and the canary are unchanged. Quiet hours run 22:45 to
-- 07:30; N1, N2, N6 and N9 may fire inside them. The attention budget is 8
-- sends a day, not counting N2, N6 and N9; N14 leaves two for N1.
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

  -- N13: 9pm, unless the evening check-in is already in.
  select * into v_rule from nudge.rule where key = 'N13';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > 0
     and v_time >= time '21:00' and v_time < time '21:05'
     and not exists (select 1 from ledger.event c
                      where c.kind = 'checkin.evening' and c.day_key = v_day and c.occurred_at <= p_now) then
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

  -- N14: a kind that has reported before and is silent longer than its gap.
  -- One per kind per day. Leaves two sends in the budget for N1.
  select * into v_rule from nudge.rule where key = 'N14';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) then
    for v_kind in
      select k.kind, k.expected_gap, max(e.occurred_at) as last_at
        from ledger.event_kind k
        join ledger.event e on e.kind = k.kind and e.occurred_at <= p_now
       where k.expected_gap is not null
       group by k.kind, k.expected_gap
      having p_now - max(e.occurred_at) > k.expected_gap
       order by k.kind
    loop
      exit when v_budget <= 2;
      insert into nudge.sent (rule_key, title, body, url, subscription_id, slot, sent_at)
      select 'N14', v_rule.title,
             format('No %s for %s hours. %s',
                    case v_kind.kind when 'charger.connected' then 'charger events'
                                     when 'alarm.stopped' then 'alarm events'
                                     when 'heartbeat' then 'heartbeat'
                                     when 'health.steps' then 'step counts'
                                     when 'app.opened' then 'app events'
                                     when 'txn.synced' then 'bank feed rows'
                                     else v_kind.kind || ' events' end,
                    floor(extract(epoch from p_now - v_kind.last_at) / 3600)::int,
                    case v_kind.kind when 'txn.synced' then 'Check PocketSmith.' else 'Check the automation.' end),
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

  -- N14: the kind reported again.
  update nudge.sent n
     set acted_at = (select min(e.occurred_at) from ledger.event e
                      where e.kind = split_part(n.slot, ' ', 2) and e.occurred_at > n.sent_at and e.occurred_at <= p_now)
   where n.rule_key = 'N14' and n.acted_at is null
     and exists (select 1 from ledger.event e
                  where e.kind = split_part(n.slot, ' ', 2) and e.occurred_at > n.sent_at and e.occurred_at <= p_now);
  get diagnostics v_n = row_count;
  v_acted := v_acted + v_n;

  -- Alerts not sent within 20 minutes of being queued are retired, never sent late.
  update nudge.sent
     set attempted_at = p_now, delivered = false
   where attempted_at is null and sent_at <= p_now - interval '20 minutes';

  insert into ops.setting (key, value) values ('rules_last_tick', p_now::text)
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return jsonb_build_object('at', p_now, 'local', v_local, 'quiet', v_quiet, 'queued', v_queued, 'acted', v_acted,
                            'owner_set', v_owner is not null, 'budget_left', v_budget);
end
$$;
revoke all on function nudge.tick(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. Checks. Three verdicts; DID_NOT_RUN when there is nothing to judge.
create table if not exists ops.check_run (
  id          uuid primary key default gen_random_uuid(),
  check_key   text not null,
  ran_at      timestamptz not null default now(),
  verdict     text not null check (verdict in ('PASS', 'FAIL', 'DID_NOT_RUN')),
  detail      jsonb not null default '{}',
  duration_ms integer
);
create index if not exists check_run_key_time_idx on ops.check_run (check_key, ran_at desc);
alter table ops.check_run enable row level security;
revoke all on ops.check_run from public, anon, authenticated;

create function ops.record_check(p_key text, p_verdict text, p_detail jsonb, p_started timestamptz, p_now timestamptz default now())
returns jsonb
language plpgsql volatile
set search_path = ''
as $$
begin
  insert into ops.check_run (check_key, ran_at, verdict, detail, duration_ms)
  values (p_key, p_now, p_verdict, coalesce(p_detail, '{}'::jsonb),
          greatest(0, (extract(epoch from clock_timestamp() - p_started) * 1000)::int));
  return jsonb_build_object('check', p_key, 'verdict', p_verdict, 'detail', coalesce(p_detail, '{}'::jsonb));
end
$$;

-- verify:feeds. Every kind with an expected gap that has ever reported did so within its gap.
create function ops.verify_feeds(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0    timestamptz := clock_timestamp();
  v_stale jsonb;
  v_seen  integer;
begin
  select count(*), coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'last_seen_at', last_at, 'expected_gap', gap::text)
                                      order by kind) filter (where p_now - last_at > gap), '[]'::jsonb)
    into v_seen, v_stale
    from (select k.kind, k.expected_gap as gap, max(e.occurred_at) as last_at
            from ledger.event_kind k
            join ledger.event e on e.kind = k.kind and e.occurred_at <= p_now
           where k.expected_gap is not null
           group by k.kind, k.expected_gap) f;
  if v_seen = 0 then
    return ops.record_check('verify:feeds', 'DID_NOT_RUN', '{"reason":"no feed has reported yet"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:feeds', case when jsonb_array_length(v_stale) = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('feeds', v_seen, 'stale', v_stale), v_t0, p_now);
end
$$;

-- verify:idempotency. Replaying yesterday's raw bodies adds no lines. The
-- replay runs inside a block that is always rolled back.
create function ops.verify_idempotency(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0       timestamptz := clock_timestamp();
  v_day      date := ((p_now at time zone 'Australia/Brisbane') - interval '4 hours')::date - 1;
  v_from     timestamptz := ((v_day)::timestamp + time '04:00') at time zone 'Australia/Brisbane';
  v_to       timestamptz := ((v_day + 1)::timestamp + time '04:00') at time zone 'Australia/Brisbane';
  v_bodies   integer := 0;
  v_added    integer := 0;
  v_r        record;
begin
  select count(*) into v_bodies
    from ledger.raw_ingest r
    join ops.device d on d.id = r.device_id and d.revoked_at is null
   where r.received_at >= v_from and r.received_at < v_to
     and r.body ? 'events';
  if v_bodies = 0 then
    return ops.record_check('verify:idempotency', 'DID_NOT_RUN', jsonb_build_object('reason', 'no raw bodies yesterday', 'day', v_day), v_t0, p_now);
  end if;
  begin
    for v_r in
      select r.body, d.key_hash, r.received_at
        from ledger.raw_ingest r
        join ops.device d on d.id = r.device_id and d.revoked_at is null
       where r.received_at >= v_from and r.received_at < v_to
         and r.body ? 'events'
       order by r.id
    loop
      v_added := v_added + coalesce((ledger.ingest(v_r.key_hash, v_r.body, v_r.received_at) ->> 'accepted')::int, 0);
    end loop;
    raise exception using errcode = 'P0002', message = 'replay rolled back';
  exception when sqlstate 'P0002' then
    null;
  end;
  return ops.record_check('verify:idempotency', case when v_added = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('day', v_day, 'bodies', v_bodies, 'lines_added_on_replay', v_added), v_t0, p_now);
end
$$;

-- verify:clock. No future-stamped lines in the last day; every day key obeys the 4am rule.
create function ops.verify_clock(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0     timestamptz := clock_timestamp();
  v_total  integer;
  v_future integer;
  v_wrong  integer;
begin
  select count(*),
         count(*) filter (where integrity = 'future_stamped'),
         count(*) filter (where day_key <> ((occurred_at at time zone 'UTC') + utc_offset - interval '4 hours')::date)
    into v_total, v_future, v_wrong
    from ledger.event
   where received_at > p_now - interval '1 day' and received_at <= p_now;
  if v_total = 0 then
    return ops.record_check('verify:clock', 'DID_NOT_RUN', '{"reason":"no events in the last day"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:clock', case when v_future = 0 and v_wrong = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('events', v_total, 'future_stamped', v_future, 'day_key_mismatch', v_wrong), v_t0, p_now);
end
$$;

-- verify:push. When any rule fired in the last 26 hours, at least one alert was delivered.
create function ops.verify_push(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0        timestamptz := clock_timestamp();
  v_fired     integer;
  v_delivered integer;
begin
  select count(*), count(*) filter (where delivered)
    into v_fired, v_delivered
    from nudge.sent
   where sent_at > p_now - interval '26 hours' and sent_at <= p_now;
  if v_fired = 0 then
    return ops.record_check('verify:push', 'DID_NOT_RUN', '{"reason":"no rule fired in the last 26 hours"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:push', case when v_delivered > 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('fired', v_fired, 'delivered', v_delivered), v_t0, p_now);
end
$$;

-- What the server can prove about the phone right now, step by step. The
-- same evidence rules as the Setup screen's, kept here so the check does not
-- depend on the screens migration.
create function ops.setup_evidence(p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with seen as (
    select kind, source, max(occurred_at) as last_at from ledger.event where occurred_at <= p_now group by kind, source
  )
  select jsonb_build_object(
    'phone_key',  exists (select 1 from ops.device where name = 'iphone-17-pro' and revoked_at is null),
    'alerts',     exists (select 1 from ops.push_subscription where revoked_at is null),
    'heartbeat',  exists (select 1 from seen where kind = 'heartbeat' and source = 'iphone' and last_at > p_now - interval '24 hours'),
    'ping',       exists (select 1 from seen where source = 'iphone' and last_at > p_now - interval '24 hours'),
    'craving',    exists (select 1 from seen where kind = 'craving.logged' and source = 'iphone'),
    'n6_acted',   exists (select 1 from nudge.sent where rule_key = 'N6' and acted_at is not null),
    'charger',    exists (select 1 from seen where kind = 'charger.connected' and last_at > p_now - interval '48 hours')
              and exists (select 1 from seen where kind = 'charger.disconnected' and last_at > p_now - interval '48 hours'),
    'wake',       exists (select 1 from seen where kind = 'alarm.stopped' and last_at > p_now - interval '48 hours'),
    'apps',       exists (select 1 from ledger.event where kind = 'app.opened' and lower(payload ->> 'app') = 'instagram' and occurred_at > p_now - interval '7 days' and occurred_at <= p_now)
              and exists (select 1 from ledger.event where kind = 'app.opened' and lower(payload ->> 'app') = 'tiktok' and occurred_at > p_now - interval '7 days' and occurred_at <= p_now),
    'tap',        exists (select 1 from seen where kind = 'pay.tapped' and last_at > p_now - interval '7 days'),
    'bank',       exists (select 1 from seen where kind = 'bank.notified' and last_at > p_now - interval '7 days'),
    'note',       exists (select 1 from seen where kind = 'note.captured' and source = 'iphone'),
    'water',      exists (select 1 from seen where kind = 'water.logged' and source = 'iphone'),
    'morning',    exists (select 1 from seen where kind = 'checkin.morning' and source = 'iphone'),
    'evening',    exists (select 1 from seen where kind = 'checkin.evening' and source = 'iphone'),
    'steps',      exists (select 1 from seen where kind = 'health.steps'),
    'pocketsmith', exists (select 1 from seen where kind = 'txn.synced' and last_at > p_now - interval '48 hours'),
    'tick',       coalesce((select value::timestamptz > p_now - interval '3 minutes' from ops.setting where key = 'rules_last_tick'), false)
  )
$$;

-- verify:setup. Every step ever proven is still proven. ops.setting
-- setup_proven remembers which steps have been proven so far.
create function ops.verify_setup(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0        timestamptz := clock_timestamp();
  v_now       jsonb := ops.setup_evidence(p_now);
  v_before    text[] := coalesce((select array(select jsonb_array_elements_text(value::jsonb)) from ops.setting where key = 'setup_proven'), '{}');
  v_proven    text[];
  v_regressed text[];
  v_union     text[];
begin
  v_proven := array(select key from jsonb_each(v_now) where value = 'true'::jsonb order by key);
  v_regressed := array(select k from unnest(v_before) k where not (k = any (v_proven)) order by k);
  v_union := array(select distinct k from unnest(v_before || v_proven) k order by k);
  insert into ops.setting (key, value) values ('setup_proven', to_jsonb(v_union)::text)
  on conflict (key) do update set value = excluded.value, updated_at = now();
  if cardinality(v_before) = 0 and cardinality(v_proven) = 0 then
    return ops.record_check('verify:setup', 'DID_NOT_RUN', '{"reason":"no step has been proven yet"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:setup', case when cardinality(v_regressed) = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('proven_now', to_jsonb(v_proven), 'regressed', to_jsonb(v_regressed),
                                             'ever_proven', cardinality(v_union)), v_t0, p_now);
end
$$;

-- verify:money. Every posted feed row of the last 7 days sits in exactly one
-- transaction; no sighting is in two; every tap or alert older than 5 days is
-- matched or reversed.
create function ops.verify_money(p_now timestamptz default now()) returns jsonb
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
begin
  if to_regclass('pg_temp._txn') is not null then drop table pg_temp._txn; end if;
  create temp table _txn as
    select * from money.txn_all(v_today - 40, v_today, p_now);

  -- Posted, non-transfer feed debits of the last 7 days, each in exactly one row.
  with posted as (
    select distinct on (pocketsmith_id) event_id
      from money.sightings
     where kind = 'txn.synced' and direction = 'debit' and not pending and not transfer
       and not money.is_transfer_payee(merchant)
       and feed_date between v_today - 7 and v_today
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

  -- Taps and alerts older than 5 days: matched, or reversed, never left hanging.
  select count(*),
         count(*) filter (where t.state = 'seen'),
         coalesce(jsonb_agg(t.id) filter (where t.state = 'seen'), '[]'::jsonb)
    into v_old, v_unjudged, v_unjudged_ids
    from pg_temp._txn t
   where t.excluded_as is null
     and not t.confirmed
     and t.at < p_now - interval '5 days'
     and t.at >= p_now - interval '30 days';

  if v_feed_rows = 0 and v_old = 0 then
    return ops.record_check('verify:money', 'DID_NOT_RUN', '{"reason":"no feed rows or old sightings to judge"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:money',
                          case when v_unmapped = 0 and v_doubled = 0 and v_unjudged = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('posted_feed_rows', v_feed_rows, 'not_in_exactly_one_txn', v_unmapped,
                                             'sightings_in_two_txns', v_doubled,
                                             'old_sightings', v_old, 'old_sightings_unjudged', v_unjudged,
                                             'unjudged_ids', v_unjudged_ids), v_t0, p_now);
end
$$;

-- verify:parsers. Every bank alert of the last 7 days parses; under 5 % unreadable.
create function ops.verify_parsers(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0         timestamptz := clock_timestamp();
  v_total      integer;
  v_unreadable integer;
  v_low        integer;
begin
  select count(*), count(*) filter (where parsed is null or amount is null), count(*) filter (where parsed ->> 'confidence' = 'low')
    into v_total, v_unreadable, v_low
    from money.sightings
   where kind = 'bank.notified' and at > p_now - interval '7 days' and at <= p_now;
  if v_total = 0 then
    return ops.record_check('verify:parsers', 'DID_NOT_RUN', '{"reason":"no bank alerts in the last 7 days"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:parsers', case when v_unreadable::numeric / v_total < 0.05 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('alerts', v_total, 'unreadable', v_unreadable, 'low_confidence', v_low,
                                             'unreadable_pct', round(100.0 * v_unreadable / v_total, 1)), v_t0, p_now);
end
$$;

-- All seven. An error in one becomes its DID_NOT_RUN with the sqlstate; the rest still run.
create function ops.run_checks(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_key     text;
  v_out     jsonb := '[]'::jsonb;
  v_one     jsonb;
  v_t0      timestamptz;
begin
  foreach v_key in array array['feeds', 'idempotency', 'clock', 'push', 'setup', 'money', 'parsers'] loop
    v_t0 := clock_timestamp();
    begin
      execute format('select ops.verify_%I($1)', v_key) into v_one using p_now;
    exception when others then
      v_one := ops.record_check('verify:' || v_key, 'DID_NOT_RUN', jsonb_build_object('error', sqlstate), v_t0, p_now);
    end;
    v_out := v_out || v_one;
  end loop;
  return v_out;
end
$$;

revoke all on function ops.record_check(text, text, jsonb, timestamptz, timestamptz),
                       ops.verify_feeds(timestamptz), ops.verify_idempotency(timestamptz), ops.verify_clock(timestamptz),
                       ops.verify_push(timestamptz), ops.setup_evidence(timestamptz), ops.verify_setup(timestamptz),
                       ops.verify_money(timestamptz), ops.verify_parsers(timestamptz), ops.run_checks(timestamptz)
  from public, anon, authenticated;

select cron.schedule('checks-nightly', '0 17 * * *', $$select ops.run_checks()$$);   -- 3am Brisbane

-- ---------------------------------------------------------------------------
-- 7. Calling an edge function from the database. functions_url unset fails loudly.
create function ops.call_function(p_name text) returns bigint
language plpgsql volatile
set search_path = ''
as $$
declare
  v_url text;
begin
  if p_name is null or p_name !~ '^[a-z][a-z0-9-]{0,60}$' then
    raise exception 'function name must be lower-case letters, digits and hyphens';
  end if;
  select value into v_url from ops.setting where key = 'functions_url';
  if v_url is null then
    raise exception 'functions_url is not set in ops.setting';
  end if;
  return net.http_post(
    url := v_url || '/' || p_name,
    body := '{"source":"cron"}'::jsonb,
    headers := '{"content-type":"application/json"}'::jsonb,
    timeout_milliseconds := 8000);
end
$$;
revoke all on function ops.call_function(text) from public, anon, authenticated;

create or replace function ops.call_rules() returns void
language plpgsql volatile
set search_path = ''
as $$
begin
  perform ops.call_function('rules');
end
$$;
revoke all on function ops.call_rules() from public, anon, authenticated;

select cron.schedule('pocketsmith-every-3-hours', '15 */3 * * *', $$select ops.call_function('pull-pocketsmith')$$);
