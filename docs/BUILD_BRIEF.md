# David OS: Build Brief for Claude Code

Version 0.2 · 8 December 2026 · Supersedes v0.1
"David OS" is a working name. David chooses the final name.

**What changed since v0.1**

- David's spending runs through credit cards, not Up. The money layer is rebuilt around three sightings of each purchase (section 9).
- Claude Code owns the whole build and its operation. Nothing is built in chat.
- Alerts come from the app only. No Telegram.
- The phone layer targets iOS 27, which adds bank-alert triggers and automations that ship inside shortcuts (section 8).
- Session one tests four platform bets on David's own phone before anything is designed around them (section 4).
- A coverage map ties every part of the spec to a slice and an input mechanism (section 19).

---

## 0. Read this first

**Who does what.** Claude Code builds, deploys, tests and maintains everything in this repository, and walks David through each step that needs his hands. David decides and does those steps. Claude in the Claude app is optional from here: a second opinion when David asks for one.

**The documents.**

| File | Holds |
| --- | --- |
| `CLAUDE.md` | Standing rules, loaded every session |
| `docs/SPEC.md` | What the product is and why, including who David is |
| `docs/BUILD_BRIEF.md` | This file: how to build it |
| `docs/RUNBOOK_DAVID.md` | Every step only David can do, with exact taps. When a step changes, change it there |
| `docs/STATUS.md` | Where things stand. Updated at the end of every session |
| `docs/OPEN_QUESTIONS.md` | Every open decision, each with a default |
| `docs/DECISIONS.md` | Decisions made, one line each |

Where the spec and this brief disagree, the spec wins on intent and this brief wins on mechanism. Tell David, then fix the one that lost.

**Hard boundaries.**

1. Never touch the Supabase projects `trading-platform` (ref `fzlxqlwhjrqdgvruakug`) or `finance-os` (ref `fpjwgmygthufjqtlpldw`), the Vercel projects `trading-platform-app`, `finance-os-saas`, `usa-trip` or `themepreview`, or the trading platform's repository. David OS gets its own Supabase project and its own Vercel project. All Supabase access from this repository is scoped to the David OS project (section 14).
2. Anything that costs money, creates an account or a project, or cannot be undone needs David's explicit go-ahead in that session.
3. No employer systems or employer data. Income features use David's own commission statements and his own counts.
4. No secrets in the repository, in logs or in the conversation. David types each secret into a prompt Claude cannot read (section 14).
5. No continuous location tracking, no recording of other people, and no capture of messages, mail or social notifications. Notification capture is limited to a named list of apps: his banks, Screen Time and food delivery.
6. The system reads money. It never moves it and never places a trade.

**Go-ahead rule.** David's standing rule is that nothing starts without his "go ahead" or "proceed". One go-ahead covers the deliverable named at the start of the session and nothing beyond it. Boundary 2 always needs its own ask.

**Done means served.** A feature is done when it has reached David's phone and produced a real ledger line, or a real nudge he acted on. Merged code that has served nothing is not done.

**Product count.** The README opens with three live numbers: days lived on the system, events per day (7-day average), nudges acted on (last 7 days). These are the only progress numbers reported to David. Commits, migrations and checks are not progress.

**Build cap.** During Chapter 1 (15 December to 26 January) David spends at most 60 minutes a day on this system. Batch questions. Show work as a photo tour: screenshots of every changed screen, light theme first, phone then Mac.

**No instruments about instruments.** Every table, check and screen must serve a decision David makes about his day, money, health or work. The only exceptions are the checks in section 15. The only process documents are STATUS, DECISIONS and OPEN_QUESTIONS. Do not add more.

**Verify, don't assume.** Platform behaviour in this brief was checked on the web on 8 December 2026, not on David's phone. Anything marked VERIFY must be tested on his device or against current vendor documentation before it is relied on. Section 20 lists what was read.

**History to avoid.** David's trading platform reached 551 commits, 232 rulings and 71 migrations before its own completion ledger showed nothing served. The rules above exist because of that. If a session ends with nothing new on his phone, the first line of STATUS says so.

