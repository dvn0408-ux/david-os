-- Money: the alert parser, three sightings as one purchase, the Money
-- summary, the nightly checks and the function caller. Brief sections 9.1,
-- 11 and 15. Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(311);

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
-- A PocketSmith row: amount keeps its sign (debits negative), date is the purchase
-- date. Stamped at 04:00 on that date, as the pull function stamps it.
create function pg_temp.feed(id int, account text, amount numeric, payee text, date text, pending boolean,
                             received text, transfer boolean default false, category text default null) returns uuid
language sql as $$
  select (ledger.ingest(repeat('b', 64), jsonb_build_object('events', jsonb_build_array(jsonb_build_object(
            'kind', 'txn.synced', 'occurred_at', date || 'T04:00:00+10:00',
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
select is((select gap_clock from ledger.event_kind where kind = 'txn.synced'), 'received', 'the bank feed is measured by delivery, not by the bank''s date');
select is((select expected_gap from ledger.event_kind where kind = 'alarm.stopped'), interval '50 hours', 'alarm.stopped is judged over 50 hours: one sleep-in is behaviour');
select is((select gap_rest_days from ledger.event_kind where kind = 'alarm.stopped'), array[6, 7]::smallint[], 'Saturday and Sunday do not count against the alarm''s gap');
select is((select expected_gap from ledger.event_kind where kind = 'app.opened'), null, 'silence from Instagram and TikTok is the point, not a fault');
select is((select expected_gap from ledger.event_kind where kind = 'heartbeat'), null, 'the heartbeat comes from shortcuts run by hand, so no gap is expected');
select is((select expected_gap from ledger.event_kind where kind = 'health.steps'), null, 'DOS Steps runs from DOS Morning, by hand, so no gap is expected');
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
-- A balance in the text must not win; an "at" inside the merchant name must not cut it.
select is(money.parse_alert('NAB', 'Your available balance is $1,234.56 after a purchase of $12.30 at BWS NORTHSIDE') - 'app',
          '{"amount":12.30,"declined":false,"merchant":"BWS NORTHSIDE","direction":"debit","confidence":"high"}'::jsonb,
          'the amount next to the transaction word beats the balance');
select is(money.parse_alert('NAB', 'NAB: $12.30 purchase at COFFEE AT DAWN NORTHSIDE on 09/12') ->> 'merchant', 'COFFEE AT DAWN NORTHSIDE',
          'an "at" inside the merchant name does not cut it; "on" does');
select is(money.parse_alert('NAB', 'You spent $18.50 at CAFE AT THE PARK on your card ending 7693') ->> 'merchant', 'CAFE AT THE PARK',
          '"at the" inside the name does not cut it; "on your card" does (known-bad for the at-the cut)');
select is(money.parse_alert('ubank', 'Purchase of $42.00 at BACK TO THE FUTURE BAR') ->> 'merchant', 'BACK TO THE FUTURE BAR',
          '"to the" inside the name does not cut it; the end of text does');
select is(money.parse_alert('NAB', 'You spent $9.00 at BAR AT THE END using Apple Pay') ->> 'merchant', 'BAR AT THE END', '"using" ends the merchant');
select is(money.parse_alert('NAB', 'You spent $9.00 at CAFE TO THE SEA card ending 7693') ->> 'merchant', 'CAFE TO THE SEA', '"ending" ends the merchant');
select is(money.parse_alert('NAB', 'Payment of $500.00 to NAB Card received') ->> 'merchant', 'NAB Card', 'a trailing status word is not part of the merchant');
select is(money.parse_alert('NAB', 'You spent $12.30 at WOOLWORTHS from your Spend account') ->> 'merchant', 'WOOLWORTHS', '"from your account" is cut');
select is(money.parse_alert('NAB', 'Balance $1,000.00. $12.30 at BWS') ->> 'confidence', 'low', 'two figures and no transaction word is low confidence');
select is(money.parse_alert('NAB', 'Balance $1,000.00. $12.30 at BWS') -> 'amount', '12.30'::jsonb, 'with no transaction word the figure followed by "at" is preferred');
select is(money.parse_amount('$1,234.50'), 1234.50, 'parse_amount reads a dollar figure with a comma');
select is(money.parse_amount('$12,30'), 12.30, 'parse_amount reads a decimal comma');
select is(money.parse_amount('twelve dollars'), null, 'parse_amount gives null for words');
select is(money.category_of('FREECHOICE TOBACCONIST JINDALEE'), 'tobacco_vaping', 'the merchant map finds tobacco and vaping');
select is(money.category_of('Guzman y Gomez Indooroopilly'), 'takeaway', 'the merchant map finds takeaway');
select is(money.category_of('Some Unknown Shop'), null, 'an unknown merchant has no category');
-- Keywords match at word starts, whole words where short: no restaurant is a tobacconist.
select is(money.category_of('SMOKEHOUSE BBQ BRISBANE'), null, 'a smokehouse is not tobacco (known-bad for the substring match)');
select is(money.category_of('SMOKEY MOO BURGERS'), null, 'a burger bar is not tobacco');
select is(money.category_of('SMOKEMART & GIFTBOX'), 'tobacco_vaping', 'Smokemart is tobacco');
select is(money.category_of('TSG Jindalee'), 'tobacco_vaping', 'TSG as a whole word is tobacco');
select is(money.category_of('NEDS BUTCHER'), null, 'a butcher is not betting');
select is(money.category_of('NEDS.COM.AU'), 'betting', 'Neds the bookmaker is betting');
select is(money.category_of('NEDS'), 'betting', 'a bare NEDS is the bookmaker (known-bad for the dropped keyword)');
select is(money.category_of('NEDS PTY LTD 0123'), 'betting', 'NEDS with only company noise and digits is the bookmaker');
select is(money.category_of('KNEDS DELI'), null, 'NEDS inside another word is not betting');
select is(money.category_of('TABLE EIGHT'), null, 'a table is not the TAB');
select is(money.category_of('TAB JINDALEE'), 'betting', 'the TAB is betting');
select is(money.category_of('STEAMROLLER CAFE'), 'eating_out', 'a cafe is eating out, not games');
select is(money.category_of('STEAM PURCHASE'), 'games', 'Steam is games');
select is(money.category_of('T-MOBILE STORE'), null, 'T-Mobile is not fuel');
select is(money.category_of('MOBIL JINDALEE'), 'fuel', 'Mobil as a whole word is fuel');
select is(money.category_of('SHELLHARBOUR MEATS'), null, 'Shellharbour is not fuel');
select is(money.category_of('TARGETED THERAPY'), null, 'targeted is not Target');
select is(money.category_of('DISNEYLAND TICKETS'), null, 'Disneyland is not a subscription');
select is(money.category_of('BIBIS ITALIAN'), null, 'Bibis is not an Ibis hotel');
select is(money.category_of('INDIANAPOLIS ZOO SHOP'), null, 'Indianapolis is not an Indian restaurant');
select is(money.category_of('UBER *EATS'), 'takeaway', 'the longest keyword wins: Uber Eats is takeaway');
select is(money.category_of('UBER *TRIP'), 'transport', 'Uber alone is transport');
select is(money.category_of('COLES EXPRESS 1234'), 'fuel', 'Coles Express is fuel');
select is(money.category_of('APPLE.COM/BILL'), 'subscriptions', 'punctuation in the merchant text is normalised');
select is(money.account_key('NAB Qantas Rewards Signature Card'), 'nab', 'an account text names its bank');
select is(money.account_key('Credit Card #7693'), 'nab', 'the PocketSmith title of the NAB card is an alias');
select is(money.account_key('Spend account'), 'ubank', 'the ubank account titles are aliases');
select is(money.account_key('Spending'), 'up', 'the Up account title is an alias');
select is(money.account_key('Commonwealth Direct Investment Account'), 'commbank', 'the CommBank investment account is an alias');
select is(money.account_kind('Commonwealth Direct Investment Account'), 'investment', 'the investment account has its kind');
select is(money.account_kind('Credit Card #7693'), 'credit', 'the card has its kind');
select is(money.account_kind('Some Other Account'), null, 'an unknown title has no kind');
select is(money.account_key('Altitude Black'), 'westpac', 'a Wallet label for the Altitude card is Westpac');
select is((select value from ops.setting where key = 'default_card'), 'nab', 'the default card is NAB');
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
-- At 8pm on the 16th Today holds the $61.40 (tap and alert), the $12.30 tap and
-- the $18.00 tap; the declined $30.00 is not spending. The feed rows for the
-- 16th are delivered on the 17th and 18th, so at 8pm none of it is confirmed.
-- Two days later the $61.40 has posted and only the two taps are unconfirmed.
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'today' -> 'spent', '91.70'::jsonb, 'today''s spend counts the three purchases, not the declined alert');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'today' -> 'unconfirmed', '91.70'::jsonb,
          'nothing the bank has not delivered yet is confirmed (known-bad for reading tomorrow''s feed today)');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'today' ->> 'tier', 'measured', 'the total carries its tier');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' ->> 'tier', 'unmeasured', 'with no month limit the pace is unmeasured');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' -> 'pace_pct', 'null'::jsonb, 'with no month limit there is no pace percentage');
select is(app.money_summary('2026-12-16T20:00:00+10:00') -> 'month' -> 'days_left', '15'::jsonb, 'days left in the month');
reset role;
select is((select sum(amount) filter (where not confirmed) from pg_temp.txn('2026-12-16', '2026-12-16', '2026-12-18T20:00:00+10:00') where state in ('seen', 'pending', 'posted')),
          30.30, 'once the feed has posted, only the two taps are unconfirmed');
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
select is((select string_agg(s ->> 'kind', ',') from jsonb_array_elements(ops.verify_feeds('2026-12-19T11:00:00+10:00') -> 'detail' -> 'stale') s), 'charger.connected',
          'the stale feed is named: the charger; the bank feed delivered inside its 48 hours; the heartbeat has no gap');
select is((select s ->> 'measured_by' from jsonb_array_elements(ops.verify_feeds('2026-12-19T11:00:00+10:00') -> 'detail' -> 'stale') s), 'occurred',
          'the detail says which clock judged the feed');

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
-- The 9 December fixes. Fixtures live in March 2027, after everything above.

-- The bank feed is judged by delivery. A row dated 1 March delivered on 4 March
-- is a live feed on 4 March, however old the bank's date.
select pg_temp.feed(7001, 'Credit Card #7693', -20.00, 'FEEDONLY SHOP', '2027-03-01', false, '2027-03-04T08:50:00+10:00') as feedonly \gset
select is((select status from ops.feed_health('2027-03-04T10:00:00+10:00') where kind = 'txn.synced'), 'ok',
          'a feed row dated three days ago delivered an hour ago is a live feed');
select is((select last_delivered_at from ops.feed_health('2027-03-04T10:00:00+10:00') where kind = 'txn.synced'), timestamptz '2027-03-04T08:50:00+10:00',
          'feed health exposes when the feed last delivered');
select is((select last_occurred_at from ops.feed_health('2027-03-04T10:00:00+10:00') where kind = 'txn.synced'), timestamptz '2027-03-01T04:00:00+10:00',
          'and the bank''s own stamp beside it');
select nudge.tick('2027-03-04T10:00:00+10:00');
select is((select count(*) from nudge.sent where rule_key = 'N14' and slot = '2027-03-04 txn.synced'), 0::bigint,
          'N14 does not call a feed stale by the bank''s date (the known-bad fixture for the old clock)');
select is((select count(*) from jsonb_array_elements(ops.verify_feeds('2027-03-04T10:00:00+10:00') -> 'detail' -> 'stale') s where s ->> 'kind' = 'txn.synced'), 0::bigint,
          'verify:feeds does not name a feed that delivered an hour ago');
select is(ops.setup_evidence('2027-03-04T10:00:00+10:00') -> 'pocketsmith', 'true'::jsonb, 'the Setup evidence counts the feed as proven by delivery');
-- 49 hours after the last delivery, with nothing new, the feed is stale.
select nudge.tick('2027-03-06T10:00:00+10:00');
select is((select count(*) from nudge.sent where rule_key = 'N14' and slot = '2027-03-06 txn.synced'), 1::bigint, 'N14 fires 48 hours after the last delivery');
select is((select body from nudge.sent where rule_key = 'N14' and slot = '2027-03-06 txn.synced'), 'Nothing from the bank feed for 49 hours. Check PocketSmith.',
          'N14 names the hours since delivery and points at PocketSmith');
select is((select s ->> 'measured_by' from jsonb_array_elements(ops.verify_feeds('2027-03-06T10:00:00+10:00') -> 'detail' -> 'stale') s where s ->> 'kind' = 'txn.synced'), 'received',
          'verify:feeds fails the silent feed by its delivery clock');
select is(ops.setup_evidence('2027-03-06T10:00:00+10:00') -> 'pocketsmith', 'false'::jsonb, 'the Setup evidence drops the feed 48 hours after its last delivery');
select pg_temp.feed(7002, 'Credit Card #7693', -8.00, 'FEEDONLY CAFE', '2027-03-02', false, '2027-03-06T11:00:00+10:00');
select nudge.tick('2027-03-06T11:01:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'N14' and slot = '2027-03-06 txn.synced'), timestamptz '2027-03-06T11:00:00+10:00',
          'N14 is acted on when the feed delivers again, whatever the row''s date');
-- A pull that finds nothing new still proves the feed is alive: a quiet
-- weekend is not a dead feed. A pull that stops is.
insert into ops.setting (key, value) values ('pocketsmith_last_pull', '2027-03-08T09:00:00.000Z');
select is((select status || '/' || last_pull_at::text from ops.feed_health('2027-03-08T20:00:00+10:00') where kind = 'txn.synced'),
          'ok/' || timestamptz '2027-03-08T19:00:00+10:00'::text, 'a successful pull with nothing new keeps the bank feed alive');
select nudge.tick('2027-03-08T20:00:00+10:00');
select is((select count(*) from nudge.sent where rule_key = 'N14' and slot = '2027-03-08 txn.synced'), 0::bigint,
          'N14 is quiet while the pull runs, 57 hours after the last new row');
select nudge.tick('2027-03-10T20:00:00+10:00');
select is((select count(*) from nudge.sent where rule_key = 'N14' and slot = '2027-03-10 txn.synced'), 1::bigint,
          'N14 fires when the pull itself has been silent 48 hours (known-bad for a stopped pull)');
update ops.setting set value = '2027-03-10T10:30:00.000Z' where key = 'pocketsmith_last_pull';
select nudge.tick('2027-03-10T20:31:00+10:00');
select is((select acted_at from nudge.sent where rule_key = 'N14' and slot = '2027-03-10 txn.synced'), timestamptz '2027-03-10T20:30:00+10:00',
          'a successful pull after the alert acts on it');
delete from ops.setting where key = 'pocketsmith_last_pull';

-- A feed row dated today is spending from the moment it is delivered, not from noon.
select pg_temp.phone('pay.tapped', '2027-03-15T08:10:00+10:00', '{"merchant":"7-Eleven","amount":"$14.50"}') as nocard_tap \gset
select pg_temp.feed(8101, 'Credit Card #7693', -14.50, '7-ELEVEN 2234', '2027-03-15', true, '2027-03-15T08:15:00+10:00');
select pg_temp.feed(8102, 'Credit Card #7693', -31.00, 'AMAZON AU', '2027-03-15', true, '2027-03-15T08:15:00+10:00');
select is((select count(*) from pg_temp.txn('2027-03-15', '2027-03-15', '2027-03-15T09:00:00+10:00')), 2::bigint,
          'feed rows dated today and delivered at 8:15 are on Money at 9:00');
select is((select state || '/' || confirmed || '/' || cardinality(sources) from pg_temp.txn('2027-03-15', '2027-03-15', '2027-03-15T09:00:00+10:00') where amount = 14.50), 'pending/true/2',
          'the 8:10 tap is confirmed by the 8:15 feed row at 9:00');
select is((select account || '/' || card from pg_temp.txn('2027-03-15', '2027-03-15', '2027-03-15T09:00:00+10:00') where amount = 14.50), 'nab/Credit Card #7693',
          'a tap with no card belongs to the default card and matches the NAB feed row');
select is((select at from money.sightings where event_id = :'feedonly'), timestamptz '2027-03-01T04:00:00+10:00',
          'a feed row''s sighting time is the ledger''s stamp, 4am on the bank''s date');

-- A pending row that posts under a new PocketSmith id counts once.
select pg_temp.feed(8001, 'Credit Card #7693', -49.00, 'PENDING - Dominos Estore', '2027-03-10', true, '2027-03-10T08:15:00+10:00') as dom_pending \gset
select is((select state from pg_temp.txn('2027-03-10', '2027-03-10', '2027-03-11T08:00:00+10:00')), 'pending', 'a pending row is a pending purchase');
select pg_temp.feed(8002, 'Credit Card #7693', -49.00, 'DOMINOS ESTORE NORTHSIDE AUS', '2027-03-10', false, '2027-03-12T07:00:00+10:00') as dom_posted \gset
select is((select count(*) from pg_temp.txn('2027-03-10', '2027-03-10', '2027-03-12T08:00:00+10:00')), 1::bigint,
          'the posted row under a new id absorbs the pending row (known-bad for the id-only match)');
select is((select state || '/' || cardinality(sources) from pg_temp.txn('2027-03-10', '2027-03-10', '2027-03-12T08:00:00+10:00')), 'posted/2',
          'the purchase is posted and carries both feed rows');
select ok((select sources @> array[:'dom_pending'::uuid, :'dom_posted'::uuid] from pg_temp.txn('2027-03-10', '2027-03-10', '2027-03-12T08:00:00+10:00')),
          'sources are the pending and the posted ids');
select is((select id from pg_temp.txn('2027-03-10', '2027-03-10', '2027-03-12T08:00:00+10:00')), :'dom_posted'::uuid, 'the purchase is keyed by its posted row');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select count(*) from jsonb_array_elements(app.money_summary('2027-03-12T20:00:00+10:00') -> 'latest') l where (l ->> 'amount')::numeric = 49),
          1::bigint, 'Money lists the one purchase once after it posts');
