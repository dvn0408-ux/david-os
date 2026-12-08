-- Money: the alert parser, three sightings as one purchase, the Money
-- summary, the nightly checks and the function caller. Brief sections 9.1,
-- 11 and 15. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(115);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-0000-0000-00000000d0d0', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'test@example.com', '', now(), now(), now()),
       ('00000000-0000-0000-0000-00000000beef', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'stranger@example.com', '', now(), now(), now());
insert into ops.device (id, name, source, key_hash) values
  ('00000000-0000-0000-0000-000000000001', 'test-iphone',      'iphone',      repeat('a', 64)),
  ('00000000-0000-0000-0000-000000000002', 'test-pocketsmith', 'pocketsmith', repeat('b', 64));
insert into ops.setting (key, value) values ('owner_user_id', '00000000-0000-0000-0000-00000000d0d0');

-- The phone or the feed writes one event; the server clock is the same moment.
create function pg_temp.phone(kind text, at text, payload jsonb default '{}') returns uuid language sql as $$
  select (ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.phone_try(kind text, at text, payload jsonb default '{}') returns jsonb language sql as $$
  select ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(
            jsonb_build_object('kind', kind, 'occurred_at', at, 'payload', payload))), at::timestamptz) $$;
-- A PocketSmith row: amount keeps its sign (debits negative), date is the purchase date.
create function pg_temp.feed(id int, account text, amount numeric, payee text, date text, pending boolean,
                             received text, transfer boolean default false, category text default null) returns uuid
language sql as $$
  select (ledger.ingest(repeat('b', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'txn.synced', 'occurred_at', date || 'T12:00:00+10:00',
            'idem', 'pocketsmith:' || id || ':' || received,
            'payload', jsonb_strip_nulls(jsonb_build_object(
              'pocketsmith_id', id, 'account', account, 'amount', amount, 'payee', payee, 'date', date,
              'pending', pending, 'transfer', transfer, 'category', category, 'updated_at', received))))),
            received::timestamptz) -> 'ids' ->> 0)::uuid $$;
create function pg_temp.txn(d1 text, d2 text, at text)
returns table (id uuid, at timestamptz, day_key date, merchant text, amount numeric, card text, account text,
               state text, confirmed boolean, category text, watched text, tier text, sources uuid[])
language sql as $$ select * from money.txn(d1::date, d2::date, at::timestamptz) $$;

-- ---------------------------------------------------------------------------
-- Nothing to judge yet: every check says so, none says PASS.
select is((select count(*) from jsonb_array_elements(ops.run_checks('2026-01-02T12:00:00+10:00')) c where c ->> 'verdict' = 'DID_NOT_RUN'),
          7::bigint, 'with nothing to judge every check is DID_NOT_RUN, never green');
select is((select count(*) from ops.check_run), 7::bigint, 'every check writes one row per run');
insert into ops.push_subscription (id, user_id, endpoint, p256dh, auth) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000d0d0', 'https://push.example/a1', repeat('k', 40), repeat('a', 16));

-- ---------------------------------------------------------------------------
-- The registry: the phone's raw text is accepted; the feed row is typed.
select is(pg_temp.phone_try('pay.tapped', '2026-12-16T09:00:00+10:00', '{"raw":"Woolworths $12.30 NAB"}') -> 'accepted', '1'::jsonb,
          'a tap with only the raw text is accepted');
select is(pg_temp.phone_try('bank.notified', '2026-12-16T09:00:30+10:00', '{"app":"NAB","raw":"You spent $12.30 at WOOLWORTHS on your NAB card ending 5678"}') -> 'accepted', '1'::jsonb,
          'a bank alert with app and raw text is accepted');
select is(pg_temp.phone_try('bank.notified', '2026-12-16T09:01:00+10:00', '{"app":"NAB"}') -> 'rejected' -> 0 ->> 'reason', 'payload_does_not_match_schema',
          'a bank alert with no text is rejected');
