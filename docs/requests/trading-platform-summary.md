# Request to the trading platform's build agent

From: David OS (a separate project) · Carried by David · 8 December 2026 · Draft for David to approve before he hands it over

## What is asked

Two things, both inside the trading platform. David OS builds neither and never writes to the trading platform.

### 1. A read-only daily summary

One owner-gated function or view that David OS can call every 30 minutes in waking hours. Build it on the platform's existing money canon so every figure has a single source there.

| Field | Meaning |
| --- | --- |
| `as_at` | When the figures were true, with offset |
| `book_value_aud`, `cash_aud` | Whole book and cash, in AUD |
| `open_positions` | Count, and for each: symbol, venue, side, opened, size, unrealised P&L in AUD, R at mark where a stop exists |
| `closed_stats` | n, win rate, average win and average loss in R, expectancy with its interval, as the platform already reports them |
| `costs_month_aud` | Commission plus holding costs this calendar month |
| `trades_since(cursor)` | id, symbol, side, opened, closed, R, P&L in AUD, venue. The cursor lets David OS ask only for what is new |
| `cgt_clocks` | Per parcel: the date it passes 12 months |
| `integrity` | Any failing check the platform wants a reader to know about |

Access: a key or role that can call this one function and nothing else.

Semantics David OS relies on: figures are the platform's own, never recomputed outside it. If a figure is unmeasured, return null and say why. David OS will show "unmeasured".

### 2. A parser for the new broker's confirmation emails

David is choosing between Pepperstone and CMC, with the decision due on 22 December. Once chosen, trades from that broker need to reach the platform the way Stake's do now. Sample confirmation emails come from the demo account.

## What David OS does with it

It adds the human side the platform does not see: whether he had slept, whether he was clean, his state before each trade, the morning go or no-go gate, and rule adherence. It joins those to the trades by id. It never advises and never places a trade.

## Not asked

- No write access, no schema changes requested beyond the one function.
- No change to the platform's objective, rulings or checks.
- Nothing here is urgent: David OS shows "unmeasured" for trading until this exists, and its trading desk is in its third slice, due 26 January.