reset role;
-- Two different purchases for the same amount on the same day stay two.
select pg_temp.feed(8003, 'Credit Card #7693', -5.00, 'PENDING - Cafe One', '2027-03-11', true, '2027-03-11T08:15:00+10:00');
select pg_temp.feed(8004, 'Credit Card #7693', -5.00, 'CAFE ONE', '2027-03-11', false, '2027-03-13T07:00:00+10:00');
select pg_temp.feed(8005, 'Credit Card #7693', -5.00, 'CAFE TWO', '2027-03-11', false, '2027-03-13T07:00:00+10:00');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-03-11', '2027-03-11', '2027-03-13T08:00:00+10:00')), '2/10.00',
          'one posted row absorbs one pending row; the second posted row is its own purchase');
-- A row that posted under its own id already had its pending version: it does
-- not absorb a second purchase for the same amount.
select pg_temp.feed(8021, 'Credit Card #7693', -7.00, 'PENDING - Juice Bar', '2027-04-06', true, '2027-04-06T10:00:00+10:00');
select pg_temp.feed(8022, 'Credit Card #7693', -7.00, 'PENDING - Juice Bar', '2027-04-06', true, '2027-04-06T12:00:00+10:00');
select pg_temp.feed(8022, 'Credit Card #7693', -7.00, 'JUICE BAR', '2027-04-06', false, '2027-04-07T07:00:00+10:00');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-04-06', '2027-04-06', '2027-04-07T08:00:00+10:00')), '2/14.00',
          'a row that posted under its own id does not swallow a second purchase (known-bad for the absorb rule)');