select is((ledger.ingest(repeat('b', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'txn.synced', 'occurred_at', '2026-12-16T12:00:00+10:00',
            'payload', '{"pocketsmith_id": 9, "amount": -5}'::jsonb))), timestamptz '2026-12-16T12:00:00+10:00') -> 'rejected' -> 0 ->> 'reason'),
          'payload_does_not_match_schema', 'a feed row without its date is rejected');
select is((select expected_gap from ledger.event_kind where kind = 'charger.connected'), interval '26 hours', 'charger.connected expects a dock every 26 hours');
select is((select expected_gap from ledger.event_kind where kind = 'txn.synced'), interval '48 hours', 'the bank feed is stale after 48 hours');
select is((select expected_gap from ledger.event_kind where kind = 'app.opened'), interval '3 days', 'app events are stale after 3 days');
select is((select expected_gap from ledger.event_kind where kind = 'charger.disconnected'), null, 'a pick-up has no expected gap');
select ok(exists (select 1 from ops.device where name = 'pocketsmith' and source = 'pocketsmith' and revoked_at is null),
          'the pocketsmith device exists for the pull function');

-- ---------------------------------------------------------------------------
-- The parser. The bank wordings are plausible, not observed: VERIFY against
-- the real alerts once they arrive, then replace these strings.
select is(money.parse_alert('NAB', 'You spent $12.30 at WOOLWORTHS 1234 on your NAB Qantas Rewards Signature Card ending 5678.') - 'app',
          '{"card":"5678","amount":12.30,"declined":false,"merchant":"WOOLWORTHS 1234","direction":"debit","confidence":"high"}'::jsonb,
          'NAB wording: amount, merchant, card, direction (VERIFY wording)');
select is(money.parse_alert('ubank', 'You spent $4.50 at 7-ELEVEN with your ubank card.') ->> 'merchant', '7-ELEVEN', 'ubank wording: merchant stops at "with" (VERIFY wording)');
select is(money.parse_alert('CommBank', 'Purchase of $23.90 at UBER *EATS on your CommBank card x1234. Reply STOP to opt out.') - 'app',
          '{"card":"1234","amount":23.90,"declined":false,"merchant":"UBER *EATS","direction":"debit","confidence":"high"}'::jsonb,
          'CommBank wording: merchant stops at "on", card after x (VERIFY wording)');
select is(money.parse_alert('Up', '💸 $18.00 at Guzman y Gomez') ->> 'merchant', 'Guzman y Gomez', 'Up wording: emoji first, merchant to the end (VERIFY wording)');
select is(money.parse_alert('Wallet', 'Apple Pay: $5.60 at COLES EXPRESS') -> 'amount', '5.60'::jsonb, 'Apple Pay wording (VERIFY wording)');
select is(money.parse_alert('ubank', 'You received $2,500.00 from CHEWZIE PTY LTD') - 'app',
          '{"amount":2500.00,"declined":false,"merchant":"CHEWZIE PTY LTD","direction":"credit","confidence":"high"}'::jsonb,
          'received means credit; a thousands comma is read');