**Devices.** iPhone 17 Pro on iOS 26.6.2 (8 December; Apple's current release is iOS 27.2.1). MacBook Air, Apple silicon. David is advised to update the iPhone to iOS 27.2 or later before the phone pack is installed (section 8.0).

---

## 1. The product

David OS is a private, single-user system that senses David's day with almost no input, keeps it in an append-only ledger, and turns it into a clear next action, honest scores and timely nudges. It runs as one web app installed on his iPhone and his Mac.

**The user.** David works remotely in enterprise sales and has about six free hours a day. He stops smoking weed and vaping on 15 December 2026. His day is decided in its first 30 minutes. Nights before bed are his hardest moment and boredom is his main trigger. He responds to quotas, rewards and beating his past self, and wants blunt, logical feedback with the data shown. He mostly uses his iPhone, and also a MacBook. Read "Who David is" and "The model of David" in the spec in full once.

**Input budget.** Under 2 minutes of deliberate input a day. Everything else is sensed. A feature that needs typing in order to work gets redesigned.

**Friction, placed on purpose.** No friction for good actions or for logging. Deliberate friction for what he is quitting or cutting: a pause before Instagram and TikTok, a pause showing the budget before food-delivery and shopping apps, 48 hours on unplanned spending, a morning gate before trading.

**Three ways the day gets in.**

1. Sensors and feeds: phone events, Apple Health, Apple Pay taps, bank alerts, bank feeds, trades.
2. One gesture: craving button, water tap, clean tap.
3. Voice: check-ins and a single note inbox. David talks; filing is done for him.

---

## 2. Laws

1. **Every fact carries a tier.** `measured` (a sensor, bank or broker said so), `derived` (computed from measured facts), `self_reported`, or `estimated`. The tier is stored with the fact and shown beside every number.
2. **Unmeasured is never a pass.** Missing data shows as "unmeasured". It is excluded from scores and shown in a coverage figure.
3. **The ledger is append-only.** No updates, no deletes, enforced by a trigger for every role. A correction is a new event that supersedes the old one.
4. **Two clocks.** `occurred_at` is when it happened in the world. `received_at` is when the server saw it. Offline events arrive late with true times.
5. **A day runs 4am to 4am local.** A craving at 12:30am belongs to the evening before.
6. **Everything opens.** Any number on screen opens the ledger lines it came from.
7. **Nothing time-critical depends on Claude.** Alerts are code. Claude adds judgement on a schedule. If Claude never ran, the app would still work.
8. **Never miss twice.** One miss is a warning state, two in a row is a break. Clean is strict, and the app always shows both the current streak and "clean days in the last 30".
9. **No shame language.** Nudges state the fact, the number and the next action. No scolding words and no exclamation marks.
10. **One number, one place.** Each metric has a single definition in code, used by the app, the rules and Claude alike.
11. **Tracked only if it changes a decision.** Each metric names the decision it serves. A metric with none is removed.
12. **Sample sizes are shown.** Any pattern the system claims states its n and its uncertainty.

---

## 3. Architecture

```
SENSE                              RECORD                THINK                    ACT
iPhone automations           ──┐                         derive (day, money)  ─►  the app, phone and Mac
  alarm, charger, apps, steps  │                         rules engine         ─►  push alerts
  Apple Pay taps, bank alerts  │                         coded brief          ─►  replies shown on the phone
taps and voice               ──┼─►  ingest  ─►  ledger ─►  Claude operator    ─►  filed notes, reviews,
PocketSmith pull             ──┤    function    append-    (slice 2)              replay questions
trading summary              ──┘                only
```

**Components**

- **Supabase project `david-os`**: new project, region `ap-southeast-2`. David's organisation is on the Pro plan; a second running project adds about US$10 a month, which David approved on 8 December. David creates it himself in the dashboard (RUNBOOK 3.4), so he sees the price before confirming and the database password never passes through Claude.
- **Postgres** with schemas `ledger`, `derived`, `money`, `plan`, `goal`, `nudge`, `claude`, `ext`, `ops`. `pg_cron` for schedules, `pg_net` or database webhooks to call functions.
- **Edge Functions (TypeScript)**: `ingest`, `pull-pocketsmith`, `pull-trading`, `derive`, `rules`, `push-send`, `brief`, `calendar`, and from slice 2 `operator` (the narrow connection Claude uses, section 12) and `widget`.
- **Web app**: Next.js (App Router), TypeScript, React. Installable (manifest and service worker). Supabase Realtime so screens update the moment an event lands. Hosted in a new project on David's existing Vercel account.
- **Phone layer**: a pack of Shortcuts with their automations, an NFC sticker, the Action Button and Back Tap.
- **Claude operator**: cloud scheduled runs of this repository that read and write only through `operator` (section 12).

The stack is a recommendation. If David prefers the stack used for his trading platform's front end, match it.

---

## 4. Session one: prove the platform bets

Four facts about David's own phone decide the architecture. Session one builds the minimum needed to test them and records the results in STATUS and in the matrix in section 8.5. No screen is designed before this.

| # | Bet | Test | If it fails |
| --- | --- | --- | --- |
| 1 | The phone can log events while locked and offline | DOS Log posts from each trigger type; a queue made in airplane mode flushes later, once, in order | Keep only the triggers that work; widen gesture and voice capture |
| 2 | Web push reaches the installed app | A canary push to the app on his Home Screen | The phone shows alerts itself: event and time-of-day automations ask the server for the next alert and display it (section 7) |
| 3 | An Apple Pay tap carries merchant and amount for his NAB card | One real purchase | Bank alerts become the instant source |
| 4 | On iOS 27: bank alerts can be captured, and automations arrive inside imported shortcuts | A NAB alert becomes `bank.notified`; one signed shortcut with a trigger is imported and switched on | Taps are the only instant source; automations are created by hand from `docs/PHONE_SETUP.md` |

**Order of work**

1. Confirm the facts in section 17 and ask the session-one questions in `docs/OPEN_QUESTIONS.md`.
2. `git init`. Private GitHub repository `david-os`. The first commit includes `.gitignore`.
3. David creates the Supabase project in the dashboard (RUNBOOK 3.4) and gives you its Project ID. Copy `.mcp.json.example` to `.mcp.json` with that ref, set `DAVID_OS_PROJECT_REF` in `.env`, and link the CLI; David types the database password. From here every script that touches Supabase runs `scripts/guard-project.sh` first. Write `scripts/set-secret.sh` (section 14) and check the CLI flags it relies on.
4. Ledger migration, `ingest`, one device key. Prove it with `curl`. All schema changes go through CLI migrations.
5. New Vercel project. A skeleton app with sign-in, manifest and service worker, deployed. Settle the address before David installs it: the installed app and its push permission belong to that address, so changing it later means reinstalling and granting permission again.
6. DOS Config, DOS Log and DOS Flush on his phone. Run the four bets. Fill in the matrix.
7. Update STATUS. Adjust the slice 1 plan to what the bets showed.

**Push constraints, from Apple's documentation.** Permission can only be requested from a tap inside the app saved to the Home Screen. Every push must display a notification; invisible pushes get the permission revoked, so push cannot be used for silent background sync.

**Sign-in pitfall.** A magic link opens in Safari, not in the installed web app, and the two do not share a session on iOS. Use an emailed one-time code or a password typed inside the installed app. VERIFY.

---

## 5. Data model

### 5.1 The ledger

```sql
create table ledger.event (
  id           uuid primary key default gen_random_uuid(),
  kind         text not null references ledger.event_kind(kind),
  occurred_at  timestamptz not null,               -- world clock
  received_at  timestamptz not null default now(), -- seen clock
  tz           text not null default 'Australia/Brisbane',
  day_key      date not null,   -- local date of (occurred_at - 4 hours)
  source       text not null,   -- iphone | app | pocketsmith | trading | claude | mac
  device_id    uuid references ops.device(id),
  tier         text not null check (tier in ('measured','derived','self_reported','estimated')),
  payload      jsonb not null default '{}',
  idem         text not null,
  supersedes   uuid references ledger.event(id),
  integrity    text,            -- null, or a flag such as 'future_stamped'
  unique (source, idem)
);
-- A trigger raises on UPDATE and DELETE for every role, including the service role.
```

- `ledger.event_kind`: the registry. One row per kind with its area, default tier, a JSON schema for the payload, and the expected gap between events (used for feed health).
- `ledger.raw_ingest`: raw request bodies, kept 90 days, so a parsing mistake can be replayed.

### 5.2 Other tables

| Table | Purpose |
| --- | --- |
| `derived.day` | One row per day: mode, wake, dock, steps, minutes, cravings, clean, spend, blocks, score, coverage. Each field nullable, null meaning unmeasured |
| `derived.app_session` | Paired open and close events with duration |
| `derived.night` | The night that starts on a day: dock time, pick-ups, time off phone, wake time, wake confirmed |
| `derived.streak` | Per habit: state (ok, missed once, broken), current, best, last miss |
| `derived.timeline_segment` | The day's timeline: typed segments with start, end and source events |
| `money.account` | Each account and card, its type (deposit, credit card, saver), and whether it counts as liquid |
| `money.txn` | One row per real purchase, payment or transfer, rebuilt from its sightings (section 9.1) |
| `money.merchant_map` | Merchant text to category, learned from his history plus keyword rules |
| `money.category_map`, `money.budget` | Category mapping and limits |
| `money.card_cycle` | Per card: statement day, due day, autopay on or off, paying account |
| `plan.block_template`, `plan.block` | The weekly timetable and each day's instances |
| `plan.risk_event` | Dated events with a role, a line, a leave time and an alcohol cap (the Christmas plan) |
| `goal.area`, `goal.ladder`, `goal.rung`, `goal.quota`, `goal.project`, `goal.chapter` | Areas, milestone ladders with receipts, weekly quotas, the unfinished-business register, chapters |
| `nudge.rule`, `nudge.sent` | Rules as data, and every nudge with whether it was acted on |
| `claude.brief`, `claude.note_parse`, `claude.question`, `claude.review`, `claude.rule_candidate` | What the brief function and Claude write |
| `ext.trading_snapshot` | The read-only summary pulled from the trading platform |
| `ops.device`, `ops.check_run`, `ops.ingest_error`, `ops.setup_step`, view `ops.feed_status` | Devices, check results, rejects, setup proof, feed health |

Seed the goals, ladders, Chapter 1 targets, timetable and setup steps from `docs/SPEC.md` and `docs/RUNBOOK_DAVID.md`.

---

## 6. Event kinds (first set)

| Kind | Source | Tier | Payload | Notes |
| --- | --- | --- | --- | --- |
| `alarm.stopped`, `alarm.snoozed` | iPhone | measured | alarm label | Wake time. Snooze is off on his alarm; the kind stays as a tripwire |
| `charger.connected`, `charger.disconnected` | iPhone | measured | battery level | Dock, pick-ups |
| `app.opened`, `app.closed` | iPhone | measured | app | Sessions and minutes |
| `app.pause_choice` | iPhone | self_reported | app, need, proceeded | The pause screen's answer |
| `place.arrived`, `place.left` | iPhone | measured | place (home, gym, ...) | Gym sessions, walks, days indoors |
| `focus.on`, `focus.off` | iPhone | measured | focus name | Work blocks, wind-down |
| `health.steps` | iPhone | measured | date, cumulative steps | Snapshots, several a day |
| `heartbeat` | iPhone | measured | battery, OS version, pack version | Liveness, and notice of an iOS update |
| `pay.tapped` | iPhone (Wallet) | measured | merchant, amount, card | A provisional sighting of a purchase |
| `bank.notified` | iPhone (iOS 27) | measured | app, title, body text | A provisional sighting. Raw text kept; parsed on the server |
| `txn.synced` | PocketSmith | measured | PocketSmith id and fields | The settled record, every account |
| `screentime.reported` | iPhone (iOS 27) | measured | body text | Weekly Screen Time alert. VERIFY that it can be captured |
| `water.logged` | iPhone (NFC) | self_reported | bottles | One tap per bottle |
| `craving.logged` | iPhone | self_reported | need, intensity, place | Starts the protocol |
| `craving.resolved` | app | self_reported | craving id, passed, replacement, seconds | Outcome |
| `checkin.morning` | iPhone or app | self_reported | energy, raw text | Sets the day mode |
| `checkin.evening` | iPhone or app | self_reported | raw text | Reflection, gratitude |
| `clean.status` | app | self_reported | substance, clean | One per substance per day |
| `slip.logged` | app | self_reported | substance, what happened, need, next time | Slip protocol |
| `note.captured` | iPhone or app | self_reported | raw text, via | The voice inbox |
| `want.logged`, `want.resolved` | iPhone or app | self_reported | item, amount; bought or skipped | The 48-hour rule |
| `boredom.done` | iPhone | self_reported | minutes | Chapter 1's experiment |
| `lift.set` | app | self_reported | exercise, kg, reps, set | Gym log |
| `plan.block_done`, `plan.block_skipped` | app or derived | mixed | block id, reason | Timetable adherence |
| `spend.judgement` | app | self_reported | transaction id, worth it | Monday swipe |
| `super.balance` | app | self_reported | amount, as at | Quarterly |
| `weight.logged`, `alcohol.logged` | app | self_reported | value | Optional |
| `forecast.sealed`, `forecast.resolved` | app | self_reported | claim, probability, resolves on, outcome | Weekly self-forecasts |
| `calendar.snapshot` | iPhone | measured | today's events: title, start, end | Slice 2. Read on the phone, so no Google sign-in is needed |

Adding a kind means adding a registry row with a schema. `ingest` rejects unknown kinds and invalid payloads into `ops.ingest_error`.

---

## 7. Ingest API and the reply channel

`POST /functions/v1/ingest`

- Header: `Authorization: Bearer <device key>`. The key is checked against a hash in `ops.device`. It can only write events.
- Body: `{"events":[{"kind":"alarm.stopped","occurred_at":"2026-12-15T07:31:04+10:00","payload":{}}]}`. Batches are allowed, so an offline queue can flush in one call. Reject bodies over 256 KB or 500 events.
- Response: `{"accepted":n,"duplicates":n,"rejected":[...],"show":{...}}`.

Rules:

1. **Idempotency.** If the client sends no `idem`, the server hashes device, kind, `occurred_at` to the second, and payload. A retried send never creates a second line.
2. **Day key.** Computed from `occurred_at` and the offset it carries.
3. **Future stamps.** An `occurred_at` more than 5 minutes ahead of `received_at` is stored with `integrity = 'future_stamped'` and fails the nightly check. It is never silently corrected.
4. **Late arrivals.** Accepted with their true times. `derive` re-runs for the affected day.
5. **After insert.** Call `derive` for the day (debounced to a few seconds) and then `rules`.

**The reply channel.** The response may carry one message for the phone to show at once: `"show":{"title":"Instagram","body":"41 of 60 minutes used today. 3rd open since 8pm.","open":"/today"}`. DOS Log displays it if present. This is how the system acts at the moment of an event without depending on push:

- App opened: minutes used and the cap, shown on the pause screen.
- Food-delivery or shopping app opened: the category's pace and the deposit-days price tag.
- Apple Pay tap: the category's pace after this purchase.
- Craving logged: the replacement menu for that need, his own why line, and his record ("11 of 13 passed").

The reply is computed for the newest event in the batch, only when that event is under 60 seconds old. If the phone is offline there is no reply and the shortcut carries on without numbers.

`GET /functions/v1/calendar?key=<read key>` returns the timetable as an iCalendar feed David subscribes to once (section 9.4). `GET /widget` returns a compact summary for a Home Screen widget (later). Both use a read key that exposes nothing sensitive beyond block titles and times.

---

## 8. The phone layer

### 8.0 iOS version

Build and test on the version David will live on. On 8 December he is on iOS 26.6.2. iOS 27 changes this layer in four ways that matter here, per Apple's release notes and the reviews listed in section 20:

1. A **Notifications** trigger runs a shortcut when a chosen app sends a notification, with optional filters on its text, and gives the shortcut the body text. NAB, Westpac and CommBank all send transaction alerts from their apps. This is how online and plastic-card purchases become visible the moment they happen.
2. **Automations live inside shortcuts** and travel with them when shared. A shared automation arrives switched off; the receiver turns it on. Several triggers can sit on one shortcut. This replaces creating each automation by hand.
3. From 27.2 the **App** trigger can tell the shortcut which app was closed.
4. **Storage actions** (Store Content, Get Stored Content, Delete Stored Content, Add Item to List) keep data between runs, which suits the offline queue.

Recommendation to David: update to iOS 27.2 or later before the pack is installed, then turn off automatic iOS installs until 26 January so nothing changes under the system mid-chapter. If he stays on iOS 26: taps are the only instant purchase source, automations are created by hand, one automation is needed per app, and the queue is a file.

All four points are VERIFY on his device (bet 4).

### 8.1 Shortcuts in the pack

| Shortcut | What it does |
| --- | --- |
| **DOS Config** | Holds the endpoint address and the device key in one place. Every other shortcut asks it for them |
| **DOS Log** | Takes a kind and payload, stamps the current time with its offset, adds the line to the queue, runs DOS Flush, and shows the server's reply if there is one |
| **DOS Flush** | Reads the queue. If it is not empty, posts the batch. Clears the queue only after the server answers with a count. If the post fails, the queue stays for next time |
| **DOS Pause** | Runs when Instagram or TikTok opens. Logs the open, shows minutes used (from the reply) and "What do you need?" (calm, escape, bored, stressed, just checking, close it), logs the answer. "Close it" returns to the Home Screen. Otherwise it waits a few seconds and lets the app continue |
| **DOS Spend Pause** | Runs when a food-delivery or shopping app opens. Logs the open and shows the pace for that category. No block, no question |
| **DOS Craving** | Menu for the need (calm, escape, stimulation, bored, reward), strength 1 to 5, logs it, shows the reply (replacement menu, his why line, his record), starts a 10-minute Clock timer, opens the replacement he picks |
| **DOS Note** | Dictates text and logs `note.captured`. Also runs by voice: "Hey Siri, log it" |
| **DOS Want** | Dictates an item and a price and logs `want.logged`. The server asks again 48 hours later |
| **DOS Check-in** | Morning: one tap for energy, then dictation. Evening: dictation |
| **DOS Bored** | Starts a 10-minute timer with nothing else open and logs `boredom.done` when it ends |
| **DOS Health** | Reads today's steps from Apple Health and logs the cumulative total. Throttled to once every 30 minutes |
| **DOS Tap** | Logs `pay.tapped` with the merchant, amount and card the Wallet trigger provides |
| **DOS Bank** | Logs `bank.notified` with the app name and the alert's text. No parsing on the phone |

Delivery is at-least-once from the phone and exactly-once in the ledger, because the server deduplicates.

### 8.2 Triggers

Each is set to run immediately, with "notify when run" off. On iOS 27 the triggers sit on the shortcuts; on iOS 26 each is a separate automation.

| Trigger | Runs |
| --- | --- |
| Wake-up alarm is stopped | DOS Log `alarm.stopped`, then DOS Health |
| Wake-up alarm is snoozed | DOS Log `alarm.snoozed` |
| Charger connected; disconnected | DOS Log charger events with battery level, then DOS Flush |
| Instagram or TikTok opened | DOS Pause |
| A tracked app closed | DOS Log `app.closed` |
| A food-delivery or shopping app opened | DOS Spend Pause |
| Arrive at gym; leave gym; leave home; arrive home | DOS Log place events |
| NFC sticker "water" | DOS Log `water.logged` |
| Work Focus on; off | DOS Log focus events |
| Time of day, midday and 6pm | DOS Log `heartbeat`, DOS Flush, DOS Health |
| Time of day, 9pm and 7:30am | Colour filters (greyscale) on, then off |
| Wallet transaction, any card | DOS Tap |
| Notification from NAB, Westpac, ubank, CommBank or Up (iOS 27) | DOS Bank |
| Notification from Screen Time (iOS 27, VERIFY) | DOS Log `screentime.reported` |
| Time of day, 6:30am (slice 2) | DOS Log `calendar.snapshot` with today's events |

David names the apps for the pause and for logging only (OPEN_QUESTIONS).

### 8.3 Gestures

- **Action Button: DOS Craving.** The craving is the highest-stakes input in the system, so it gets the hardware button, which works from the lock screen without looking. This is the default; David may prefer double Back Tap.
- **Double Back Tap: DOS Note.**
- **Lock Screen control or Control Centre: DOS Check-in.**
- **Siri: "Hey Siri, log it"** runs DOS Note.

### 8.4 Known pitfalls to design for

1. **Health data is unavailable while the phone is locked.** Run DOS Health only from triggers where the phone is in his hand and unlocked (app opens, gestures, NFC), and backfill yesterday's total on the first sync of a new day. The design must tolerate missing snapshots. VERIFY.
2. **Pause loop.** Returning from the menu to Instagram can fire "opened" again. Guard with a stored timestamp: if the last pass was under 20 seconds ago, exit at once.
3. **No error handling in Shortcuts.** A failed post stops the shortcut. That is why the queue is written first and cleared last.
4. **Long waits die.** A shortcut that waits 10 minutes will be stopped by the system. The craving follow-up is therefore a server push at +10 minutes, with the Clock timer as the visible countdown.
5. **Automations break quietly.** An iOS update or a toggled setting can disable one. Feed health (section 15) is the defence. When a heartbeat carries a new OS version, the app asks David to re-run the five-minute test.
6. **The phone cannot tell which charger it is on.** The bedroom has no charger. That is an environment rule, not something code can prove.
7. **Opening the installed web app from a shortcut may open Safari instead.** Keep capture flows inside the Shortcut's own menus and let pushes open the app. VERIFY.
8. **Wallet taps are imperfect.** Users report the trigger firing for declined payments, timing out when the card issuer's notice is slow, and arriving without a merchant or amount for some issuers. A tap is a provisional sighting, never the settled record.
9. **Bank alerts change without notice.** Wording differs per bank. Keep the raw text, parse on the server, version the parsers, test them against saved examples, and show a count of alerts that could not be read on the Feeds screen. Unknown: whether the trigger fires when a Focus silences the alert, when previews are hidden, or while the phone is locked. VERIFY each.
10. **Notification capture is allow-listed.** The pack contains triggers for the named apps only. Never add a trigger for Messages, Mail, WhatsApp or any social app.

### 8.5 Device verification matrix (session one, with David)

Fill this in on his actual phone before finalising the design:

| Trigger | Fires when locked? | Post succeeds? | Data present? | Menu shows? | Delay |
| --- | --- | --- | --- | --- | --- |
| Alarm stopped | | | | | |
| Charger connected / disconnected | | | | | |
| App opened / closed (name on close) | | | | | |
| Arrive / leave | | | | | |
| NFC | | | | | |
| Time of day | | | | | |
| Focus on / off | | | | | |
| Action Button, Back Tap | | | | | |
| Wallet transaction (merchant, amount, card) | | | | | |
| Notification from NAB (body text) | | | | | |
| Notification from Screen Time | | | | | |
| Health read (steps) | | | | | |

Also record: whether an imported shortcut keeps its triggers, whether "run immediately" survives import, and whether the storage actions hold the queue across a restart. Record the iPhone model and iOS version in the README. Re-run after every iOS update.

### 8.6 Getting the pack onto the phone

In order of preference. All VERIFY.

1. **Generated and signed on the Mac.** Build the shortcuts as files under `phone/`, sign each with `shortcuts sign --mode anyone` (the Mac must be signed in to iCloud; signing sends the file to Apple). David opens each file on the Mac to add it, and iCloud brings it to the iPhone, or he AirDrops the files. DOS Config asks for the endpoint and key on import. He then switches each automation on and sets the two things only he can: the gym's location and the NFC sticker.
2. **Authored on the Mac by hand.** Claude Code dictates each action while David builds the shortcut in the Mac's Shortcuts app, where copy and paste are easy. iCloud syncs it to the phone.
3. **Authored on the phone** from `docs/PHONE_SETUP.md`.

### 8.7 Deliverable for David

`docs/PHONE_SETUP.md`: every step in order with a screenshot per step, written for his iOS version after session one, with a five-minute test at the end that proves each trigger landed a line. Target: 30 minutes, once. The Setup screen in the app shows the same steps with live proof (section 13.1).

---

## 9. Money and other integrations

### 9.1 Purchases: three sightings, one transaction

David pays mostly with Apple Pay on credit cards, clears the cards in full every month, and treats card spending as ordinary spending. NAB is the main card from now on; Westpac is being closed before 11 January 2027 and should carry no new spending. Pay lands in ubank. Up is the travel card. CommBank is used for the odd transfer.

No bank gives a personal API for these cards, so each purchase is sighted up to three times and reconciled:

| Sighting | Event | Arrives | Covers | Weakness |
| --- | --- | --- | --- | --- |
| Apple Pay tap | `pay.tapped` | Instantly | In-person phone payments on any card in Wallet | Section 8.4, point 8 |
| Bank alert | `bank.notified` | Instantly (iOS 27) | Every card transaction the bank alerts on, including online and plastic | Section 8.4, point 9. Alerts must be on in each bank app |
| Bank feed | `txn.synced` | About a day later | Every account, pending then posted | Lag. A feed can disconnect |

`derive.money` rebuilds `money.txn` from these events. It is a pure function, so it can be re-run.

- **Same purchase.** A tap and a bank alert on the same card within 3 minutes for the same amount are one purchase. A feed row matches an earlier sighting on the same account when the amount is equal and its date is within one day before to four days after. With several candidates, choose the closest merchant text, then the nearest time. Restaurants, fuel and hotels may settle for a different amount (tips, pre-authorisations): allow the match and let the settled amount win.
- **States.** `seen` (tap or alert only), `pending`, `posted`, `reversed` (a declined alert, or a sighting with no feed row after 5 days), `refunded`.
- **Which value wins.** Posted row, then pending row, then bank alert, then tap.
- **Category.** The feed's category when present, otherwise `money.merchant_map`, otherwise uncategorised. The map is learned from his first 90 days of history, plus keyword rules for the watch list.
- **Totals.** Count `seen`, `pending` and `posted`, less refunds. Never count `reversed`. Every total says how much of it is unconfirmed: "$61.40 today, $46.20 not yet confirmed by the bank".
- **Tier.** Measured, with a confirmed flag once a feed row exists.

**Credit-card rules**

- A purchase is spending on the day it is made, whichever card it is on.
- Card repayments, transfers between his own accounts and moves between savings buckets are never spending. Detect them by the feed's transfer flag, by equal and opposite amounts across his accounts within 3 days, and by payee patterns (card payment, autopay, BPAY to the card).
- A card's balance owing is a liability. "True cash" is deposits minus card balances, and net worth uses it.
- `money.card_cycle` holds each card's statement day, due day, autopay setting and paying account. David enters it once on the Setup screen. Rule N16 uses it.
- Foreign currency: a tap may arrive in the foreign currency. The feed's AUD amount wins.

**Watch list.** Tobacco and vaping, alcohol, takeaway and eating out, games, betting, shopping. A tap or alert whose merchant matches the tobacco and vaping list fires N9 at once.

**Income.** Credits to ubank from his employer are found by a payee pattern David confirms once.

**What stays invisible.** Cash. Online card purchases until the feed arrives, if he is on iOS 26 or the bank sends no alert.

### 9.2 PocketSmith (the settled record)

- David signs up, connects ubank, NAB, Westpac, CommBank and Up through open banking, and creates a developer key (RUNBOOK). Connect Westpac before the card is closed, so its history is kept: it has been his main spending card.
- `pull-pocketsmith` runs every 3 hours and asks for transactions updated since the last pull. Read PocketSmith's current API documentation for the endpoints, the header, the pending flag and the transfer flag. VERIFY.
- **First run: load 90 days.** This gives his true spending split on day one, sets the budget limits from data, seeds the merchant map, and lists every recurring charge for the subscription audit and the move from Westpac to NAB.
- PocketSmith says its feeds update about daily. Show the as-at time on every balance and total. N14 fires when a feed is more than 48 hours stale.
- Open-banking consents expire and banks sometimes ask for them again. A silent feed is the signal; the fix is in the RUNBOOK.
- UniSuper has no feed: quarterly entry, estimated in between. Stake stays with the trading platform.
- There is no Up API integration. Up is covered like every other bank, which removes a token with read access to all of his Up data.

### 9.3 Trading platform (read-only contract)

Not built here. The written request is in `docs/requests/trading-platform-summary.md`; David passes it to the trading platform's build agent.

`pull-trading` reads the summary every 30 minutes in waking hours. Until it exists, the trading desk shows "unmeasured" and takes manual trade plans only.

### 9.4 Calendar

- **Out:** the timetable lives in `plan.block_template`, and each day's blocks are generated at 4am. The `calendar` function publishes them as an iCalendar feed. David subscribes once in Apple Calendar on the iPhone and, if he wants, in Google Calendar. Google refreshes subscribed calendars slowly, so the iPhone subscription is the one to rely on for same-day changes. VERIFY the refresh interval.
- **In (slice 2):** a 6:30am automation reads today's events on the phone and logs `calendar.snapshot`, so the system knows his meetings without a Google sign-in.

### 9.5 Mac (slice 3)

A small agent that posts active-app time in 5-minute buckets by category (work, charts, learning, video, social). Until then, anything done in a Mac browser is invisible. That gap is listed in section 17.

---

## 10. Derivations

All derivations are pure functions of the ledger. `derive(day_key)` can be re-run at any time and must give the same answer.

**App sessions.** Pair each `app.opened` with the next `app.closed` for the same app. An open with no close is capped at 20 minutes and flagged. A close with no open is ignored and counted. Daily minutes are the sum by day.

**Night.** The night dock is the charger interval that covers the most time between 11pm and 6am. `docked_at` is its start. Pick-ups are disconnects between `docked_at` and the wake alarm. Time off phone is `docked_at` to `alarm.stopped`. This is labelled "time off phone", never "sleep".

**Wake.** Wake time is the first `alarm.stopped` between 5am and 11am. Wake is confirmed by 300 or more steps within 60 minutes, or a `place.left home`, or a water tap within 20 minutes. The thresholds are settings.

**Phone-first morning.** Any tracked app opened after `alarm.stopped` and before the morning walk is the first link of his worst-day chain. It is flagged and it triggers nudge N4.

**Morning walk.** A `place.left home` and `place.arrived home` between 7:30 and 9am at least 10 minutes apart, or 1,000 or more steps in that window.

**Gym session.** `place.arrived gym` to `place.left gym`, counted if 30 minutes or longer.

**Money.** Section 9.1.

**Signals read from purchases and places.** These need no input and cover many of the day's small things: takeaway count, a café purchase after 1pm (late caffeine), alcohol purchases, tobacco and vaping purchases, zero-spend days, and a "day indoors" (no `place.left home` all day).

**Unplanned purchase.** A discretionary purchase over $150 with no `want.logged` at least 48 hours earlier that it matches by amount or merchant.

**Evening replay.** At 9pm, pick the two or three biggest oddities of the day (a skipped block, five or more Instagram or TikTok opens inside 30 minutes, a spending spike, a cluster of cravings, a late dock, an unknown gap in the timeline) and ask one pointed question about each. Slice 2 uses fixed templates. Once the operator runs, Claude's nightly pass writes them. Answers are voice notes linked to the question.

**Day mode.** Energy 4 or 5 is Peak, 3 is Normal, 1 or 2 is Survival. Under 6 hours off phone forces Survival. No check-in by 9am defaults to Normal and is marked unmeasured.

**Today's score, Normal mode.**

| Component | Points | Receipt |
| --- | --- | --- |
| Clean, weed and nicotine | 25 | Evening tap, cross-checked with watched purchases |
| Up within 10 minutes of the alarm time | 6 | `alarm.stopped` |
| No tracked app before the walk | 6 | App events |
| Morning walk | 6 | Place events or steps |
| Gym on a gym day, or a 20-minute walk otherwise | 8 | Place events or steps |
| 10,000 steps, pro rata from 5,000 | 7 | `health.steps` |
| Docked by 10:45pm | 6 | Charger |
| No overnight pick-ups and 8 hours off phone | 4 | Charger |
| Work and income block kept | 10 | Block events |
| Learning or reading block kept | 7 | Block events |
| Discretionary spend within pace, no unplanned purchase over $150 | 7 | Transactions |
| Instagram plus TikTok at or under 60 minutes | 5 | Sessions |
| Two bottles of water and both check-ins | 3 | Taps |

- **Survival mode** counts only: clean 50, the morning minimum 20, a 20-minute walk 20, docked on time 10.
- **Unmeasured components** leave the denominator. The screen shows "82 on 90% coverage". Under 60% coverage the score is replaced by "not enough data".
- **The night belongs to the evening.** A day's score is provisional until the next morning's alarm.
- **Provisional spend** counts toward pace and is labelled.
- The weights are David's to change. They live in a settings table, not in code.

**Worked example, Tuesday 15 December, Normal mode.** Alarm stopped 7:31:04 (alarm time 7:30). Walk 7:42 to 8:08. Instagram 9:55 to 10:07, TikTok 7:45pm to 8:15pm: 42 minutes. Gym 11:05 to 12:20. Final steps 8,650. Clean tapped at 9:03pm. Work block done; learning block has no event. Spend within pace. Two bottles, both check-ins. Docked 10:38pm, no unplug, next alarm stopped 7:29:40.

- Steps: (8,650 − 5,000) ÷ 5,000 × 7 = 5.11.
- Learning block: unmeasured, so its 7 points leave the denominator.
- Earned: 25 + 6 + 6 + 6 + 8 + 5.11 + 6 + 4 + 10 + 7 + 5 + 3 = 91.11 of 93.
- Shown: "98 on 93% coverage", rounded to the nearest whole number, provisional until 7:29:40 the next morning.

**Streaks.** A state machine per habit: ok, missed once, broken. Clean resets on any slip, and "clean days in the last 30" is always shown beside it.

**Budget pace.** For each category: spent so far divided by the limit, against the share of the period elapsed. Deposit days for a purchase are its amount divided by the planned daily deposit saving.

**Timeline.** Build typed segments for the day from all events: off phone, walk, at gym, app session, purchase, craving, check-in, note, work block. Any waking gap over 90 minutes with no events is an "unknown" segment.

**Coded brief.** At 7:15am the `brief` function writes the morning brief from data alone: last night's dock time and time off the phone so far, yesterday's score and coverage, cravings and how many passed, spending pace, today's blocks, the next risk window or risk event, and the quota furthest behind. Every number carries the ids of the facts behind it. It is pushed the moment the alarm is stopped, so it is the first thing he reads while standing at the dock, or at 7:45am with N3 if no alarm stop is seen. Nothing is pushed inside quiet hours.

**Golden days.** Write fixtures for six days from the spec: his best day, his worst day, a slip day, an offline day, a travel day in another time zone, and a card day where one purchase arrives as a tap, a bank alert and a feed row and must count once. `derive` must reproduce the expected rows exactly. The worked example above is the first. These are the regression tests.

---

## 11. Rules and nudges

Rules are rows, not code branches. `rules` runs after each derive and on a one-minute schedule for time-based rules.

| ID | Fires when | Example text | Acted on if |
| --- | --- | --- | --- |
| N1 | 10:15pm and not docked; again at 10:45pm | "10:15. Dock the phone. Tomorrow's first 30 minutes are decided now." | Charger connects within 20 minutes |
| N2 | Unplugged overnight | "Phone is off the dock at 1:12am. Dock it." | Reconnects within 10 minutes |
| N3 | No alarm stop by 7:45am | "7:45 and no wake logged. Minimum version: up, water, top 3." | Alarm stop or check-in within 30 minutes |
| N4 | Tracked app opened before the walk | "Instagram 4 minutes after waking. The chain starts here. Walk now." | Leaves home within 15 minutes |
| N5 | 30 minutes before a known craving window | "9:25. Your craving window opens at 10. Plan: dock, then read." | No craving logged, or a craving that passes |
| N6 | 10 minutes after a craving is logged | "10 minutes up. Did it pass?" | Resolved in the app |
| N7 | Instagram plus TikTok reach 45, then 60 minutes | "45 of 60 minutes used." | No further session over 5 minutes |
| N8 | A category passes its pace | "Eating out: 82% used, 9 days left. This one adds 1.4 days to the deposit." | Informational |
| N9 | A purchase lands in a watched category (tobacco and vaping) | "A vaping purchase just landed. If that was a slip, log it. One slip is data." | Slip logged or dismissed |
| N10 | Yesterday missed and today not yet done, at 3pm | "Gym missed yesterday. Not twice. 20-minute version counts." | Habit done today |
| N11 | Gym day and not at the gym by 11:45am | "Gym block started 45 minutes ago." | Arrives within 45 minutes |
| N12 | Under 6,000 steps at 5pm | "5,400 steps. A 35-minute walk closes it." | 10,000 by the end of the day |
| N13 | 9pm | "Evening check-in: one tap for clean, 30 seconds of talk." | Check-in done |
| N14 | A feed has been silent longer than its expected gap | "No charger events for 26 hours. Check the automation." | Feed recovers |
| N15 | A project untouched for 7 days | "Broker decision: 7 days untouched. Finish, park or kill." | Decision recorded |
| N16 | 5 days and 2 days before a card's due date, if no full payment is seen and autopay is off or the paying account is short | "NAB is due Friday: $1,840. ubank Spend holds $1,210." | Payment seen, or balance covered |
| N17 | 48 hours after `want.logged` | "48 hours on the headphones, $349. Still want them? That is 8 deposit days." | Bought or skipped recorded |
| N18 | A third craving inside 2 hours | "Third craving since 8pm. Change the room: dock the phone and leave it." | No slip that night |
| N19 | 60 minutes before a risk event, and 8am the morning after | "Tonight: role is driver. Line: 'Nah, I'm good, gym early.' Leave by 10:30. Cap: 2." | Clean tap that night; gym or walk the next morning |

- **Attention budget.** At most 8 pushes a day, ranked by priority. N2, N6, N9, N16 and N19 are exempt. Quiet hours run from 10:45pm to 7:30am, except N2, which fires once.
- **Every nudge is measured.** `nudge.sent` records served, opened and acted on. A rule with no effect after 3 weeks is rewritten or removed.
- **Experiments (slice 3).** For non-critical rules, randomly withhold about a quarter of sends, to estimate what each nudge changes. Report n and the interval. Never withhold N2, N6, N9, N16 or N19.
- **Craving windows** start from what David has said (before bed, and while working at home) and are replaced by his logged data after about 3 weeks.
- **The Now card** picks, in order: an open craving or slip follow-up; a risk event inside the next 3 hours; an overdue non-negotiable for this time of day; the current timetable block; the quota furthest behind; the next small rung.

---

## 12. Claude as operator

Claude adds judgement on a schedule: filing voice notes, writing the replay questions, preparing the Monday review, and from slice 2 enriching the morning brief. Law 7 holds: the coded brief and every alert work without it.

**How it runs.** Cloud scheduled tasks in David's Claude account, each a Claude Code session on a fresh clone of this repository. They keep running when his Mac is closed and draw on his subscription. Create them only after David's go-ahead. VERIFY the current behaviour of scheduled tasks before building on them; they are a research preview.

**What it can reach.** Only this project, through a narrow door:

- The `operator` Edge Function speaks MCP and exposes ten tools and nothing else.
  - Reads: `get_day`, `get_week`, `list_unparsed_notes`, `get_feeds`, `get_money_pace` (backed by the views `claude.v_day`, `claude.v_week`, `claude.v_unparsed_notes`, `claude.v_feeds`, `claude.v_money_pace`).
  - Writes: `write_brief`, `file_note`, `write_question`, `write_review`, `propose_rule` (backed by the functions of the same names in schema `claude`).
- It is declared in the committed `.mcp.json` under its own name, with its key read from the cloud environment's variables, so a scheduled task for this repository can use it.
- When each task is created, remove every account connector from it. A new task includes all of them by default, and David's account has a Supabase connector that can see every project.
- The cloud environment's network access must allow this project's Supabase address. VERIFY.

If the narrow door cannot be made to work, stop and tell David. The fallback (the account-wide Supabase connector, restricted by instruction to schema `claude`) is weaker and is his call.

**The runs**, each a skill in `.claude/skills/` that the task's prompt names:

| Run | When | Does |
| --- | --- | --- |
| `nightly-pass` | 9:30pm | Classifies and files the day's voice notes (idea, win, lesson, task with a date, person, gratitude, belief, money, deal, trade idea, health, other). Writes tomorrow's replay questions from today's gaps and oddities |
| `morning-brief` | 7:10am | Adds one paragraph of judgement and one review question to the coded brief. If it is late, the coded brief goes out without it |
| `weekly-review` | Monday 6:45am | Prepares the Monday review: the week's numbers, what slipped and the likeliest reason, the worth-it list, next week's quotas, last week's forecasts graded |

- **Event-driven runs (later, optional).** A scheduled task can also be started by an HTTP call. `rules` could start `nightly-pass` early when notes pile up, or a deeper review after two slips in a row, without a paid API key. VERIFY the delay and the hourly limits first.
- **Served, not written.** A brief has `served_at` (pushed) and `opened_at`. A brief nobody opened counts as not delivered.
- **Late or missing runs** change nothing else. A captured note is visible at once as raw text; filing follows when the run happens.
- **The spec is personal.** It is in the clone the operator reads. The operator never copies it, quotes it outside this project, or sends it anywhere.

---

## 13. The app

### 13.1 Screens by slice

**Slice 1**

- **Today**: the Now card, the three non-negotiables (clean, morning anchor, movement), day mode, the live timeline, spending against pace, quick actions (craving, note, check-in, water).
- **Timeline**: the day replayed, with unknown gaps marked.
- **Money**: today, this week, this month against pace; latest purchases with their state (seen, pending, posted); watched categories; the as-at time of each feed.
- **Feeds**: every feed with its last-seen time, the tier legend, check results, bank alerts that could not be read.
- **Setup**: every step from the RUNBOOK that the system can prove, each with live proof. "Alarm automation: last event 7:31 today." "Push: delivered 2:14pm." "NAB feed: 212 transactions, as at 6:02am." A step is ticked by evidence, never by David's say-so.
- **Inbox**: captured notes, raw until filed.
- **Settings**: devices, thresholds, weights, card cycles, notifications.

**Slice 1b**: risk events, the Clean screen's basics (day count, cravings passed, money not spent), the why line.

**Slice 2**: Clean in full (ladder, cravings by need and hour, what works), Sleep, Movement and the lift log, Goals and ladders, Chapter, Briefs, Monday review, evening replay, wants and the 48-hour rule, rewards, the why vault.

**Slice 3**: Trading desk, Income and trail book, Learning, Business lab, Mind and family, Potential Index, forecasts.

### 13.2 Design laws (David's, carried over from his trading platform)

1. Everything opens: a glance on the surface, the full record one tap deeper.
2. The surface declares what is real: tier is visible on every number, with the legend on the screen.
3. Everything updates itself. No refresh buttons.
4. Light theme is first-class and is David's default. Dark is equal, not an afterthought.
5. Contrast meets WCAG AA everywhere, checked for small text. No faint grey ink.
6. The phone layout is designed for the phone. The Mac layout is designed for the Mac. Neither is a stretched copy of the other.
7. Units travel in pairs where it helps a decision: dollars with deposit days, R with dollars.
8. Every screen ends in a next action.
9. Empty states tell the truth: "unmeasured", never a zero.
10. The bar is far above a default dashboard. A generic dashboard look is the floor, not the target.

### 13.3 Build quality

- **Every state is designed:** loading, empty, unmeasured, offline, stale feed, error. Offline shows the last data with its age.
- **Speed:** Today is usable within 2 seconds on mobile data. An event reaches the screen within 5 seconds.
- **Installed-app details:** icons and splash for iPhone, safe-area insets, standalone display, no browser chrome. On the Mac, added to the Dock from Safari or installed from Chrome. VERIFY push on both.
- **Thumb reach:** primary actions sit in the lower half of the phone screen.

### 13.4 Design process

- **Slice 1:** one design direction first: tokens (type, colour, spacing, radius), the Today screen as a mockup, and the tier marks. David answers each element with kill, keep or exceed, once, in about 10 minutes. The other slice 1 screens follow that system and are reviewed in the photo tour at the end.
- **From slice 2:** a mockup per new screen before it is built.
- Before anything reaches David, run an adversarial review with a fresh subagent that did not write it, against the exit tests and the design laws.
- Ask David whether David OS should share the trading platform's visual system or have its own identity. Default: its own identity, the same laws.

---

## 14. Security and privacy

- **Project scoping.** `.mcp.json` declares a Supabase server limited to this project with the `project_ref` parameter, which also removes the account tools (listing, creating and pausing projects). If any other Supabase connection is visible in a session, do not use it here. `scripts/guard-project.sh` runs before every script that touches Supabase and stops if the linked project is not `DAVID_OS_PROJECT_REF` or is one of the forbidden refs.
- **Secrets.** `scripts/set-secret.sh NAME` (written in session one) asks for the value with hidden input and stores it as a function secret or a Vercel variable, without the value appearing in the command line or the shell history. David runs it in his own Terminal tab. Claude never sees, prints or asks for a secret's value. Names only go in `.env.example`.
- **Keys with different powers.** The device write key (events only), the read key (`calendar`, `widget`), the operator key (the ten tools), and the service secrets (PocketSmith key, push keys). Document how to rotate each.
- **Row-level security** on every table. The public key can read nothing. The app uses the signed-in user's session. Functions use the service role.
- **This repository is private and personal.** `docs/SPEC.md` describes David's life. Never put its content in commit messages, pull-request text, logs, error reports, client bundles or any third-party service.
- **This database will hold health, substance-use, financial and location data.** Private storage only. No analytics services, no third-party scripts.
- **Every page requires sign-in.** Nothing but the sign-in page and the manifest is public.
- **Export and delete.** One command dumps everything as JSON. One deletes a date range from derived tables and marks ledger lines as voided through superseding events.
- **Backups.** Use the plan's daily backups, and run one restore drill in slice 2. A backup that has never been restored is not a backup.
- **Notes can mention other people.** They stay private and go nowhere except the operator's filing pass.

---

## 15. Checks and tests

Nightly checks write to `ops.check_run` with one of three verdicts: `PASS`, `FAIL`, `DID_NOT_RUN`. A check that did not run is never shown as green.

| Check | Claims | Blind spot |
| --- | --- | --- |
| `verify:feeds` | Every feed reported within its expected gap | A feed can report rubbish on time |
| `verify:idempotency` | Replaying yesterday's raw ingests adds no lines | |
| `verify:derive` | Re-deriving the last 7 days matches stored rows | Shared bugs in both |
| `verify:sessions` | No negative or overlapping sessions; orphan rate under 5% | |
| `verify:money` | Every posted feed row from the last 7 days maps to exactly one `money.txn`; every sighting older than 5 days is matched or reversed; transfers and card repayments are excluded; account totals equal the feed's | The feed itself can be wrong or late |
| `verify:parsers` | Every saved bank alert parses to the expected amount and merchant; fewer than 5% of this week's alerts were unreadable | A new wording is caught only after it appears |
| `verify:clock` | No future-stamped events; day keys match offsets | |
| `verify:push` | The morning brief push was served | Served is not read |
| `verify:setup` | Every setup step that was proven is still proven | |
| `verify:screentime` (weekly) | Our Instagram and TikTok minutes are within 15% of Screen Time's own figure | Needs the weekly alert or a screenshot |

Each check ships with a positive control: a known-bad fixture that makes it fail. A check that has never failed on purpose is not trusted.

Unit tests cover the derive functions with the golden days. Database tests cover the append-only trigger and row-level security.

---

## 16. Slices

### Slice 0: tonight, no code

Environment and phone settings from the RUNBOOK: charger out of the bedroom, sleep schedule, Screen Time limits, notifications stripped.

### Slice 1: "The ledger is alive", on David's phone by Sunday 13 December

Scope: session one's four bets; project, ledger, `ingest` with the reply channel; the phone pack (wake, dock, app sessions and both pauses, craving, note, check-ins, water, steps, taps and bank alerts); Today, Timeline, Money, Feeds, Setup, Inbox; the weekday timetable seeded from the spec and shown on Today; web push; nudges N1 to N4, N6, N8, N9, N13, N14; the clean tap; PocketSmith pull with the 90-day load, if David has connected it; the coded morning brief.

Exit tests, all shown on David's own phone:

1. Stop the alarm, and Today shows the wake time within 5 seconds.
2. Plug in, and the dock tile flips. Unplug in a simulated night, and N2 arrives within 60 seconds.
3. Open Instagram: the pause screen appears with minutes used, the choice is logged. Close it: minutes update.
4. Press the Action Button: craving logged, the replacement menu and his record appear. Ten minutes later N6 arrives. Resolve it, and Today updates.
5. Double Back Tap: the spoken note appears in the Inbox.
6. Pay with Apple Pay on the NAB card: the purchase appears in Money within 10 seconds with merchant and amount, marked unconfirmed. A fixture proves that the tap, the bank alert and the feed row for one purchase count once, and a fixture proves N9.
7. Turn the network off, make three events, turn it on: all three land once, in order, with true times.
8. Disable one automation: its feed turns red within its expected gap, and N14 fires.
9. Stop the alarm, and the coded morning brief arrives as a push within 10 seconds and opens in the app, with `served_at` recorded.
10. The Setup screen shows proof for every step done so far. Light and dark themes pass AA. The photo tour is delivered.

**Quit-day gate, Monday 14 December, 9pm.** Three things must work on his phone: the craving button end to end, the clean tap, and N1. If any does not, say so plainly in STATUS and point David to the paper fallback in the RUNBOOK. The quit date does not wait for software.

### Slice 1b: "Christmas armour", by Saturday 19 December

Day 10 to day 16 of being clean falls on Christmas and New Year's Eve. Scope: `plan.risk_event` with entry from the phone, N19 before and after each event, N18, the why line on the craving reply, the slip protocol, the Clean screen's basics, DOS Bored, and the calendar feed so the timetable sits in his phone's calendar. Exit test: an event entered for tonight produces the pre-event push with his role, line, leave time and cap, and the morning-after push.

### Slice 2: "The Chapter 1 engine", by 5 January

Scores and coverage, streaks, ladders and quotas, the evening replay, budgets and the worth-it swipe, wants and N17, card cycles and N16, the lift log, Sleep, Chapter, the Monday review, rewards and the why vault, craving windows from data, timetable editing and the calendar snapshot, the operator and its three runs, the restore drill.

### Slice 3: by 26 January

Personal rules with sample sizes, nudge experiments, the trading desk on the platform summary with the morning gate, income and the trail book, learning with explain-back, the business lab, mind and family, the Potential Index, forecasts, the Mac agent.

### Later

A native iPhone companion for what the web cannot do (live widgets, a craving timer on the lock screen, background Health sync, direct Screen Time data), and the shared tracker with Ellie. Ellie only ever gets access to the shared tracker.

---

## 17. Facts, decisions and known gaps

**Confirmed by David on 8 December**

- iPhone 17 Pro on iOS 26.6.2. He pays mostly with Apple Pay and every card is in Wallet.
- Spending is on credit cards for the points, cleared in full each month, and counted as normal spending. Westpac (Altitude Qantas Black, $8,900 limit) has been the main card and is being closed before its annual fee date of 11 January 2027. NAB (Qantas Rewards Signature, $6,000 limit) is the main card from now on.
- Pay lands in ubank. Up was his travel card and is used now and then. CommBank is used for the odd transfer. Super is with UniSuper. Shares are on Stake.
- Alerts come from the app itself. No Telegram.
- Claude Code works on his MacBook. Claude Code handles the whole build.
- About US$10 a month for the new Supabase project is approved.
- He sets the Screen Time passcode himself for now. The app's own Instagram and TikTok log is reviewed each Monday to see whether the limit is holding.
- Ellie already knows everything and is the person he tells. No separate "accountability partner" feature is needed.
- The PlayStation returns from repair around 22 December, lives in a room that is not the bedroom, and is time-limited. The number of hours is open.

**Open decisions** are in `docs/OPEN_QUESTIONS.md`, each with a default, so none of them blocks the build.

**Known gaps (shown on the Feeds screen, not hidden)**

| Gap | Why | Mitigation |
| --- | --- | --- |
| Anything in a Mac browser | No Mac sensing until slice 3 | Screen Time limits shared across devices; Mac agent later |
| Cash purchases | No trace | Self-report |
| Online card purchases, same day | Seen instantly only through bank alerts (iOS 27) | The feed, about a day later |
| Phone docked but inside the bedroom | A charger cannot be located | No charger in the bedroom |
| Sleep quality | No wearable | "Time off phone" only, labelled as such |
| Total Screen Time | Apple does not expose it to Shortcuts or web apps | Per-app sessions, plus the weekly alert if it can be captured, else a screenshot |
| PlayStation time | A console cannot be sensed | An NFC sticker on the console (tap to start, tap to stop), or his word in the evening check-in |
| Meals at home, alcohol amounts | Cannot be sensed | Optional taps |
| Conversations | Not tracked, by design | Voice notes when he chooses |
| Super balance | No feed | Quarterly entry, estimate between |
| Work activity at Chewzie | Employer data stays out | His own counts |
| Clean status | Self-reported | Purchase cross-check, optional test strips |

---

## 18. Out of scope for now

- A native app, App Store distribution, multi-user support.
- Any automated money movement or trade placement. The system reads; David acts.
- Financial, medical or legal advice. The system shows his own data against his own rules.
- The shared tracker with Ellie.
- An Up API integration.

---

## 19. Coverage map: every part of the spec

Nothing in the spec is dropped silently. Each part has a slice and a way in. "Sensed" means no input from David.

| Spec section | What is built | Slice | Way in |
| --- | --- | --- | --- |
| Model: check-ins | Morning and evening check-ins, feeling words | 1 | One tap, then voice |
| Model: passive signals | Wake, dock, pick-ups, steps, app sessions, places, purchases | 1 | Sensed |
| Model: day modes | Peak, Normal, Survival from the morning check-in and time off phone | 2 | Derived |
| Model: slip protocol | Three questions, back on plan at the next block | 1b | Voice |
| Model: cravings by need | Craving flow with the replacement menu per need | 1 | Action Button |
| Model: predicted dips | Dated dips loaded in advance, shown when reached | 2 | Seeded from the spec |
| Model: what the model learns | Rules about David with sample sizes | 3 | Derived |
| Model: honesty check | Felt against measured, shown side by side | 3 | Derived |
| Potential Index | Area scores, levels, three projections | 3 | Derived from ladders |
| Command Centre: Now card, score, rings | Today screen | 1, scores in 2 | Derived |
| Command Centre: risk radar | N5, craving windows, risk events | 1b, 2 | Derived, plus entered events |
| Command Centre: quotas, momentum | Weekly quotas against his own past weeks | 2 | Derived |
| Command Centre: opportunity cost | Deposit days, money not spent on vaping, time reclaimed | 1b, 2 | Derived |
| Command Centre: identity votes, counter-evidence | Tallies from completed actions | 3 | Derived |
| Rewards | Rewards David picks, unlocked by rungs | 2 | Typed once |
| Goals engine: ladders | Rungs with receipts; the spec's opening ladders seeded | 2 | Seeded, receipts sensed where possible |
| Goals engine: unfinished business | Project register, 7-day forced choice, kill log, stuck button | 2 | Typed or voice; N15 |
| Health: clean | Clean tap, streak, cravings, relapse map | 1, 1b | One tap |
| Health: sleep | Night derivation, N1, N2, N3 | 1 | Sensed |
| Health: morning anchor | Wake, no app before the walk, walk, top 3 | 1 | Sensed, plus voice |
| Health: movement | Gym sessions, steps, lift log, running rungs | 1, lifts in 2 | Sensed; lifts typed |
| Health: food | Takeaway count | 2 | Sensed from purchases |
| Health: screen time | Sessions, pause screen, weekly check | 1 | Sensed |
| Health: body | Weight, waist, photos monthly | 2 | Typed monthly |
| Health: Christmas plan | Risk events, N19 | 1b | Entered once per event |
| Health: daily body basics | Water sensed by sticker; the rest as taps in the evening check-in | 1, 2 | Tap |
| Health: admin, sick days | Dated reminders; a sick-day switch to Survival | 2 | Typed once; one tap |
| Money: sources | Section 9 | 1 | Sensed |
| Money: pay-day buckets | Shown, not moved: the system reads each bucket's balance | 2 | Sensed |
| Money: budget, pace | Limits from 90 days of data, pace, rollover | 1 pace, 2 budgets | Derived |
| Money: 48-hour rule | Wants and N17 | 2 | Voice |
| Money: worth-it swipe | Monday swipe on the 10 biggest discretionary spends | 2 | Swipe |
| Money: trigger watch | Spending after 8pm, on low-energy days, after a loss | 3 | Derived |
| Money: net worth, deposit date, savings rate | From balances, the trading summary and super | 2 | Sensed; super typed quarterly |
| Money: protection checks, admin | Dated tasks on the Chapter page | 2 | Typed once |
| Money: house and FHSS | A model with his and Ellie's inputs | 3 | Typed |
| Income: trail book, pipeline, quotas, forecast | His own counts and statements | 3 | Typed or voice; statements uploaded |
| Trading desk | Summary from the platform, the gate, the contract, the journal's human half | 3 | Sensed; plan and review typed |
| Learning academy | Modules, explain-back, spaced questions, books, podcasts | 3; pages and books in 2 | Voice and typed |
| Business lab | Idea capture, scoring, stages, budgets | 3; idea capture in 1 through the inbox | Voice |
| Mind, character | Belief audit, intentional speech, gratitude, wins archive, time ledger | 3; gratitude in 1 | Voice |
| Boredom training | DOS Bored | 1b | One gesture |
| Family, people | Parents' story project, weekly family items, dates | 3 | Voice; dates typed once |
| Faith | Parked. The morning slot stays free | - | - |
| Rhythm: timetable | Block templates and daily blocks (1), calendar feed (1b), editing (2) | 1 to 2 | Seeded from the spec; edited in the app |
| Rhythm: reviews at five speeds | Coded brief (1), evening check-in (1), Monday review (2), month-end (3), chapter end (3) | 1 to 3 | Mixed |
| Rhythm: forecast calls | Sealed and graded weekly | 3 | Typed |
| Rhythm: life admin | Dated reminders | 3 | Typed once |
| Chapter 1 checklist | Setup screen and Chapter page | 1, 2 | Proven by evidence |

---

## 20. Sources checked on 8 December 2026

- Apple, "New in iOS, iPadOS, macOS, watchOS, and visionOS 27" (Shortcuts): https://support.apple.com/en-au/149045
- MacStories, iOS and iPadOS 27 review, Shortcuts chapter: https://www.macstories.net/stories/ios-and-ipados-27-review/13/
- Apple, Shortcuts User Guide for Mac, "Run shortcuts from the command line": https://support.apple.com/guide/shortcuts-mac/apd455c82f02/mac
- Apple, web push for web apps: https://developer.apple.com/documentation/usernotifications/sending-web-push-notifications-in-web-apps-and-browsers
- NAB, card transaction alerts: https://news.nab.com.au/news/more-information-about-your-transactions and https://www.nab.com.au/help-support/personal-banking/manage-credit-card/push-notifications
- NAB, credit card repayments and autopay: https://www.nab.com.au/personal/credit-cards/manage-your-credit-card/credit-card-repayments-and-interest
- Westpac, notifications: https://www.westpac.com.au/personal-banking/online-banking/making-the-most/notifications/
- CommBank, transaction notifications: https://www.commbank.com.au/support/faqs/1118.html
- ubank, accounts: https://www.ubank.com.au/tips-and-guides/the-perks-of-having-ubank-accounts
- PocketSmith, feeds: https://learn.pocketsmith.com/article/500-feeds and developer documentation: https://developers.pocketsmith.com/docs
- Supabase, MCP server options (`project_ref`, `read_only`): https://supabase.com/docs/guides/ai-tools/mcp and pricing: https://supabase.com/pricing
- Claude Code documentation: memory https://code.claude.com/docs/en/memory.md, skills https://code.claude.com/docs/en/skills.md, MCP https://code.claude.com/docs/en/mcp.md, cloud scheduled tasks https://code.claude.com/docs/en/routines.md
- User reports on the Wallet transaction trigger: https://developer.apple.com/forums/thread/765516

None of the phone behaviour has been tested on David's iPhone yet. Session one does that.