-- A posted row delivered before a pending row cannot be its later version.
select pg_temp.feed(8031, 'Credit Card #7693', -12.00, 'SUSHI TRAIN', '2027-04-08', false, '2027-04-09T07:00:00+10:00');
select pg_temp.feed(8032, 'Credit Card #7693', -12.00, 'PENDING - SUSHI TRAIN', '2027-04-09', true, '2027-04-09T12:00:00+10:00');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-04-08', '2027-04-09', '2027-04-09T13:00:00+10:00')), '2/24.00',
          'yesterday''s posted purchase is not today''s pending one');
-- As of a moment, Money holds only what was delivered by then.
select pg_temp.feed(8041, 'Credit Card #7693', -9.00, 'PENDING - BAKERY', '2027-04-12', true, '2027-04-12T10:00:00+10:00');
select is((select count(*) from pg_temp.txn('2027-04-12', '2027-04-12', '2027-04-12T09:00:00+10:00')), 0::bigint,
          'a feed row is not on Money before it was delivered, so a replay is honest');
select is((select count(*) from pg_temp.txn('2027-04-12', '2027-04-12', '2027-04-12T10:00:00+10:00')), 1::bigint,
          'and is on Money from the minute it was');
-- verify:money: a pending row older than 7 days with no posted twin fails.
select is(ops.verify_money('2027-03-13T08:00:00+10:00') ->> 'verdict', 'PASS', 'verify:money passes with every pending row absorbed');
-- The hold is delivered on 1 March and again, still pending, on 8 March.
select pg_temp.feed(8006, 'Credit Card #7693', -15.00, 'PENDING - HOLD', '2027-03-01', true, '2027-03-01T08:00:00+10:00');
select pg_temp.feed(8006, 'Credit Card #7693', -15.00, 'PENDING - HOLD', '2027-03-01', true, '2027-03-08T08:00:00+10:00') as hold \gset
select is(ops.verify_money('2027-03-13T08:00:00+10:00') ->> 'verdict', 'FAIL', 'a pending row older than 7 days, sighted again this week, fails verify:money');
select is(ops.verify_money('2027-03-13T08:00:00+10:00') -> 'detail' -> 'pending_over_7_days', '1'::jsonb, 'the stale pending row is counted');
select is((select state from pg_temp.txn('2027-03-01', '2027-03-01', '2027-03-13T08:00:00+10:00') where amount = 15), 'pending',
          'a hold sighted again inside 7 days is still pending spending');
-- Seven days after its last sighting, never posted: the bank released it.
select is((select state from pg_temp.txn('2027-03-01', '2027-03-01', '2027-03-16T08:00:00+10:00') where amount = 15), 'released',
          'a hold not sighted for 7 days and never posted is released');