select is(money.parse_alert('NAB', 'AUD 12.30 purchase at Cafe Bliss, Jindalee') ->> 'merchant', 'Cafe Bliss', 'AUD before the number; the merchant stops at a comma');
select is(money.parse_alert('NAB', '12.30 AUD at Cafe Bliss') -> 'amount', '12.30'::jsonb, 'AUD after the number');
select is(money.parse_alert('NAB', 'Purchase at WOOLWORTHS for $12.30 approved') ->> 'merchant', 'WOOLWORTHS', 'a merchant before the amount is still found');
select is(money.parse_alert('NAB', 'Declined: $30.00 at FREECHOICE TOBACCONIST') -> 'declined', 'true'::jsonb, 'a declined alert is marked');
select is(money.parse_alert('NAB', 'Your statement is ready'), null, 'text with no amount is unreadable, so null');
select is(money.parse_alert('NAB', ''), null, 'empty text is null');
select is(money.parse_alert('NAB', 'Payment of $500.00 received. Thank you.') ->> 'confidence', 'low', 'an amount with no merchant is low confidence');
select is(money.parse_amount('$1,234.50'), 1234.50, 'parse_amount reads a dollar figure with a comma');
select is(money.parse_amount('twelve dollars'), null, 'parse_amount gives null for words');
select is(money.category_of('FREECHOICE TOBACCONIST JINDALEE'), 'tobacco_vaping', 'the merchant map finds tobacco and vaping');
select is(money.category_of('Guzman y Gomez Indooroopilly'), 'takeaway', 'the merchant map finds takeaway');
select is(money.category_of('Some Unknown Shop'), null, 'an unknown merchant has no category');
select is(money.account_key('NAB Qantas Rewards Signature Card'), 'nab', 'an account text names its bank');
select is(money.same_account('nab', 'ubank'), false, 'two known banks are different accounts');
select is(money.same_account('qantas rewards signature', 'nab'), true, 'an unknown card text is compatible with any bank');
select is(money.is_transfer_payee('PAYMENT - THANK YOU'), true, 'a card repayment payee is a transfer');
select is(money.is_transfer_payee('WOOLWORTHS JINDALEE'), false, 'a shop is not a transfer');

-- ---------------------------------------------------------------------------
-- Three sightings, one purchase. Tuesday 16 December, Woolworths, $61.40.
select pg_temp.phone('pay.tapped', '2026-12-16T12:00:00+10:00',
         '{"merchant":"Woolworths Jindalee","amount":"$61.40","card":"NAB Qantas Rewards Signature"}') as tap \gset
select pg_temp.phone('bank.notified', '2026-12-16T12:01:10+10:00',
         '{"app":"NAB","raw":"You spent $61.40 at WOOLWORTHS 1234 JINDALEE on your NAB Qantas Rewards Signature Card ending 5678."}') as alert \gset

