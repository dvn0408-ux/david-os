-- Money, rules and checks: the fixes from the 9 December review. Brief
-- sections 9.1, 9.2, 11 and 15. Functions are re-created whole.
--
--   ledger.event_kind     gap_clock: which clock measures a feed's silence.
--                         The bank feed is measured by delivery, since its rows
--                         are stamped on the bank's date. heartbeat, health.steps
--                         and app.opened lose their gaps: the first two come from
--                         DOS Morning and DOS Config, run by hand, so their
--                         silence is a skipped check-in, not a broken automation
--                         (N3 and Today already cover the morning); silence on
--                         the third is the point. The charger automations stay
--                         the phone's daily proof of life (26 hours).
--   ops.feed_health       one view of every feed: last seen, last delivered,
--                         measured against its gap. N14, verify:feeds and the
--                         Setup evidence read it; the screens should too.
--   ops.setting           ops_secret, made once and never read back by anything
--                         in the database but ops.call_function, which sends it
--                         to the edge functions as x-ops-secret. default_card,
--                         westpac_last_day.
--   ops.setup_evidence    the bank feed proven by delivery; the heartbeat and the
--                         app automations, once proven, stay proven.
--   money.account_alias   the PocketSmith account titles, their bank and kind.
--   money.merchant_map    keywords match at word starts, whole words where short.
--   money.parse_alert     the amount next to the transaction verb, not the balance;
--                         the merchant is not cut at an "at" inside its own name.
--   money.sightings       feed rows keep the ledger's stamp (04:00 on the bank's
--                         date), carry the account's kind, taps fall back to the
--                         default card.
--   money.txn_all         as of p_now by delivery too; a pending row that posts
--                         under a new id is absorbed;
--                         the equal-and-opposite transfer rule pairs legs one to
--                         one and never takes a card purchase or a known merchant.
--   app.money_summary     findings: spend on the Westpac card after its last day.
--   nudge.tick            N13 stays quiet once both clean marks are in; N14 reads
--                         ops.feed_health.
--   ops.verify_feeds      by ops.feed_health.  ops.verify_money: a pending row
--                         older than 7 days with no posted twin fails.

-- ---------------------------------------------------------------------------
-- 1. The registry: which clock measures silence, and which kinds have a gap.
alter table ledger.event_kind
  add column if not exists gap_clock text not null default 'occurred'
  check (gap_clock in ('occurred', 'received'));
comment on column ledger.event_kind.gap_clock is 'Clock that expected_gap is measured on: occurred (world clock) or received (delivery), for kinds whose stamp is a date rather than a time.';

update ledger.event_kind set gap_clock = 'received' where kind = 'txn.synced';
update ledger.event_kind set expected_gap = null where kind in ('heartbeat', 'health.steps', 'app.opened');

-- ---------------------------------------------------------------------------
-- 2. Settings. The secret is made here and nowhere else; in the database
-- nothing selects it except ops.call_function (the two edge functions read it
-- with the service role to compare). default_card names the bank a tap
-- belongs to when the phone cannot read the card. westpac_last_day: spend on
-- that card after it is a finding.
insert into ops.setting (key, value)
select 'ops_secret', gen_random_uuid()::text
 where not exists (select 1 from ops.setting where key = 'ops_secret');
comment on table ops.setting is 'Per-environment values. functions_url: base URL of this project''s edge functions. ops_secret: the one secret here, sent as x-ops-secret by ops.call_function and compared by rules and pull-pocketsmith; no app.* function may return it. Never select it by hand.';

insert into ops.setting (key, value) values ('default_card', 'nab') on conflict (key) do nothing;
insert into ops.setting (key, value) values ('westpac_last_day', '2026-12-09') on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- 3. Feed health: one row per kind, both clocks, measured against the gap.
-- A kind on the delivery clock (the bank feed) is alive by its newest
-- delivered row or, for the bank feed, by the last successful pull
-- (ops.setting pocketsmith_last_pull), whichever is later: a quiet weekend
-- with nothing to fetch is not a dead feed; a pull that stops is. One bank
-- whose consent lapses while the others deliver is not seen here (VERIFY the
-- per-bank balance dates first). The Feeds and Setup screens read this too.
create function ops.feed_health(p_now timestamptz default now())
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
              when k.expected_gap is not null and p_now - m.at > k.expected_gap then 'stale'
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
   where k.kind <> 'test.ping'