select is((select review from money.txn_all(date '2027-03-01', date '2027-03-01', timestamptz '2027-03-16T08:00:00+10:00') where amount = 15), 'released, check',
          'a released hold is marked for a check');
select is(ops.verify_money('2027-03-16T08:00:00+10:00') ->> 'verdict', 'PASS',
          'verify:money passes on a released hold after the fixed horizon (known-bad for failing it for 33 nights)');
select is(ops.verify_money('2027-03-16T08:00:00+10:00') -> 'detail' -> 'released_holds', '1'::jsonb, 'the released hold is named in the detail');
select to_jsonb(sum(amount)) as mar16_spent from pg_temp.txn('2027-03-01', '2027-03-16', '2027-03-16T08:00:00+10:00') where state in ('seen', 'pending', 'posted') \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select count(*) from jsonb_array_elements(app.money_summary('2027-03-16T08:00:00+10:00') -> 'findings') f
            where f ->> 'kind' = 'released_hold' and f ->> 'id' = :'hold'), 1::bigint, 'Money lists the released hold as a finding');
select is((select l ->> 'review' from jsonb_array_elements(app.money_summary('2027-03-16T08:00:00+10:00') -> 'latest') l where l ->> 'id' = :'hold'), 'released, check',
          'the latest list shows the released hold with its check');
select is(app.money_summary('2027-03-16T08:00:00+10:00') -> 'month' -> 'spent', :'mar16_spent'::jsonb, 'the month total leaves the released hold out');
select ok(not exists (select 1 from jsonb_array_elements(app.money_summary('2027-03-16T08:00:00+10:00') -> 'latest') l
                       where l ->> 'id' = :'hold' and l ->> 'state' in ('seen', 'pending', 'posted')), 'the released hold is not listed as spending');
reset role;
select is(ops.verify_money('2027-03-05T08:00:00+10:00') ->> 'verdict', 'PASS', 'inside 7 days the same pending row is fine');

-- The equal-and-opposite transfer rule never takes a real purchase.
-- Save to Spend, flagged by PocketSmith; a haircut on the card for the same amount the next day.
select pg_temp.feed(9001, 'Save account',  -45.00, 'Transfer to Spend',  '2027-03-20', false, '2027-03-21T07:00:00+10:00', true);
select pg_temp.feed(9002, 'Spend account',  45.00, 'Transfer from Save', '2027-03-20', false, '2027-03-21T07:00:00+10:00', true);
select pg_temp.feed(9003, 'Credit Card #7693', -45.00, 'SQ *CORNER BARBERS', '2027-03-21', false, '2027-03-22T07:00:00+10:00');
select is((select count(*) || '/' || max(merchant) from pg_temp.txn('2027-03-20', '2027-03-21', '2027-03-22T08:00:00+10:00')), '1/SQ *CORNER BARBERS',
          'a card purchase matching a flagged transfer is still a purchase (known-bad for the loose pair rule)');
-- A bet on the Spend account, and a flagged Save credit for the same amount two days earlier.
select pg_temp.feed(9004, 'Spend account', -30.00, 'SPORTSBET', '2027-03-22', false, '2027-03-23T07:00:00+10:00');
select pg_temp.feed(9005, 'Save account',   30.00, 'Transfer',  '2027-03-20', false, '2027-03-21T07:00:00+10:00', true);
select is((select watched from pg_temp.txn('2027-03-22', '2027-03-22', '2027-03-23T08:00:00+10:00')), 'betting',
          'a bet on a deposit account is counted and watched, not neutralised by an explained credit');
-- Two shops for the same amount, one unexplained credit elsewhere: a known merchant is never a transfer leg.
select pg_temp.feed(9006, 'Spend account', -118.85, 'WOOLWORTHS 1000',     '2027-03-23', false, '2027-03-24T07:00:00+10:00');
select pg_temp.feed(9007, 'Spend account', -118.85, 'WOOLWORTHS/CNR MAIN ST', '2027-03-23', false, '2027-03-24T07:00:00+10:00');
select pg_temp.feed(9008, 'Save account',   118.85, 'Savings top up',       '2027-03-24', false, '2027-03-25T07:00:00+10:00');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-03-23', '2027-03-23', '2027-03-25T08:00:00+10:00')), '2/237.70',
          'two grocery shops stay two purchases whatever credit lands elsewhere');
-- A credit paired only with an explained debit stays a credit (so it can still be a refund).
select pg_temp.feed(9009, 'Spend account',  1352.00, 'Direct Credit EMPLOYER PTY LTD', '2027-03-25', false, '2027-03-26T07:00:00+10:00');
select pg_temp.feed(9010, 'Save account',  -1352.00, 'Transfer to CommBank',          '2027-03-25', false, '2027-03-26T07:00:00+10:00', true);
select is((select excluded_as from money.txn_all(date '2027-03-25', date '2027-03-25', timestamptz '2027-03-26T08:00:00+10:00') where merchant ~* 'employer'), 'credit',
          'a pay credit is a credit, not a transfer');
-- The investment account is never spending.
select pg_temp.feed(9011, 'Commonwealth Direct Investment Account', -2000.00, 'COMMSEC', '2027-03-26', false, '2027-03-27T07:00:00+10:00');
select is((select excluded_as from money.txn_all(date '2027-03-26', date '2027-03-26', timestamptz '2027-03-27T08:00:00+10:00')), 'investment',
          'a debit on the investment account is excluded as investment');
select is((select count(*) from pg_temp.txn('2027-03-26', '2027-03-26', '2027-03-27T08:00:00+10:00')), 0::bigint, 'and is not a purchase');
-- An unflagged, unworded move between two deposit accounts is still a transfer, once.
select pg_temp.feed(9012, 'Spend account', -77.00, 'Osko payment to self', '2027-03-27', false, '2027-03-28T07:00:00+10:00');
select pg_temp.feed(9013, 'Smart Access',   77.00, 'Osko from self',       '2027-03-27', false, '2027-03-28T07:00:00+10:00');
select is((select string_agg(excluded_as, ',') from money.txn_all(date '2027-03-27', date '2027-03-27', timestamptz '2027-03-28T08:00:00+10:00')), 'transfer,transfer',
          'an equal and opposite pair of unexplained deposit legs is a transfer');
-- A card purchase at an unknown shop and a stray credit for the same amount: the card leg is never a transfer.
select pg_temp.feed(9014, 'Credit Card #7693', -60.00, 'SQ *ZZ STUDIO', '2027-03-29', false, '2027-03-30T07:00:00+10:00');
select pg_temp.feed(9015, 'Save account',       60.00, 'Osko from a friend', '2027-03-29', false, '2027-03-30T07:00:00+10:00');
select is((select string_agg(merchant, ',') from pg_temp.txn('2027-03-29', '2027-03-29', '2027-03-30T08:00:00+10:00') where account = 'nab'), 'SQ *ZZ STUDIO',
          'a card purchase is never one leg of a transfer (known-bad for the loose pair rule)');

-- Spend on the Westpac card after its last day is a finding on Money.
select pg_temp.feed(9101, 'Altitude Qantas Black Card', -39.99, 'ACME INSURANCE', '2027-03-28', false, '2027-03-29T07:00:00+10:00');
select pg_temp.feed(9102, 'Altitude Qantas Black Card', -12.00, 'OLD WESTPAC SHOP', '2026-12-05', false, '2026-12-06T07:00:00+10:00');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select count(*)::int from jsonb_array_elements(app.money_summary('2027-03-29T20:00:00+10:00') -> 'findings') f where f ->> 'kind' = 'westpac_spend'), 1,
          'a Westpac purchase after 9 December is a finding');