select is((select count(*) from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-16T13:00:00+10:00') where amount = 61.40), 1::bigint,
          'a tap and an alert within 3 minutes for the same amount are one purchase');
select is((select state || '/' || confirmed from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-16T13:00:00+10:00') where amount = 61.40), 'seen/false',
          'before the feed it is seen and unconfirmed');
select is((select cardinality(sources) from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-16T13:00:00+10:00') where amount = 61.40), 2,
          'the purchase carries both sighting ids');

-- The feed row lands pending the next morning, then posts.
select pg_temp.feed(1001, 'NAB Qantas Rewards Signature Card', -61.40, 'WOOLWORTHS JINDALEE', '2026-12-16', true, '2026-12-17T07:00:00+10:00') as pending \gset
select is((select state || '/' || confirmed from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-17T08:00:00+10:00') where amount = 61.40), 'pending/true',
          'a pending feed row confirms the purchase');
select pg_temp.feed(1001, 'NAB Qantas Rewards Signature Card', -61.40, 'WOOLWORTHS JINDALEE', '2026-12-16', false, '2026-12-18T07:00:00+10:00') as posted \gset
select is((select count(*) from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40), 1::bigint,
          'tap, alert, pending and posted rows count once');
select is((select state from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40), 'posted', 'the posted row wins');
select is((select cardinality(sources) from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40), 3,
          'sources holds the three sightings: tap, alert and the feed row');
select ok((select sources @> array[:'tap'::uuid, :'alert'::uuid, :'posted'::uuid] from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40),
          'sources are the three event ids');
select is((select id from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40), :'posted'::uuid,
          'the purchase is keyed by its posted row');
select is((select at from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40), timestamptz '2026-12-16T12:00:00+10:00',
          'the purchase time is the tap, not the feed');
select is((select merchant || '|' || category || '|' || coalesce(watched, 'none') || '|' || tier from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T08:00:00+10:00') where amount = 61.40),
          'WOOLWORTHS JINDALEE|groceries|none|measured', 'the feed''s payee wins, the map gives the category, groceries are not watched');

-- A tap that the bank never confirms is reversed after five days.
select pg_temp.phone('pay.tapped', '2026-12-10T08:00:00+10:00', '{"merchant":"Cafe X","amount":4.5,"card":"NAB"}');
select is((select state from pg_temp.txn('2026-12-10', '2026-12-10', '2026-12-13T08:00:00+10:00')), 'seen', 'a tap with no feed row is seen for five days');
select is((select state from pg_temp.txn('2026-12-10', '2026-12-10', '2026-12-16T08:00:00+10:00')), 'reversed', 'a tap with no feed row after five days is reversed');

-- A declined alert is reversed at once.
select pg_temp.phone('bank.notified', '2026-12-16T15:00:00+10:00', '{"app":"NAB","raw":"Declined: $30.00 at FREECHOICE TOBACCONIST"}');
select is((select state from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-16T15:01:00+10:00') where amount = 30.00), 'reversed', 'a declined alert is reversed');

-- Transfers and card repayments are never spending.
select pg_temp.feed(2001, 'NAB Qantas Rewards Signature Card', 500.00, 'PAYMENT - THANK YOU', '2026-12-12', false, '2026-12-13T07:00:00+10:00');
select pg_temp.feed(2002, 'ubank Spend', -500.00, 'Card payment NAB', '2026-12-12', false, '2026-12-13T07:00:00+10:00');
select pg_temp.feed(2003, 'ubank Spend', -200.00, 'Savings move', '2026-12-12', false, '2026-12-13T07:00:00+10:00');
select pg_temp.feed(2004, 'Up Saver', 200.00, 'Savings move', '2026-12-13', false, '2026-12-14T07:00:00+10:00');
select pg_temp.feed(2005, 'ubank Spend', -150.00, 'Weekly to bills', '2026-12-12', false, '2026-12-13T07:00:00+10:00', true);
select is((select count(*) from pg_temp.txn('2026-12-12', '2026-12-13', '2026-12-14T08:00:00+10:00')), 0::bigint,
          'a card repayment, its payment, an equal and opposite pair and a flagged transfer are all excluded');
select is((select string_agg(excluded_as, ',' order by excluded_as) from money.txn_all(date '2026-12-12', date '2026-12-13', timestamptz '2026-12-14T08:00:00+10:00')),
          'repayment,repayment,transfer,transfer,transfer', 'each exclusion says why');

-- Restaurants settle for a different amount: the settled amount wins, within 20 %.
select pg_temp.phone('pay.tapped', '2026-12-17T19:00:00+10:00', '{"merchant":"Cafe Bliss","amount":"$40.00","card":"NAB"}');
select pg_temp.feed(3001, 'NAB Qantas Rewards Signature Card', -46.00, 'CAFE BLISS JINDALEE', '2026-12-18', false, '2026-12-19T07:00:00+10:00', false, 'Restaurants');
select is((select count(*) || '/' || max(amount) || '/' || max(state) from pg_temp.txn('2026-12-17', '2026-12-18', '2026-12-19T08:00:00+10:00') where merchant ~* 'bliss'),
          '1/46.00/posted', 'a restaurant tap and its larger settled row are one purchase at the settled amount');
-- A shop does not: a different amount is a different purchase.
select pg_temp.phone('pay.tapped', '2026-12-17T10:00:00+10:00', '{"merchant":"Kmart","amount":"$30.00","card":"NAB"}');
select pg_temp.feed(3002, 'NAB Qantas Rewards Signature Card', -35.00, 'KMART INDOOROOPILLY', '2026-12-17', false, '2026-12-19T07:00:00+10:00');
select is((select count(*) from pg_temp.txn('2026-12-17', '2026-12-17', '2026-12-19T08:00:00+10:00') where merchant ~* 'kmart'), 2::bigint,
          'a shop tap and a feed row for a different amount stay two purchases');

-- A refund: the credit cancels the debit.
select pg_temp.feed(4001, 'NAB Qantas Rewards Signature Card', -99.00, 'JB HI-FI', '2026-12-10', false, '2026-12-11T07:00:00+10:00');
select pg_temp.feed(4002, 'NAB Qantas Rewards Signature Card', 99.00, 'JB HI-FI REFUND', '2026-12-15', false, '2026-12-16T07:00:00+10:00');
select is((select state from pg_temp.txn('2026-12-10', '2026-12-10', '2026-12-16T08:00:00+10:00') where merchant = 'JB HI-FI'), 'refunded', 'a matching credit marks the purchase refunded');
select is((select count(*) from pg_temp.txn('2026-12-15', '2026-12-15', '2026-12-16T08:00:00+10:00')), 0::bigint, 'the refund credit is not a purchase');

-- Watched categories and the feed's own category.
select pg_temp.phone('pay.tapped', '2026-12-14T16:00:00+10:00', '{"merchant":"FREECHOICE TOBACCONIST","amount":"$32.00","card":"NAB"}');
select is((select category || '/' || watched from pg_temp.txn('2026-12-14', '2026-12-14', '2026-12-14T17:00:00+10:00')), 'tobacco_vaping/tobacco_vaping',
          'a tobacconist is watched');
select pg_temp.feed(5001, 'NAB Qantas Rewards Signature Card', -40.00, 'ALDI STORES', '2026-12-13', false, '2026-12-14T07:00:00+10:00', false, 'Groceries');
select is((select category from pg_temp.txn('2026-12-13', '2026-12-13', '2026-12-14T08:00:00+10:00') where merchant = 'ALDI STORES'), 'Groceries',
          'the feed''s category wins over the map');
select pg_temp.feed(5002, 'NAB Qantas Rewards Signature Card', -12.00, 'ZZ UNKNOWN SHOP', '2026-12-13', false, '2026-12-14T07:00:00+10:00');
select is((select category from pg_temp.txn('2026-12-13', '2026-12-13', '2026-12-14T08:00:00+10:00') where merchant = 'ZZ UNKNOWN SHOP'), 'uncategorised',
          'no category anywhere is uncategorised');

-- A corrected line is left out.
select pg_temp.phone('pay.tapped', '2026-12-11T09:00:00+10:00', '{"merchant":"Typo Shop","amount":"$999.00","card":"NAB"}') as wrong \gset
select ledger.ingest(repeat('a', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
         'kind', 'pay.tapped', 'occurred_at', '2026-12-11T09:00:05+10:00', 'supersedes', :'wrong',
         'payload', '{"merchant":"Typo Shop","amount":"$9.99","card":"NAB"}'::jsonb))), timestamptz '2026-12-11T09:00:05+10:00');
select is((select string_agg(amount::text, ',') from pg_temp.txn('2026-12-11', '2026-12-11', '2026-12-11T10:00:00+10:00')), '9.99',
          'a superseded sighting is left out; its correction counts');

-- ---------------------------------------------------------------------------
-- The Money screen.
select pg_temp.phone('pay.tapped', '2026-12-16T13:00:00+10:00', '{"merchant":"Guzman y Gomez","amount":"$18.00","card":"NAB"}');
select is(app.money_summary('2026-12-16T20:00:00+10:00'), null, 'without a signed-in user the Money summary is null');
set local role anon;
select throws_ok($$select app.money_summary()$$, '42501', null, 'the public key cannot read Money');
select throws_ok($$select count(*) from money.sightings$$, '42501', null, 'the public key cannot read sightings');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000beef","role":"authenticated"}';
select is(app.money_summary('2026-12-16T20:00:00+10:00'), null, 'a stranger gets null from Money');
select throws_ok($$select count(*) from money.txn(date '2026-12-01', date '2026-12-31')$$, '42501', null, 'a signed-in user cannot call money.txn directly');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
-- Today holds the posted $61.40, the seen $12.30 (tap and alert, one purchase) and the seen $18.00; the declined $30.00 is not spending.
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'today' -> 'spent', '91.70'::jsonb, 'today''s spend counts the posted purchase and the two taps, not the declined alert');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'today' -> 'unconfirmed', '30.30'::jsonb, 'today says how much the bank has not confirmed');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'today' ->> 'tier', 'measured', 'the total carries its tier');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' ->> 'tier', 'unmeasured', 'with no month limit the pace is unmeasured');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' -> 'pace_pct', 'null'::jsonb, 'with no month limit there is no pace percentage');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' -> 'days_left', '15'::jsonb, 'days left in the month');
reset role;
insert into ops.setting (key, value) values ('money_month_limit', '3000');
select to_jsonb(sum(amount)) as month_spent from pg_temp.txn('2026-12-01', '2026-12-16', '2026-12-16T20:00:00+10:00') where state in ('seen', 'pending', 'posted') \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' ->> 'tier', 'measured', 'with a month limit the pace is measured');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' -> 'spent', :'month_spent'::jsonb,
          'the month total counts seen, pending and posted, never reversed or refunded');