$$;
revoke all on function ops.feed_health(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Money: accounts.
create table money.account_alias (
  title        text primary key check (length(title) between 1 and 200),
  institution  text not null check (institution in ('nab', 'ubank', 'commbank', 'westpac', 'up')),
  kind         text not null check (kind in ('credit', 'deposit', 'investment')),
  note         text
);
alter table money.account_alias enable row level security;
revoke all on money.account_alias from public, anon, authenticated;
comment on table money.account_alias is 'PocketSmith account titles as the feed sends them, with the bank and the kind of account. investment is never spending.';

insert into money.account_alias (title, institution, kind, note) values
  ('Altitude Qantas Black Card',             'westpac',  'credit',     null),
  ('Credit Card #7693',                      'nab',      'credit',     null),
  ('Spend account',                          'ubank',    'deposit',    null),
  ('Save account',                           'ubank',    'deposit',    null),
  ('Bills account',                          'ubank',    'deposit',    null),
  ('Spending',                               'up',       'deposit',    null),
  ('Smart Access',                           'commbank', 'deposit',    null),
  ('GoalSaver',                              'commbank', 'deposit',    null),
  ('Commonwealth Direct Investment Account', 'commbank', 'investment', 'not spending');

-- Which of his banks a card, app or account text names. An alias title wins;
-- then the bank's name in the text; unknown text comes back as itself.
create or replace function money.account_key(p_text text) returns text
language sql stable
set search_path = ''
as $$
  select case
    when p_text is null or trim(p_text) = '' then null
    when exists (select 1 from money.account_alias a where lower(a.title) = lower(trim(p_text)))
         then (select a.institution from money.account_alias a where lower(a.title) = lower(trim(p_text)))
    when p_text ~* 'nab|national australia' then 'nab'
    when p_text ~* 'ubank|86 ?400' then 'ubank'
    when p_text ~* 'comm(bank|onwealth)|\mcba\M|netbank' then 'commbank'
    when p_text ~* 'westpac|\maltitude\M' then 'westpac'
    when p_text ~* '\mup\M' then 'up'
    else lower(trim(p_text)) end
$$;

-- credit, deposit or investment for an account title; null when unknown.
create function money.account_kind(p_text text) returns text
language sql stable
set search_path = ''
as $$
  select a.kind from money.account_alias a where p_text is not null and lower(a.title) = lower(trim(p_text))
$$;

-- ---------------------------------------------------------------------------
-- 5. Money: the merchant map matches at word starts. Patterns are stored the
-- way merchant text is normalised: lower case, letters and digits, one space
-- between words. whole_word: the keyword must end a word too (short ones).
delete from money.merchant_map;
alter table money.merchant_map add column if not exists whole_word boolean not null default false;
alter table money.merchant_map drop constraint if exists merchant_map_pattern_check;
alter table money.merchant_map add constraint merchant_map_pattern_check
  check (pattern ~ '^[a-z0-9]+( [a-z0-9]+)*$' and length(pattern) between 2 and 60);
comment on table money.merchant_map is 'Keyword to category. Matched at a word start in the normalised merchant text (lower case, letters and digits, single spaces); whole_word keywords must end a word too. Watched categories: tobacco_vaping, alcohol, takeaway, games, betting, shopping.';

insert into money.merchant_map (pattern, category, whole_word) values
  ('tobacco', 'tobacco_vaping', false), ('tobacconist', 'tobacco_vaping', false), ('vape', 'tobacco_vaping', false),
  ('vaping', 'tobacco_vaping', false), ('vapour', 'tobacco_vaping', false), ('vapor', 'tobacco_vaping', false),
  ('cigar', 'tobacco_vaping', false), ('smokemart', 'tobacco_vaping', false), ('smoke mart', 'tobacco_vaping', false), ('tsg', 'tobacco_vaping', true),
  ('freechoice', 'tobacco_vaping', false), ('cignall', 'tobacco_vaping', false), ('iqos', 'tobacco_vaping', false),
  ('e cig', 'tobacco_vaping', false), ('ecig', 'tobacco_vaping', false),
  ('bws', 'alcohol', true), ('dan murphy', 'alcohol', false), ('liquorland', 'alcohol', false), ('liquor', 'alcohol', false),
  ('bottle o', 'alcohol', true), ('bottleshop', 'alcohol', false), ('cellarbrations', 'alcohol', false),
  ('thirsty camel', 'alcohol', false), ('vintage cellars', 'alcohol', false), ('first choice liq', 'alcohol', false),
  ('uber eats', 'takeaway', false), ('ubereats', 'takeaway', false), ('doordash', 'takeaway', false), ('menulog', 'takeaway', false),
  ('deliveroo', 'takeaway', false), ('mcdonald', 'takeaway', false), ('maccas', 'takeaway', false), ('kfc', 'takeaway', true),
  ('hungry jack', 'takeaway', false), ('guzman', 'takeaway', false), ('domino', 'takeaway', false), ('subway', 'takeaway', false),
  ('red rooster', 'takeaway', false), ('oporto', 'takeaway', false), ('grill d', 'takeaway', false), ('nando', 'takeaway', false),
  ('zambrero', 'takeaway', false), ('pizza', 'takeaway', false), ('kebab', 'takeaway', false), ('sushi', 'takeaway', false),
  ('noodle', 'takeaway', false),
  ('playstation', 'games', false), ('sony interactive', 'games', false), ('steam purchase', 'games', false),
  ('steam games', 'games', false), ('steamgames', 'games', false), ('steampowered', 'games', false),
  ('nintendo', 'games', false), ('xbox', 'games', false), ('eb games', 'games', false), ('epic games', 'games', false),
  ('riot games', 'games', false),
  ('sportsbet', 'betting', false), ('ladbrokes', 'betting', false), ('tabcorp', 'betting', false), ('tab', 'betting', true),
  ('bet365', 'betting', false), ('pointsbet', 'betting', false), ('neds com', 'betting', false), ('betfair', 'betting', false),
  ('lotto', 'betting', false), ('lottery', 'betting', false), ('tatts', 'betting', false), ('keno', 'betting', true),
  ('unibet', 'betting', false), ('dabble', 'betting', true),
  ('amazon', 'shopping', false), ('ebay', 'shopping', false), ('jb hi fi', 'shopping', false), ('jb hifi', 'shopping', false),
  ('kmart', 'shopping', false), ('target', 'shopping', true), ('big w', 'shopping', true), ('myer', 'shopping', true),
  ('david jones', 'shopping', false), ('apple store', 'shopping', false), ('the iconic', 'shopping', false), ('asos', 'shopping', true),
  ('culture kings', 'shopping', false), ('rebel', 'shopping', true), ('nike', 'shopping', true), ('adidas', 'shopping', false),
  ('temu', 'shopping', true), ('shein', 'shopping', true), ('kogan', 'shopping', false), ('officeworks', 'shopping', false),
  ('bp', 'fuel', true), ('shell', 'fuel', true), ('caltex', 'fuel', false), ('ampol', 'fuel', false), ('7 eleven', 'fuel', false),
  ('puma energy', 'fuel', false), ('united petroleum', 'fuel', false), ('mobil', 'fuel', true), ('coles express', 'fuel', false),
  ('reddy express', 'fuel', false),
  ('woolworths', 'groceries', false), ('coles', 'groceries', false), ('aldi', 'groceries', true), ('iga', 'groceries', true),
  ('cafe', 'eating_out', false), ('coffee', 'eating_out', false), ('espresso', 'eating_out', false), ('starbucks', 'eating_out', false),
  ('gloria jean', 'eating_out', false), ('restaurant', 'eating_out', false), ('bistro', 'eating_out', false), ('thai', 'eating_out', true),
  ('dining', 'eating_out', false),
  ('hotel', 'travel', false), ('motel', 'travel', false), ('airbnb', 'travel', false), ('hilton', 'travel', false), ('marriott', 'travel', false),
  ('accor', 'travel', true), ('ibis', 'travel', true), ('mantra', 'travel', true), ('meriton', 'travel', false), ('qantas', 'travel', false),
  ('virgin australia', 'travel', false), ('jetstar', 'travel', false),
  ('goodlife', 'health', false), ('chemist', 'health', false), ('pharmacy', 'health', false), ('priceline', 'health', false),
  ('netflix', 'subscriptions', false), ('spotify', 'subscriptions', false), ('apple com bill', 'subscriptions', false),
  ('paramount', 'subscriptions', false), ('github', 'subscriptions', false), ('supabase', 'subscriptions', false),
  ('anthropic', 'subscriptions', false), ('claude ai', 'subscriptions', false), ('vodafone', 'subscriptions', false),
  ('disney plus', 'subscriptions', false), ('disneyplus', 'subscriptions', false), ('vercel', 'subscriptions', false),
  ('pocketsmith', 'subscriptions', false),
  ('uber', 'transport', false), ('didi', 'transport', true), ('translink', 'transport', false), ('go card', 'transport', false),
  ('linkt', 'transport', false), ('parking', 'transport', false);

-- The category the merchant map gives a merchant text, longest keyword first.
-- Null when none. The text is normalised the way the keywords are stored.
create or replace function money.category_of(p_merchant text) returns text
language sql stable
set search_path = ''
as $$
  with n as (
    select ' ' || trim(regexp_replace(lower(p_merchant), '[^a-z0-9]+', ' ', 'g')) || ' ' as t
  )
  select m.category
    from money.merchant_map m, n
   where p_merchant is not null
     and position((' ' || m.pattern || case when m.whole_word then ' ' else '' end) in n.t) > 0
   order by length(m.pattern) desc
   limit 1
$$;

-- ---------------------------------------------------------------------------
-- 6. Money: the parser.
-- "$12.30", "1,234.50", "AUD 12.30", "12,30" to a number. Null when it is not one.
create or replace function money.parse_amount(p_text text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
declare
  v text;
begin
  if p_text is null then return null; end if;
  v := substring(p_text from '(?i)(?:\$|AUD\s?|A\$)\s?(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:[.,]\d{1,2})?)');
  if v is null then
    v := substring(p_text from '(?i)(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:[.,]\d{1,2})?)\s?AUD');
  end if;
  if v is null and p_text ~ '^\s*-?\d[\d,]*([.,]\d+)?\s*$' then
    v := trim(regexp_replace(p_text, '[^0-9.,]', '', 'g'));
  end if;
  if v is null then return null; end if;
  if v ~ '^\d+,\d{1,2}$' then v := replace(v, ',', '.'); else v := replace(v, ',', ''); end if;
  return abs(v::numeric);
exception when others then
  return null;
end
$$;

-- A bank alert as text, read into a sighting. Null when no amount can be found.
--   {amount, merchant, card, direction, declined, confidence}
-- The amount next to a transaction word (spent, purchase of, paid, charged),
-- then the figure followed by "at", beats the first dollar figure, so a
-- balance in the same text does not win.
-- The merchant is the text after "at", "to" or "from", cut at "on", "with",
-- "using", "via", at "for"/"from"/"at" only when a card or account follows,
-- and at a period, comma or dash. An alert with two figures and no
-- transaction word is low confidence. The real wordings of NAB, ubank,
-- CommBank and Up are VERIFY: the fixtures are plausible, not observed.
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

  -- The amount: after a transaction word first, then before one; failing
  -- both, the figure followed by "at", then the first figure. Only a
  -- transaction word makes the amount certain.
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

  -- The merchant: after the amount first, then anywhere.
  v_after := case when v_amt_text is null or position(v_amt_text in p_text) = 0 then p_text
                  else substring(p_text from position(v_amt_text in p_text) + length(v_amt_text)) end;
  v_merchant := substring(v_after from '(?i)\m(?:at|to|from)\s+(.+)$');
  if v_merchant is null then
    v_merchant := substring(p_text from '(?i)\m(?:at|to|from)\s+(.+)$');
  end if;
  if v_merchant is not null then
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:on|with|using|via)\s+.*$', '');
    v_merchant := regexp_replace(v_merchant, '(?i)\s+(?:for|from|at|to)\s+(?:your|the|a|an|my|card|account|acct)\M.*$', '');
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
-- 7. Money: sightings. Feed rows keep the ledger's stamp (the pull writes
-- 04:00 on the bank's date, the first moment of that ledger day) and their
-- date as the day. Taps with no card belong to the default card.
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
         e.tier
    from e, d;

-- ---------------------------------------------------------------------------
-- 8. Money: purchases rebuilt from sightings. A pure function of the ledger.
create or replace function money.txn_all(p_from date, p_to date, p_now timestamptz default now())
returns table (
  id uuid, at timestamptz, day_key date, merchant text, amount numeric, card text, account text,
  state text, confirmed boolean, category text, watched text, tier text, sources uuid[],
  excluded_as text, feed_id uuid
)
language sql stable
set search_path = ''
as $$
  -- What the ledger held at p_now: sighted by then and delivered by then. A
  -- feed row carries the ledger's stamp (4am on the bank's date), so it
  -- counts from the moment it is delivered, not from noon.
  with s as (
    select * from money.sightings
     where day_key between p_from - 6 and p_to + 6
       and at <= p_now
       and received_at <= p_now
  ),
  -- Every version of each feed row, with when the id was first delivered and
  -- whether it was ever pending under that id.
  feed_all as (
    select *,
           min(received_at) over (partition by pocketsmith_id) as first_seen,
           bool_or(pending) over (partition by pocketsmith_id) as was_pending
      from s where kind = 'txn.synced'
  ),
  -- The latest version of each feed row: pending then posted share a PocketSmith id.
  feed_v as (
    select distinct on (pocketsmith_id) *
      from feed_all
     order by pocketsmith_id, updated_at desc nulls last, received_at desc
  ),
  -- A pending row that posts under a new id: same account, same signed amount
  -- (or within 20 % where the trade settles variably), the posted row dated
  -- one day before to four days after, first delivered after the pending row
  -- was, and never pending under its own id (that row already had its pending
  -- version). One posted row absorbs one pending row.
  pp_cand as (
    select p.event_id as pending_id, q.event_id as posted_id,
           (q.signed_amount = p.signed_amount) as exact,
           money.merchant_score(regexp_replace(p.merchant, '(?i)^\s*pending\s*-?\s*', ''), q.merchant) as score,
           abs(q.feed_date - p.feed_date) as dd
      from feed_v p
      join feed_v q on not q.pending and q.pocketsmith_id <> p.pocketsmith_id
     where p.pending
       and not q.was_pending
       and q.first_seen > p.first_seen
       and q.account_raw is not distinct from p.account_raw
       and sign(q.signed_amount) = sign(p.signed_amount)
       and q.feed_date between p.feed_date - 1 and p.feed_date + 4
       and (q.signed_amount = p.signed_amount
            or (money.settles_variably(coalesce(q.feed_category, p.feed_category), q.merchant, p.merchant)
                and abs(q.amount - p.amount) <= 0.2 * p.amount))
  ),
  pp_p as (select distinct on (pending_id) * from pp_cand order by pending_id, exact desc, score desc, dd),
  pp   as (select distinct on (posted_id) * from pp_p order by posted_id, exact desc, score desc, dd),
  feed as (
    select f.*, coalesce((select array_agg(x.pending_id) from pp x where x.posted_id = f.event_id), '{}'::uuid[]) as absorbed
      from feed_v f
     where not exists (select 1 from pp x where x.pending_id = f.event_id)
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
  -- Transfers, repayments and investment moves are never spending; credits
  -- are not purchases. An equal and opposite pair across two of his accounts
  -- within 3 days is a transfer only when neither leg is already explained,
  -- the debit is not on a card and neither leg is a known merchant, and each
  -- credit pairs with one debit.
  explained as materialized (
    select f.*,
           case when f.transfer then 'transfer'
                when money.is_transfer_payee(f.merchant) then 'repayment'
                when f.account_kind = 'investment' then 'investment'
                end as why,
           money.category_of(f.merchant) as cat
      from feed f
  ),
  xfer_cand as (
    select d.event_id as debit_id, c.event_id as credit_id,
           abs(d.feed_date - c.feed_date) as dd, money.merchant_score(d.merchant, c.merchant) as score
      from explained d
      join explained c on c.why is null and c.direction = 'credit'
     where d.why is null and d.direction = 'debit'
       and c.account_raw is distinct from d.account_raw
       and c.amount = d.amount
       and abs(c.feed_date - d.feed_date) <= 3
       and coalesce(d.account_kind, 'deposit') <> 'credit'
       and d.cat is null
       and c.cat is null
  ),
  xfer_d as (select distinct on (debit_id) * from xfer_cand order by debit_id, dd, score desc),
  -- Materialized: read once, never re-run per feed row.
  xfer   as materialized (select distinct on (credit_id) * from xfer_d order by credit_id, dd, score desc),
  xfer_ids as materialized (select debit_id as event_id from xfer union select credit_id from xfer),
  feed_x as materialized (
    select f.*,
           case when f.why is not null then f.why
                when x.event_id is not null then 'transfer'
                when f.direction = 'credit' then 'credit'
                end as excluded_as
      from explained f
      left join xfer_ids x on x.event_id = f.event_id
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
           coalesce(f.account_raw, g.account_raw, f.account, g.account) as card,
           coalesce(f.account, g.account) as account,
           case when f.excluded_as is not null then 'excluded'
                when r.debit_id is not null then 'refunded'
                when f.pending then 'pending'
                else 'posted' end as state,
           true as confirmed,
           f.feed_category as feed_category,
           coalesce(f.merchant, g.merchant) as cat_text,
           array_remove(array[f.event_id] || f.absorbed || coalesce(g.sources, '{}'::uuid[]), null) as sources,
           f.excluded_as,
           f.event_id as feed_id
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
         coalesce(a.feed_category, m.cat, 'uncategorised') as category,
         case when m.cat = any (money.watched_categories()) then m.cat end as watched,
         'measured'::text as tier,
         a.sources,
         case when a.id in (select credit_id from refund_credits) then 'refund' else a.excluded_as end as excluded_as,
         a.feed_id
    from all_rows a
    cross join lateral (select money.category_of(a.cat_text) as cat) m
   where a.day_key between p_from and p_to
   order by a.at desc
$$;

revoke all on all functions in schema money from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 9. The Money screen. Owner only; null for anyone else. findings: spend on
-- the Westpac card after its last day, with the ledger lines behind it.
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
  ),
  westpac as (
    select value::date as last_day from ops.setting where key = 'westpac_last_day' and value ~ '^\d{4}-\d{2}-\d{2}$'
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
    'findings', (select coalesce(jsonb_agg(jsonb_build_object(
                   'kind', 'westpac_spend', 'id', c.id, 'at', c.at, 'day_key', c.day_key, 'merchant', c.merchant,
                   'amount', c.amount, 'state', c.state, 'tier', c.tier, 'sources', to_jsonb(c.sources),
                   'text', format('%s on the Westpac card on %s. Nothing should be on it after %s.',
                                  to_char(c.amount, 'FM$999G999G990.00'), to_char(c.day_key, 'FMDD Mon'), to_char(w.last_day, 'FMDD Mon'))
                 ) order by c.at desc), '[]'::jsonb)
                 from counted c, westpac w
                where c.account = 'westpac' and c.day_key > w.last_day),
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
-- 10. The tick. N1, N2, N3, N6, N7, N9 and the canary are as they were. N13
-- stays quiet once the evening check-in or both clean marks are in. N14 reads
-- ops.feed_health, so the bank feed is judged by delivery.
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

  -- N13: 9pm, unless the evening check-in is already in, or both substances
  -- already carry a clean mark for the day (the Clean screen is the evening
  -- path in the quit week). A mark counts for the day it names.
  select * into v_rule from nudge.rule where key = 'N13';
  if found and v_rule.enabled and (v_rule.exempt_quiet or not v_quiet) and v_budget > 0
     and v_time >= time '21:00' and v_time < time '21:05'
     and not exists (select 1 from ledger.event c
                      where c.kind = 'checkin.evening' and c.day_key = v_day and c.occurred_at <= p_now)
     and not (exists (select 1 from ledger.event m
                       where m.kind = 'clean.status' and m.occurred_at <= p_now
                         and m.payload ->> 'substance' = 'weed'
                         and coalesce(nullif(m.payload ->> 'date', '')::date, m.day_key) = v_day)
              and exists (select 1 from ledger.event m
                           where m.kind = 'clean.status' and m.occurred_at <= p_now
                             and m.payload ->> 'substance' in ('vape', 'nicotine')
                             and coalesce(nullif(m.payload ->> 'date', '')::date, m.day_key) = v_day)) then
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
-- 11. Checks.
-- verify:feeds. Every kind with an expected gap that has ever reported did so
-- within its gap, on the clock its registry row names.
create or replace function ops.verify_feeds(p_now timestamptz default now()) returns jsonb
language plpgsql volatile
set search_path = ''
as $$
declare
  v_t0    timestamptz := clock_timestamp();
  v_stale jsonb;
  v_seen  integer;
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
  if v_seen = 0 then
    return ops.record_check('verify:feeds', 'DID_NOT_RUN', '{"reason":"no feed has reported yet"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:feeds', case when jsonb_array_length(v_stale) = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('feeds', v_seen, 'stale', v_stale), v_t0, p_now);
end
$$;

-- What the server can prove about the phone right now, step by step. The
-- bank feed is proven by delivery, not by the bank's date. A step whose
-- silence is behaviour, not a fault, is proven once and stays proven: the
-- heartbeat comes from DOS Config and DOS Morning, both run by hand (the
-- phone's daily liveness is the ping step, fed by the charger automations),
-- and days without Instagram or TikTok are the point. verify:setup must not
-- call either a regression.
create or replace function ops.setup_evidence(p_now timestamptz default now()) returns jsonb
language sql stable
set search_path = ''
as $$
  with seen as (
    select kind, source, max(occurred_at) as last_at from ledger.event where occurred_at <= p_now group by kind, source
  )
  select jsonb_build_object(
    'phone_key',  exists (select 1 from ops.device where name = 'iphone-17-pro' and revoked_at is null),
    'alerts',     exists (select 1 from ops.push_subscription where revoked_at is null),
    'heartbeat',  exists (select 1 from seen where kind = 'heartbeat' and source = 'iphone'),
    'ping',       exists (select 1 from seen where source = 'iphone' and last_at > p_now - interval '24 hours'),
    'craving',    exists (select 1 from seen where kind = 'craving.logged' and source = 'iphone'),
    'n6_acted',   exists (select 1 from nudge.sent where rule_key = 'N6' and acted_at is not null),
    'charger',    exists (select 1 from seen where kind = 'charger.connected' and last_at > p_now - interval '48 hours')
              and exists (select 1 from seen where kind = 'charger.disconnected' and last_at > p_now - interval '48 hours'),
    'wake',       exists (select 1 from seen where kind = 'alarm.stopped' and last_at > p_now - interval '48 hours'),
    'apps',       exists (select 1 from ledger.event where kind = 'app.opened' and lower(payload ->> 'app') = 'instagram' and occurred_at <= p_now)
              and exists (select 1 from ledger.event where kind = 'app.opened' and lower(payload ->> 'app') = 'tiktok' and occurred_at <= p_now),
    'tap',        exists (select 1 from seen where kind = 'pay.tapped' and last_at > p_now - interval '7 days'),
    'bank',       exists (select 1 from seen where kind = 'bank.notified' and last_at > p_now - interval '7 days'),
    'note',       exists (select 1 from seen where kind = 'note.captured' and source = 'iphone'),
    'water',      exists (select 1 from seen where kind = 'water.logged' and source = 'iphone'),
    'morning',    exists (select 1 from seen where kind = 'checkin.morning' and source = 'iphone'),
    'evening',    exists (select 1 from seen where kind = 'checkin.evening' and source = 'iphone'),
    'steps',      exists (select 1 from seen where kind = 'health.steps'),
    'pocketsmith', exists (select 1 from ops.feed_health(p_now) h where h.kind = 'txn.synced' and h.events > 0 and h.measured_at > p_now - interval '48 hours'),
    'tick',       coalesce((select value::timestamptz > p_now - interval '3 minutes' from ops.setting where key = 'rules_last_tick'), false)
  )
$$;

-- verify:money. Every posted feed row of the last 7 days sits in exactly one
-- transaction; no sighting is in two; every tap or alert older than 5 days is
-- matched or reversed; no pending row is older than 7 days without a posted
-- twin (the bank either posted it under a new id the matcher missed, or
-- released the hold: either way someone must look).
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

  -- Pending feed rows older than 7 days with no posted twin.
  select count(*), coalesce(jsonb_agg(t.id), '[]'::jsonb)
    into v_pending, v_pending_ids
    from pg_temp._txn t
    join money.sightings s on s.event_id = t.id
   where t.state = 'pending'
     and s.feed_date < v_today - 7;

  if v_feed_rows = 0 and v_old = 0 and v_pending = 0 then
    return ops.record_check('verify:money', 'DID_NOT_RUN', '{"reason":"no feed rows or old sightings to judge"}', v_t0, p_now);
  end if;
  return ops.record_check('verify:money',
                          case when v_unmapped = 0 and v_doubled = 0 and v_unjudged = 0 and v_pending = 0 then 'PASS' else 'FAIL' end,
                          jsonb_build_object('posted_feed_rows', v_feed_rows, 'not_in_exactly_one_txn', v_unmapped,
                                             'sightings_in_two_txns', v_doubled,
                                             'old_sightings', v_old, 'old_sightings_unjudged', v_unjudged,
                                             'unjudged_ids', v_unjudged_ids,
                                             'pending_over_7_days', v_pending, 'pending_ids', v_pending_ids), v_t0, p_now);
end
$$;

revoke all on function ops.verify_feeds(timestamptz), ops.setup_evidence(timestamptz), ops.verify_money(timestamptz)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 12. Calling an edge function from the database. functions_url unset fails
-- loudly; so does a missing ops_secret. The secret travels as x-ops-secret
-- and the functions compare it. In the database this is the only reader of
-- that setting; it never returns it, logs it or raises it.
create or replace function ops.call_function(p_name text) returns bigint
language plpgsql volatile
set search_path = ''
as $$
declare
  v_url    text;
  v_secret text;
begin
  if p_name is null or p_name !~ '^[a-z][a-z0-9-]{0,60}$' then
    raise exception 'function name must be lower-case letters, digits and hyphens';
  end if;
  select value into v_url from ops.setting where key = 'functions_url';
  if v_url is null then
    raise exception 'functions_url is not set in ops.setting';
  end if;
  select value into v_secret from ops.setting where key = 'ops_secret';
  if v_secret is null or length(v_secret) < 32 then
    raise exception 'ops_secret is not set in ops.setting';
  end if;
  return net.http_post(
    url := v_url || '/' || p_name,
    body := '{"source":"cron"}'::jsonb,
    headers := jsonb_build_object('content-type', 'application/json', 'x-ops-secret', v_secret),
    timeout_milliseconds := 8000);
end
$$;
revoke all on function ops.call_function(text) from public, anon, authenticated;