select is((select f ->> 'kind' || '|' || (f ->> 'amount') from jsonb_array_elements(app.money_summary('2027-03-29T20:00:00+10:00') -> 'findings') f where f ->> 'kind' = 'westpac_spend'), 'westpac_spend|39.99',
          'the finding names the purchase');
select alike((select f ->> 'text' from jsonb_array_elements(app.money_summary('2027-03-29T20:00:00+10:00') -> 'findings') f where f ->> 'kind' = 'westpac_spend'), '$39.99 on the Westpac card on 28 Mar.%',
          'the finding reads as a sentence');
select is(jsonb_array_length(app.money_summary('2026-12-08T20:00:00+10:00') -> 'findings'), 0, 'Westpac spend before its last day is not a finding');
select is(app.money_summary('2026-12-08T20:00:00+10:00') ->> 'default_card', 'nab', 'Money says which card is the default');
reset role;

-- ---------------------------------------------------------------------------
-- The second fix pass. Fixtures live in May 2027.

-- A tap whose card the phone cannot read pairs with a feed row on any of his
-- accounts. The default card is a preference, never a filter.
select pg_temp.phone('pay.tapped', '2027-05-03T10:00:00+10:00', '{"raw":"COLES KENMORE $20.00","merchant":"COLES KENMORE","amount":"$20.00"}') as m_tap \gset
select pg_temp.feed(11001, 'Spend account', -20.00, 'COLES KENMORE', '2027-05-03', false, '2027-05-04T07:15:00+10:00') as m_feed \gset
select is((select count(*) || '/' || sum(amount) || '/' || max(state) || '/' || max(account) from pg_temp.txn('2027-05-03', '2027-05-03', '2027-05-04T09:00:00+10:00')),
          '1/20.00/posted/ubank', 'a tap with no card and a ubank feed row are one purchase (known-bad for the default card as a filter)');
select ok(exists (select 1 from pg_temp.txn('2027-05-03', '2027-05-03', '2027-05-04T09:00:00+10:00') where sources @> array[:'m_tap'::uuid, :'m_feed'::uuid]),
          'the purchase carries the tap and the feed row');
select is((select account from money.sightings where event_id = :'m_tap'), 'nab', 'the unreadable tap still shows on the default card until a feed row says otherwise');
select is((select account_guessed from money.sightings where event_id = :'m_tap'), true, 'the sighting says its card was guessed');
-- With a row on the default card too, the default card wins and the other row stays its own purchase.
select pg_temp.phone('pay.tapped', '2027-05-04T12:00:00+10:00', '{"merchant":"BAKERS DELIGHT","amount":"$11.40"}') as m_tap2 \gset
select pg_temp.feed(11002, 'Credit Card #7693', -11.40, 'BAKERS DELIGHT KENMORE', '2027-05-04', false, '2027-05-05T07:15:00+10:00') as m_nab \gset
select pg_temp.feed(11003, 'Spend account',     -11.40, 'BAKERS DELIGHT KENMORE', '2027-05-04', false, '2027-05-05T07:15:00+10:00');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-05-04', '2027-05-04', '2027-05-05T09:00:00+10:00')), '2/22.80',
          'two feed rows on two accounts are two purchases; the tap joins one');
select ok(exists (select 1 from pg_temp.txn('2027-05-04', '2027-05-04', '2027-05-05T09:00:00+10:00') where id = :'m_nab' and sources @> array[:'m_tap2'::uuid]),
          'the tap joins the row on the default card');
-- On another account a different shop is a different purchase.
select pg_temp.phone('pay.tapped', '2027-05-05T12:00:00+10:00', '{"merchant":"KMART KENMORE","amount":"$13.00"}');
select pg_temp.feed(11004, 'Spend account', -13.00, 'OFFICEWORKS', '2027-05-05', false, '2027-05-06T07:15:00+10:00');
select is((select count(*) from pg_temp.txn('2027-05-05', '2027-05-05', '2027-05-06T09:00:00+10:00')), 2::bigint,
          'a guessed card pairs across accounts only where the merchant agrees');
-- An alert from another bank pairs with the unreadable tap.
select pg_temp.phone('pay.tapped', '2027-05-06T09:00:00+10:00', '{"merchant":"7-Eleven","amount":"$6.20"}');
select pg_temp.phone('bank.notified', '2027-05-06T09:00:40+10:00', '{"app":"ubank","raw":"You spent $6.20 at 7-ELEVEN KENMORE with your ubank card."}');
select is((select count(*) || '/' || max(account) from pg_temp.txn('2027-05-06', '2027-05-06', '2027-05-06T10:00:00+10:00')), '1/ubank',
          'a ubank alert and a tap with no card are one purchase, on ubank');

-- One leg flagged as a transfer, the other not.
select pg_temp.feed(11101, 'Spend account', -200.00, 'OSKO PAYMENT D NGUYEN', '2027-05-10', false, '2027-05-10T10:15:00+10:00', false) as m_osko \gset
select pg_temp.feed(11102, 'Smart Access',   200.00, 'OSKO PAYMENT D NGUYEN', '2027-05-10', false, '2027-05-10T10:15:00+10:00', true);
select is((select count(*) from pg_temp.txn('2027-05-10', '2027-05-10', '2027-05-11T09:00:00+10:00')), 0::bigint,
          'a move to his own name with only one leg flagged is a transfer (known-bad for the asymmetric flag)');
select is((select excluded_as from money.txn_all(date '2027-05-10', date '2027-05-10', timestamptz '2027-05-11T09:00:00+10:00') where id = :'m_osko'), 'transfer',
          'the unflagged leg is excluded as a transfer');
select pg_temp.feed(11103, 'Spend account', -175.00, 'PAYID JANE CITIZEN', '2027-05-12', false, '2027-05-12T10:15:00+10:00', false) as m_payid \gset
select pg_temp.feed(11104, 'Smart Access',   175.00, 'Transfer in',        '2027-05-13', false, '2027-05-13T10:15:00+10:00', true);
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-05-12', '2027-05-13', '2027-05-14T09:00:00+10:00')), '1/175.00',
          'without an own-account payee the unflagged leg stays spending');
select is((select review from money.txn_all(date '2027-05-12', date '2027-05-12', timestamptz '2027-05-14T09:00:00+10:00') where id = :'m_payid'), 'check: transfer or spend?',
          'and is marked for review rather than decided silently');
select is(money.is_own_transfer_payee('OSKO PAYMENT D NGUYEN'), true, 'an OSKO payment to his name is an own-account payee');
select is(money.is_own_transfer_payee('Transfer to Save account'), true, 'a transfer to one of his account titles is an own-account payee');
select is(money.is_own_transfer_payee('PAYID JANE CITIZEN'), false, 'a PayID to someone else is not');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select alike((select f ->> 'text' from jsonb_array_elements(app.money_summary('2027-05-14T09:00:00+10:00') -> 'findings') f
               where f ->> 'kind' = 'transfer_or_spend' and f ->> 'id' = :'m_payid'), 'Check: transfer or spend? $175.00 from Spend account on 12 May%',
             'Money lists it as "check: transfer or spend?"');