select ok((app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' -> 'pace_pct')::text ~ '^\d+$', 'the pace is a percentage of the limit');
select is((select count(*) from jsonb_array_elements(app.money_summary('2026-12-16T20:00:00+10:00') -> 'watched') w where w ->> 'category' = 'tobacco_vaping'), 1::bigint,
          'watched categories list the tobacconist');
select ok(jsonb_array_length(app.money_summary('2026-12-16T20:00:00+10:00') -> 'latest') >= 3, 'the latest purchases are listed');
select is((select l ->> 'state' from jsonb_array_elements(app.money_summary('2026-12-16T20:00:00+10:00') -> 'latest') l where (l ->> 'amount')::numeric = 30.00), 'reversed',
          'the latest list shows the declined alert as reversed');
select is(jsonb_array_length(app.money_summary('2026-12-16T20:00:00+10:00') -> 'feeds'), 3, 'each money feed shows its as-at time');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'nab' ->> 'tier', 'unmeasured', 'NAB available credit is unmeasured until the feed carries it');
reset role;

-- ---------------------------------------------------------------------------
-- The checks. Each PASS, each FAIL on a known-bad fixture.
delete from ops.check_run;

-- verify:feeds
select pg_temp.phone('heartbeat', '2026-12-18T08:00:00+10:00', '{"battery":80}');
select pg_temp.phone('charger.connected', '2026-12-18T08:00:00+10:00');
select is(ops.verify_feeds('2026-12-18T09:00:00+10:00') ->> 'verdict', 'PASS', 'verify:feeds passes when every reporting feed is inside its gap');
select is(ops.verify_feeds('2026-12-19T11:00:00+10:00') ->> 'verdict', 'FAIL', 'verify:feeds fails when a feed is silent past its gap');
select is((select count(*) from jsonb_array_elements(ops.verify_feeds('2026-12-19T11:00:00+10:00') -> 'detail' -> 'stale')), 2::bigint,
          'the stale feeds are named (heartbeat and charger; the bank feed is inside its 48 hours)');

-- verify:idempotency. Yesterday relative to 17 December noon is 16 December: taps, alerts and a feed row.
select (select count(*) from ledger.event) as events_before \gset
select is(ops.verify_idempotency('2026-12-17T12:00:00+10:00') ->> 'verdict', 'PASS', 'replaying yesterday''s bodies adds no lines');
select is((select count(*) from ledger.event), :'events_before'::bigint, 'the replay left the ledger as it was');
select ok((ops.verify_idempotency('2026-12-17T12:00:00+10:00') -> 'detail' -> 'bodies')::int >= 4, 'the replay covered the day''s bodies');
-- Known-bad: a raw body whose line never reached the ledger.
insert into ledger.raw_ingest (device_id, received_at, body) values ('00000000-0000-0000-0000-000000000001', '2026-12-16T15:00:00+10:00',
  '{"events":[{"kind":"water.logged","occurred_at":"2026-12-16T14:59:00+10:00","idem":"lost-line"}]}');
select is(ops.verify_idempotency('2026-12-17T12:00:00+10:00') ->> 'verdict', 'FAIL', 'a body whose line is missing fails the replay');
select is((select count(*) from ledger.event where idem = 'lost-line'), 0::bigint, 'the failing replay was rolled back');

-- verify:clock
select is(ops.verify_clock('2026-12-18T09:00:00+10:00') ->> 'verdict', 'PASS', 'verify:clock passes on true times');
select pg_temp.phone_try('water.logged', '2026-12-18T10:00:00+10:00') ;
select ledger.ingest(repeat('a', 64), '{"events":[{"kind":"water.logged","occurred_at":"2026-12-18T11:00:00+10:00"}]}', timestamptz '2026-12-18T10:00:00+10:00');
select is(ops.verify_clock('2026-12-18T10:30:00+10:00') ->> 'verdict', 'FAIL', 'a future-stamped line fails verify:clock');
insert into ledger.event (kind, occurred_at, received_at, tz, utc_offset, day_key, source, device_id, tier, payload, idem)
values ('water.logged', '2026-12-20T10:00:00+10:00', '2026-12-20T10:00:00+10:00', 'Australia/Brisbane', interval '10 hours', date '2026-12-19',
        'iphone', '00000000-0000-0000-0000-000000000001', 'self_reported', '{}', 'wrong-day');
select is(ops.verify_clock('2026-12-20T11:00:00+10:00') -> 'detail' -> 'day_key_mismatch', '1'::jsonb, 'a day key off the 4am rule fails verify:clock');

-- verify:push
insert into nudge.sent (rule_key, title, body, url, subscription_id, sent_at, attempted_at, delivered) values
  ('canary', 'Hello', 'Body', '/setup', '00000000-0000-0000-0000-0000000000a1', '2026-12-18T08:00:00+10:00', '2026-12-18T08:00:01+10:00', true);
select is(ops.verify_push('2026-12-18T09:00:00+10:00') ->> 'verdict', 'PASS', 'verify:push passes when an alert was delivered');
insert into nudge.sent (rule_key, title, body, url, subscription_id, sent_at, attempted_at, delivered) values
  ('canary', 'Hello', 'Body', '/setup', '00000000-0000-0000-0000-0000000000a1', '2026-12-21T08:00:00+10:00', '2026-12-21T08:00:01+10:00', false);
select is(ops.verify_push('2026-12-21T09:00:00+10:00') ->> 'verdict', 'FAIL', 'verify:push fails when rules fired and nothing was delivered');

-- verify:setup. Proven once, it must stay proven.
select is(ops.verify_setup('2026-12-18T09:00:00+10:00') ->> 'verdict', 'PASS', 'verify:setup passes on first evidence');
select ok((ops.verify_setup('2026-12-18T09:00:00+10:00') -> 'detail' -> 'proven_now') ? 'ping', 'the phone writing in the last day is a proven step');
select is(ops.verify_setup('2026-12-28T09:00:00+10:00') ->> 'verdict', 'FAIL', 'a step proven before and silent now fails verify:setup');
select ok((ops.verify_setup('2026-12-28T09:00:00+10:00') -> 'detail' -> 'regressed') ? 'ping', 'the regressed step is named');

-- verify:money
select is(ops.verify_money('2026-12-19T08:00:00+10:00') ->> 'verdict', 'PASS', 'verify:money passes: every posted row in one purchase, old sightings judged');
select pg_temp.phone('pay.tapped', '2026-12-12T09:00:00+10:00', '{"raw":"Transaction"}');
select is(ops.verify_money('2026-12-19T08:00:00+10:00') ->> 'verdict', 'FAIL', 'an unreadable tap older than five days fails verify:money');
select is(ops.verify_money('2026-12-19T08:00:00+10:00') -> 'detail' -> 'old_sightings_unjudged', '1'::jsonb, 'the unjudged sighting is counted');

-- verify:parsers
select is(ops.verify_parsers('2026-12-18T09:00:00+10:00') ->> 'verdict', 'PASS', 'verify:parsers passes when every alert reads');
select pg_temp.phone('bank.notified', '2026-12-17T09:00:00+10:00', '{"app":"NAB","raw":"Your statement is ready"}');
select is(ops.verify_parsers('2026-12-18T09:00:00+10:00') ->> 'verdict', 'FAIL', 'an unreadable alert among few fails verify:parsers');
select is(ops.verify_parsers('2026-12-18T09:00:00+10:00') -> 'detail' -> 'unreadable', '1'::jsonb, 'the unreadable count is in the detail');

-- All together, and a broken check becomes DID_NOT_RUN with its sqlstate.
delete from ops.check_run;
select is(jsonb_array_length(ops.run_checks('2026-12-18T09:00:00+10:00')), 7, 'run_checks runs the seven checks');
select is((select count(*) from ops.check_run), 7::bigint, 'run_checks writes one row per check');
select is((select count(distinct check_key) from ops.check_run where check_key ~ '^verify:'), 7::bigint, 'check keys are verify:<name>');
drop function ops.verify_push(timestamptz);
select is((select c ->> 'verdict' from jsonb_array_elements(ops.run_checks('2026-12-18T09:00:00+10:00')) c where c ->> 'check' = 'verify:push'), 'DID_NOT_RUN',
          'a check that errors is DID_NOT_RUN, never PASS');
select is((select c -> 'detail' ->> 'error' from jsonb_array_elements(ops.run_checks('2026-12-18T09:00:00+10:00')) c where c ->> 'check' = 'verify:push'), '42883',
          'the sqlstate is recorded');
select is((select c ->> 'verdict' from jsonb_array_elements(ops.run_checks('2026-12-18T09:00:00+10:00')) c where c ->> 'check' = 'verify:clock'), 'PASS',
          'the other checks still run');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select throws_ok($$select ops.run_checks()$$, '42501', null, 'a signed-in user cannot run the checks');
select throws_ok($$select count(*) from ops.check_run$$, '42501', null, 'a signed-in user cannot read check runs directly');
reset role;

-- ---------------------------------------------------------------------------
-- Calling functions and the schedules.
select throws_ok($$select ops.call_function('pull-pocketsmith')$$, 'P0001', 'functions_url is not set in ops.setting', 'call_function fails loudly without functions_url');
select throws_ok($$select ops.call_function('../evil')$$, 'P0001', null, 'call_function refuses a name that is not a function name');
select throws_ok($$select ops.call_rules()$$, 'P0001', null, 'call_rules still fails loudly without functions_url');
select is((select schedule from cron.job where jobname = 'checks-nightly'), '0 17 * * *', 'the nightly checks run at 3am Brisbane');
select is((select schedule from cron.job where jobname = 'pocketsmith-every-3-hours'), '15 */3 * * *', 'PocketSmith is pulled every three hours');
select alike((select command from cron.job where jobname = 'pocketsmith-every-3-hours'), '%call_function(''pull-pocketsmith'')%', 'the pull calls the function by name');
select is((select schedule from cron.job where jobname = 'rules-every-minute'), '* * * * *', 'the rules tick is still every minute');

select * from finish();
rollback;