reset role;
-- Both legs flagged: a third, unrelated row for the same amount is not marked.
select pg_temp.feed(11105, 'Save account',  -66.00, 'Transfer to Spend',   '2027-05-15', false, '2027-05-15T10:15:00+10:00', true);
select pg_temp.feed(11106, 'Spend account',  66.00, 'Transfer from Save',  '2027-05-15', false, '2027-05-15T10:15:00+10:00', true);
select pg_temp.feed(11107, 'Smart Access',  -66.00, 'OSKO PAYMENT J CITIZEN', '2027-05-15', false, '2027-05-15T10:15:00+10:00');
select is((select count(*) || '/' || coalesce(max(review), 'none') from money.txn_all(date '2027-05-15', date '2027-05-15', timestamptz '2027-05-16T09:00:00+10:00') where excluded_as is null),
          '1/none', 'a flagged pair takes no third leg');

-- A pending row and its posted twin in the same pull count once.
select pg_temp.feed(11201, 'Credit Card #7693', -49.00, 'PENDING - Dominos Estore', '2027-05-18', true,  '2027-05-19T07:15:00+10:00');
select pg_temp.feed(11202, 'Credit Card #7693', -49.00, 'DOMINOS ESTORE KENMORE AUS', '2027-05-18', false, '2027-05-19T07:15:00+10:00');
select is((select count(*) || '/' || sum(amount) || '/' || max(state) from pg_temp.txn('2027-05-18', '2027-05-18', '2027-05-19T09:00:00+10:00')), '1/49.00/posted',
          'a pending row and its posted twin delivered together count once (known-bad for the first-seen guard)');
-- The merchant floor: a different merchant for the same amount is a different purchase.
select pg_temp.feed(11203, 'Credit Card #7693', -10.00, 'PENDING - GOOGLE ONE', '2027-05-20', true,  '2027-05-20T10:15:00+10:00');
select pg_temp.feed(11204, 'Credit Card #7693', -10.00, 'SQ *CORNER CAFE',      '2027-05-21', false, '2027-05-22T07:15:00+10:00');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-05-20', '2027-05-21', '2027-05-22T09:00:00+10:00')), '2/20.00',
          'Google One pending is never absorbed by a cafe for the same amount (known-bad for no merchant floor)');
select is(money.merchant_floor('PENDING - Dominos Estore', 'DOMINOS ESTORE KENMORE AUS'), true, 'the floor: same first word');
select is(money.merchant_floor('PENDING - UBER EATS', 'UBER *EATS'), true, 'the floor: the same map keyword');
select is(money.merchant_floor('GOOGLE ONE', 'SQ *CORNER CAFE'), false, 'the floor: nothing shared');

-- ---------------------------------------------------------------------------
-- The third fix pass. Fixtures live in June 2027.

-- Pending rows and posted twins are paired as a whole. Two $5.50 coffees on
-- consecutive days, each posted row dated the day after its purchase and
-- delivered with the next day's pending row.
select pg_temp.feed(12001, 'Credit Card #7693', -5.50, 'PENDING - SQ *CORNER CAFE', '2027-06-07', true,  '2027-06-08T07:15:00+10:00');
select pg_temp.feed(12002, 'Credit Card #7693', -5.50, 'PENDING - SQ *CORNER CAFE', '2027-06-08', true,  '2027-06-09T07:15:00+10:00');
select pg_temp.feed(12003, 'Credit Card #7693', -5.50, 'SQ *CORNER CAFE BRISBANE',  '2027-06-08', false, '2027-06-09T07:15:00+10:00');
select pg_temp.feed(12004, 'Credit Card #7693', -5.50, 'SQ *CORNER CAFE BRISBANE',  '2027-06-09', false, '2027-06-10T07:15:00+10:00');
select is((select count(*) || '/' || sum(amount) || '/' || string_agg(state, ',' order by day_key) from pg_temp.txn('2027-06-01', '2027-06-20', '2027-06-10T09:00:00+10:00')),
          '2/11.00/posted,posted', 'two daily coffees are two purchases, $11 (known-bad for greedy twin pairing)');
select is((select count(*) || '/' || sum(amount) || '/' || count(*) filter (where state = 'released') from pg_temp.txn('2027-06-01', '2027-06-20', '2027-06-17T09:00:00+10:00')),
          '2/11.00/0', 'a week later no coffee is a released hold');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select count(*)::int from jsonb_array_elements(app.money_summary('2027-06-17T09:00:00+10:00') -> 'findings') f where f ->> 'kind' = 'released_hold'), 0,
          'and Money lists no false released hold');
reset role;
-- The pairing itself: the most pairs, then the least cost, the same every run.
select is((select count(*) from money.pair_twins(null)), 0::bigint, 'pair_twins with no candidates pairs nothing');
select is((select count(*) from money.pair_twins('[]'::jsonb)), 0::bigint, 'pair_twins with an empty list pairs nothing');
select is((select string_agg(left(pending_id::text, 1) || left(posted_id::text, 1), ',' order by pending_id) from money.pair_twins(
             '[{"p":"10000000-0000-0000-0000-000000000000","q":"a0000000-0000-0000-0000-000000000000","c":1,"po":1,"qo":1},
               {"p":"10000000-0000-0000-0000-000000000000","q":"b0000000-0000-0000-0000-000000000000","c":2,"po":1,"qo":2},
               {"p":"20000000-0000-0000-0000-000000000000","q":"a0000000-0000-0000-0000-000000000000","c":0,"po":2,"qo":1}]'::jsonb)),
          '1b,2a', 'the first row gives up its nearest twin so the second can pair (re-pairing)');
select is((select string_agg(left(pending_id::text, 1) || left(posted_id::text, 1), ',' order by pending_id) from money.pair_twins(
             '[{"p":"10000000-0000-0000-0000-000000000000","q":"a0000000-0000-0000-0000-000000000000","c":5,"po":1,"qo":1},
               {"p":"10000000-0000-0000-0000-000000000000","q":"b0000000-0000-0000-0000-000000000000","c":1,"po":1,"qo":2},
               {"p":"20000000-0000-0000-0000-000000000000","q":"a0000000-0000-0000-0000-000000000000","c":1,"po":2,"qo":1},
               {"p":"20000000-0000-0000-0000-000000000000","q":"b0000000-0000-0000-0000-000000000000","c":5,"po":2,"qo":2}]'::jsonb)),
          '1b,2a', 'of two full pairings the cheaper wins');
select is((select string_agg(left(pending_id::text, 1) || left(posted_id::text, 1), ',' order by pending_id) from money.pair_twins(
             '[{"p":"10000000-0000-0000-0000-000000000000","q":"a0000000-0000-0000-0000-000000000000","c":1,"po":1,"qo":1},
               {"p":"20000000-0000-0000-0000-000000000000","q":"a0000000-0000-0000-0000-000000000000","c":0,"po":2,"qo":1}]'::jsonb)),
          '2a', 'one posted row pairs once, with the cheaper pending row');

-- A tap or alert with no readable amount is not a purchase on Money.
select pg_temp.phone('pay.tapped', '2027-06-12T10:00:00+10:00', '{"raw":"Woolworths","merchant":"Woolworths","amount":""}') as u_tap \gset
select is((select amount from money.sightings where event_id = :'u_tap'), null::numeric, 'the tap has no amount');
select pg_temp.phone('pay.tapped', '2027-06-12T11:00:00+10:00', '{"merchant":"BAKERS DELIGHT","amount":"$7.00"}');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select count(*)::int from jsonb_array_elements(app.money_summary('2027-06-12T12:00:00+10:00') -> 'latest') l where l -> 'amount' = 'null'::jsonb or l ->> 'amount' is null), 0,
          'Money''s latest list has no row without an amount (known-bad for unreadable taps on Money)');
select is(app.money_summary('2027-06-12T12:00:00+10:00') -> 'today' ->> 'count', '1', 'today counts the readable tap only');
select is(app.money_summary('2027-06-12T12:00:00+10:00') -> 'today' ->> 'spent', '7.00', 'today''s total is the readable tap');
reset role;
select ok(exists (select 1 from money.txn_all(date '2027-06-12', date '2027-06-12', timestamptz '2027-06-12T12:00:00+10:00') where id = :'u_tap' and amount is null),
          'the unreadable tap is still a sighting to judge');

-- Neds with a city, company or processor around it is the bookmaker.
select is(money.category_of('NEDS MELBOURNE AU'), 'betting', 'NEDS with a city and country is betting (known-bad for no place noise)');
select is(money.category_of('NEDS BRISBANE'), 'betting', 'NEDS with a city is betting');
select is(money.category_of('Neds Pty Ltd Melbourne'), 'betting', 'Neds with company words and a city is betting');
select is(money.category_of('NEDS*BET'), 'betting', 'NEDS*BET is betting');
select is(money.category_of('PAYPAL *NEDS'), 'betting', 'Neds through PayPal is betting');
select is(money.category_of('NEDS BUTCHER MELBOURNE'), null, 'a butcher in Melbourne is still not betting');
select ok((select count(*) >= 10 from money.merchant_noise where kind = 'place'), 'the noise words are rows, not code');

-- Brand aliases: a tap name and a bank descriptor for one brand pass the floor.
select is(money.merchant_floor('Macca''s', 'MCDONALDS KENMORE'), true, 'the floor: Macca''s is McDonald''s');
select is(money.merchant_floor('McDonald''s', 'MCDONALDS 0123 TOOWONG'), true, 'the floor: McDonald''s is MCDONALDS');
select is(money.merchant_floor('GYG', 'GUZMAN Y GOMEZ TOOWONG'), true, 'the floor: GYG is Guzman y Gomez');
select is(money.merchant_floor('Uber Eats', 'UBER *EATS'), true, 'the floor: Uber Eats is UBER *EATS');
select is(money.merchant_floor('Woolies', 'WOOLWORTHS 1234 TOOWONG'), true, 'the floor: Woolies is Woolworths');
select is(money.merchant_floor('Macca''s', 'HUNGRY JACKS KENMORE'), false, 'the floor: Macca''s is not Hungry Jack''s');
select is(money.merchant_brand_of('UBER *TRIP HELP.UBER.COM'), null, 'an Uber ride names no Uber Eats brand');
select pg_temp.phone('pay.tapped', '2027-06-14T12:00:00+10:00', '{"raw":"Macca''s $12.00","merchant":"Macca''s","amount":"$12.00"}');
select pg_temp.feed(12101, 'Spend account', -12.00, 'MCDONALDS KENMORE', '2027-06-14', false, '2027-06-15T07:15:00+10:00');
select is((select count(*) || '/' || sum(amount) || '/' || max(account) from pg_temp.txn('2027-06-14', '2027-06-14', '2027-06-15T09:00:00+10:00')), '1/12.00/ubank',
          'a Macca''s tap with no card and a MCDONALDS row on ubank are one purchase (known-bad for no brand alias)');
select pg_temp.phone('pay.tapped', '2027-06-16T12:00:00+10:00', '{"merchant":"Macca''s","amount":"$9.00"}');
select pg_temp.feed(12102, 'Spend account', -9.00, 'HUNGRY JACKS KENMORE', '2027-06-16', false, '2027-06-17T07:15:00+10:00');
select is((select count(*) from pg_temp.txn('2027-06-16', '2027-06-16', '2027-06-17T09:00:00+10:00')), 2::bigint,
          'a Macca''s tap and a Hungry Jack''s row on another account stay two purchases');
select ok((select count(*) >= 10 from money.merchant_brand), 'the brand aliases are rows, not code');

-- ---------------------------------------------------------------------------
-- The fourth fix pass. Fixtures live in July 2027.

-- The brand phrases: McDonald alone is a surname.
select is(money.merchant_brand_of('MCDONALD JONES HOMES'), null, 'a builder named McDonald is not McDonald''s (known-bad for the bare surname phrase)');
select is(money.merchant_floor('Macca''s', 'MCDONALD JONES HOMES'), false, 'the floor: Macca''s is not McDonald Jones Homes');
select is(money.merchant_brand_of('RONALD MCDONALD HOUSE CHARITIES'), null, 'a charity named for Ronald McDonald is not McDonald''s');
select is(money.merchant_brand_of('MCDONALD S TOOWONG'), 'mcdonalds', 'MCDONALD S (an apostrophe read as a space) is still McDonald''s');
select is(money.merchant_brand_of('McDonald’s Toowong'), 'mcdonalds', 'a curly apostrophe is dropped');
select ok((select count(*) >= 2 from money.merchant_brand_except), 'the brand exceptions are rows, not code');

-- A vape tap with no readable amount: in no dollar total, but counted in
-- watched as unmeasured. Unmeasured is never a pass.
select pg_temp.phone('pay.tapped', '2027-07-06T10:00:00+10:00', '{"raw":"VAPE SHOP KENMORE","merchant":"VAPE SHOP KENMORE","amount":""}') as u_vape \gset
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000d0d0","role":"authenticated"}';
select is((select w ->> 'count' || '/' || coalesce(w ->> 'month_total', 'null') || '/' || (w ->> 'tier') || '/' || (w ->> 'note')
             from jsonb_array_elements(app.money_summary('2027-07-06T12:00:00+10:00') -> 'watched') w where w ->> 'category' = 'tobacco_vaping'),
          '1/null/unmeasured/amount unreadable',
          'a vape tap with no amount is in watched with no total (known-bad for leaving it off Money)');
select is((select w -> 'unreadable_ids' from jsonb_array_elements(app.money_summary('2027-07-06T12:00:00+10:00') -> 'watched') w where w ->> 'category' = 'tobacco_vaping'),
          jsonb_build_array(:'u_vape'::uuid), 'the watched row names the tap, so it opens');
select is(app.money_summary('2027-07-06T12:00:00+10:00') -> 'today' ->> 'spent', '0', 'the tap is in no dollar total');
select is(app.money_summary('2027-07-06T12:00:00+10:00') -> 'today' ->> 'unreadable', '1', 'today counts it as unreadable');
select is(app.money_summary('2027-07-06T12:00:00+10:00') -> 'month' ->> 'unreadable', '1', 'the month counts it as unreadable');
reset role;
-- The bank's row measures it: one purchase, the bank's amount.
select pg_temp.feed(13001, 'Credit Card #7693', -32.00, 'VAPE SHOP KENMORE', '2027-07-06', false, '2027-07-07T07:15:00+10:00') as u_vape_feed \gset
set local role authenticated;
select is((select w ->> 'count' || '/' || (w ->> 'month_total') || '/' || (w ->> 'tier')
             from jsonb_array_elements(app.money_summary('2027-07-07T12:00:00+10:00') -> 'watched') w where w ->> 'category' = 'tobacco_vaping'),
          '1/32.00/measured', 'once the bank posts it, the watched total is the bank''s amount, counted once');
reset role;
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-07-06', '2027-07-06', '2027-07-07T12:00:00+10:00')), '1/32.00',
          'the unreadable tap joins the feed row (known-bad for counting it twice)');
select ok(exists (select 1 from money.txn_all(date '2027-07-06', date '2027-07-06', timestamptz '2027-07-07T12:00:00+10:00')
                   where id = :'u_vape_feed' and sources @> array[:'u_vape'::uuid]), 'the purchase carries the tap');
-- An alert within 3 minutes measures it too.
select pg_temp.phone('pay.tapped', '2027-07-08T10:00:00+10:00', '{"merchant":"VAPE KING","amount":""}');
select pg_temp.phone('bank.notified', '2027-07-08T10:00:40+10:00', '{"app":"NAB","raw":"You spent $25.00 at VAPE KING on your NAB card ending 5678"}');
select is((select count(*) || '/' || sum(amount) from pg_temp.txn('2027-07-08', '2027-07-08', '2027-07-08T11:00:00+10:00')), '1/25.00',
          'an unreadable tap and the alert for it are one purchase at the alert''s amount');
-- Another shop's row does not measure it.
select pg_temp.phone('pay.tapped', '2027-07-09T10:00:00+10:00', '{"merchant":"VAPE SHOP KENMORE","amount":""}');
select pg_temp.feed(13002, 'Credit Card #7693', -61.00, 'WOOLWORTHS JINDALEE', '2027-07-09', false, '2027-07-10T07:15:00+10:00');
select is((select count(*) || '/' || count(amount) from pg_temp.txn('2027-07-09', '2027-07-09', '2027-07-10T12:00:00+10:00')), '2/1',
          'an unreadable tap does not join a row at another shop');

-- The alarm's gap: one sleep-in and a weekend without an alarm are behaviour.
-- Tuesday 6 July, alarm 7:30; Wednesday sleep-in.
select pg_temp.phone('alarm.stopped', '2027-07-06T07:30:00+10:00', '{"label":"Wake"}');
select is((select status from ops.feed_health('2027-07-08T07:00:00+10:00') where kind = 'alarm.stopped'), 'ok',
          'one weekday sleep-in leaves the alarm feed ok (known-bad for the 26-hour gap)');
select ok(not coalesce((ops.verify_feeds('2027-07-08T07:00:00+10:00') -> 'detail' -> 'stale') @> '[{"kind":"alarm.stopped"}]', false),
          'verify:feeds does not call the alarm stale after one sleep-in');
select is((select status from ops.feed_health('2027-07-08T10:00:00+10:00') where kind = 'alarm.stopped'), 'stale',
          'two weekday mornings without an alarm stop make it stale');
select is((select silence from ops.feed_health('2027-07-08T10:00:00+10:00') where kind = 'alarm.stopped'), interval '2 days 02:30:00',
          'the silence shown is the real silence');
-- Friday 9 July, alarm 7:30; no alarm on the weekend.
select pg_temp.phone('alarm.stopped', '2027-07-09T07:30:00+10:00', '{"label":"Wake"}');
select is((select status from ops.feed_health('2027-07-12T09:00:00+10:00') where kind = 'alarm.stopped'), 'ok',
          'a weekend without an alarm leaves the feed ok (known-bad for a gap without rest days)');
select is((select status from ops.feed_health('2027-07-13T09:00:00+10:00') where kind = 'alarm.stopped'), 'ok',
          'a weekend and a Monday sleep-in are still ok');
select is((select status from ops.feed_health('2027-07-13T10:00:00+10:00') where kind = 'alarm.stopped'), 'stale',
          'a weekend and two weekday mornings without an alarm are stale');
select is((select status from ops.feed_health('2027-07-13T10:00:00+10:00') where kind = 'charger.connected'), 'stale',
          'a kind without rest days is judged on every day, as before');

-- Behaviour is not a regression. The heartbeat (DOS Config, DOS Morning, by
-- hand) and the app automations, once proven, stay proven; days without
-- Instagram or TikTok are the point.
select is(ops.setup_evidence('2027-04-20T10:00:00+10:00') -> 'heartbeat', 'true'::jsonb,
          'a heartbeat from the phone months ago still proves the pack checked in');
select pg_temp.phone('app.opened', '2027-04-01T09:00:00+10:00', '{"app":"instagram"}');
select is(ops.setup_evidence('2027-04-02T10:00:00+10:00') -> 'apps', 'false'::jsonb, 'one app automation alone does not prove the step');
select pg_temp.phone('app.opened', '2027-04-01T09:05:00+10:00', '{"app":"tiktok"}');
select is(ops.setup_evidence('2027-04-20T10:00:00+10:00') -> 'apps', 'true'::jsonb,
          'nineteen days off both apps does not un-prove the automations (known-bad for the 7-day window)');

-- ---------------------------------------------------------------------------
-- Calling functions and the schedules. The cron secret exists, is never shown,
-- and travels as x-ops-secret.
select throws_ok($$select ops.call_function('pull-pocketsmith')$$, 'P0001', 'functions_url is not set in ops.setting', 'call_function fails loudly without functions_url');
select throws_ok($$select ops.call_function('../evil')$$, 'P0001', null, 'call_function refuses a name that is not a function name');
select throws_ok($$select ops.call_rules()$$, 'P0001', null, 'call_rules still fails loudly without functions_url');
select is((select count(*) from ops.setting where key = 'ops_secret'), 1::bigint, 'the migration made one ops_secret');
select ok((select length(value) = 36 from ops.setting where key = 'ops_secret'), 'ops_secret is a generated uuid');
insert into ops.setting (key, value) values ('functions_url', 'http://127.0.0.1:9/functions/v1');
select ops.call_function('rules') as req \gset
select ok((select headers ? 'x-ops-secret' from net.http_request_queue where id = :'req'), 'call_function sends x-ops-secret');
select ok((select headers ->> 'x-ops-secret' = (select value from ops.setting where key = 'ops_secret') from net.http_request_queue where id = :'req'),
          'the header carries the ops_secret setting');
select is((select url from net.http_request_queue where id = :'req'), 'http://127.0.0.1:9/functions/v1/rules', 'the function is called by name');
select ops.call_function('pull-pocketsmith') as req2 \gset
select ok((select headers ? 'x-ops-secret' from net.http_request_queue where id = :'req2'), 'pull-pocketsmith is called with the secret too');
delete from ops.setting where key = 'ops_secret';
select throws_ok($$select ops.call_function('rules')$$, 'P0001', 'ops_secret is not set in ops.setting', 'call_function fails loudly without ops_secret (known-bad)');
insert into ops.setting (key, value) values ('ops_secret', 'short');
select throws_ok($$select ops.call_function('rules')$$, 'P0001', 'ops_secret is not set in ops.setting', 'a secret too short to be generated is refused');
update ops.setting set value = gen_random_uuid()::text where key = 'ops_secret';
delete from ops.setting where key = 'functions_url';
select is((select string_agg(n.nspname || '.' || p.proname, ',' order by n.nspname, p.proname)
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('app', 'ops', 'money', 'nudge', 'ledger', 'public') and p.prosrc ~ 'ops_secret'),
          'ops.call_function', 'in the database only ops.call_function reads ops_secret');
select is((select count(*) from cron.job where command ~ 'ops_secret'), 0::bigint, 'no schedule carries the secret');
select is((select schedule from cron.job where jobname = 'checks-nightly'), '0 17 * * *', 'the nightly checks run at 3am Brisbane');
select is((select schedule from cron.job where jobname = 'pocketsmith-every-3-hours'), '15 */3 * * *', 'PocketSmith is pulled every three hours');
select alike((select command from cron.job where jobname = 'pocketsmith-every-3-hours'), '%call_function(''pull-pocketsmith'')%', 'the pull calls the function by name');
select is((select schedule from cron.job where jobname = 'rules-every-minute'), '* * * * *', 'the rules tick is still every minute');

select * from finish();
rollback;
