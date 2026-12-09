# Status

Updated 9 December 2026, 5:35pm, by Claude Code during session three. Rewritten at the end of every session.

**On the phone today, proven:** craving button v1 (Action Button, works locked and offline, the plan line shown before the strength, line in the ledger at 2:25pm, the 10-minute check-in sent 2:36pm); the wake automation fixed (its Input was empty) and proven by a test alarm at 3:02pm; Shortcuts Advanced settings on (no delete pop-ups). **The app's screens were rejected by David at 4pm** ("worst I've seen", "where are the eight areas, the money"): a full rebuild of the whole app is under way and nothing on the phone changes until he picks a design from pictures.

| | |
| --- | --- |
| Served on David's phone | The installed app (old screens), alerts, the pack (craving button v1, wake, charger, Instagram and TikTok, note, water, morning, steps). Not yet proven: Apple Pay taps (Wallet automation Input is Transaction, correct; waiting for a real tap), bank alerts, DOS Evening |
| Days lived on the system | 0. Quit starts when the pen runs out (tonight or tomorrow); David says the time, Claude writes it with `ops.record_quit_start(last_use_at)` |
| Events a day | about 150 real lines today, mostly app opens |
| Nudges acted on | 1 (craving check-in, 8:15am) |
| Live on the server | Migrations to 20261209240000 applied and repaired: night rule, clean model, money fixes, day layer (morning card 9:00, 9pm plan, four window warnings days 1 to 14, Friday dinner alert 6:45pm with N1 held to 11:30pm, weekend plans, push cap 4), Clean headline (total clean days, answered N of N, weed and nicotine runs, out list, reward menu), slip times from the form. Functions rules, pull-pocketsmith, ingest, push-send deployed with the x-ops-secret door (401 proven). Web deployed. 1,485 database checks pass. Commit 9afbdaf pushed |
| Next | 1. The rebuild workflow finishes (below) and David picks from the pictures. 2. Build in stages, quit-week screens first, each through hostile review and a visual check before it reaches him. 3. Tonight: test alert under Sleep Focus at 10:20pm (T1) and the button after 10:15pm (T4b) |

**The rebuild (running at 5:35pm).** Workflow run `wf_79a105f2-2ec`, script `~/.claude/projects/-Users-dvn-Developer-david-os/16505012-61f1-4a88-a014-f76c1c017b66/workflows/scripts/david-os-rebuild-design-wf_79a105f2-2ec.js`, journal in the same project folder under `subagents/workflows/wf_79a105f2-2ec/journal.jsonl`. Resume with Workflow `{scriptPath, resumeFromRunId: "wf_79a105f2-2ec"}`; finished agents replay from cache. Stages: Understand (done: inventory.md, david.md, references.md, code.md), Map (done: MAP.md, 43 screens, phone and Mac), Design (three directions: instrument, living, editorial-pro), Judge (three lenses), Break, Final (final/shots/sheet.png, final/SYSTEM.md, final/BUILD_PLAN.md). Outputs in the scratchpad `rebuild/` folder, copied every 5 minutes to `.work/rebuild/` in the project (git-ignored, durable). `LIVE_STATE.md` there is the brief every agent reads, including David's phone-and-laptop rule. Then: send David the contact sheet, he picks, build from BUILD_PLAN.md.

**Lessons today.** Re-adding a signed shortcut never offers Replace (adds "Name 1"); from pack v2, triggered shortcuts become frozen stubs that run a body. Automations wrapping "Run Shortcut" need their Input set. Never put screens live without looking at them on a phone first; look at the live app in David's signed-in Chrome instead of asking him for screenshots. Do not ask him again what DECISIONS already holds.

**Reviewer's fixes still open:** Setup's browser checks fail on the Mac; the pre-quit cash question (LA ATM, 6 Dec) shows; the 3:02pm test alarm counts as the wake; raw bank strings and fake 4:00am times on Money; raw kind names on the Timeline. All are fixed by the rebuild, not patched.

## Waiting on David

0. Tonight: 10:20pm on the charger, Setup, Send a test alert, lock the phone, check it shows under Sleep Focus. After 10:15pm, one Action Button press: the night line shows, nothing rings.
1. When the pen runs out: the time, in chat.
2. nib: change its payment card from Westpac to NAB before the Westpac closure (he will do it later).
3. Pick the design from the pictures when they arrive.
4. Christmas plans: he tells Claude when known. Do not ask.

## Build order (decided 8 December, so the 14 December gate passes)

| When | What reaches the phone |
| --- | --- |
| Tue 8 Dec | Ledger, ingest, device key, app installed, push proven, the pack on the phone, bet 1 passed. Done |
| Wed 9 Dec | DOS Craving, the clean tap and the dock alert are built and live on the server (Tue night). Wednesday: the three shortcuts on the phone, Action Button, charger automations by hand, the craving test, the first real dock alert at 10:15pm |
| Thu 10 Dec | Reviewer's fixes; Today screen first cut; the Setup proof for every shortcut |
| Fri 11 Dec | DOS Craving on the Action Button with the 10-minute follow-up push. Clean tap and morning confirmation. 10:15pm dock alert live for the first real night |
| Sat 12 to Sun 13 Dec | Today screen, Inbox, Money from Apple Pay taps (bet 3). Sun 6pm: the quit-day check |
| Mon 14 Dec | 6pm re-check. Devices leave the house |
| 16 to 19 Dec | PocketSmith, bank-alert capture rate, three-sighting matching, Timeline, Setup proof, design round and photo tour |

## Waiting on David

0. Wednesday morning, at the Mac, unlocked: `scripts/build-pack.sh` in the Terminal tab (adds DOS Craving, DOS Docked, DOS Undocked; click Add Shortcut if asked). Then on the phone: RUNBOOK 4.4 step 1 (Action Button), 4.3 step 7 (the two charger automations), and the craving test in 4.3. If a Keychain dialog about the Supabase CLI is open on the Mac, allow it: it is the CLI's own saved database password.
1. Christmas week (every event 20 to 28 December: who, where, drinking or not, how he gets home), by Thursday 17 December. Quit week evenings (15 to 21 December) when he knows them.
2. Goodlife's reply confirming the NAB card; the card behind Apple Pay for Vodafone (Wallet). nib health insurance decision on Monday 2 February.
3. Broker names for the 22 December decision.
4. Monday 14 December evening: runbook 1.4, 1.5 and 6.6 (Screen Time, Home Screen strip, devices leave the house).

## Done so far

- 8 Dec: handover committed. Private repository `david-os` on GitHub (`dvn0408-ux`). Session-one questions answered and recorded in DECISIONS.
- 8 Dec: append-only ledger (`ledger.event`, trigger blocks update, delete and truncate for every role), the event-kind registry with a JSON schema per kind, `ledger.ingest` (device key, validation, idempotency, 4am day key, future stamps, per-event rejection, raw bodies kept 90 days), the `ingest` edge function. 42 database checks and a 12-request HTTP proof pass locally, and each fails when its protection is removed.
- 8 Dec: `scripts/set-secret.sh` (hidden input, declared names only, project guard), `scripts/new-device.sh` (key to the clipboard, hash in the database, revoke), `scripts/prove-ingest.sh` (local and remote).
- 8 Dec: real database created by David (RUNBOOK 3.4), linked, both migrations pushed, `ingest` deployed, remote proof PASS 12 of 12. `.mcp.json` and `.env` written with the project ref. The CLI's `db push` printed a pg-delta certificate error from its diff step on the first run (the link had been made from a shell without the access token); re-linking from the signed-in session wrote the missing files, and `supabase migration list` confirms both migrations applied.
- 8 Dec: web app skeleton (sign-in by emailed 6-digit code, installable manifest and service worker, Today and Setup screens) deployed to Vercel project `david-os` in Sydney at `https://david-os-five.vercel.app`. Push keys made and stored without being shown; `push-subscribe` and `push-send` deployed; `nudge.sent`, `ops.push_subscription` and `app.today_summary` on the real database. 52 database checks pass. Lesson: a Vercel project created before its code has no framework preset and serves only `public/`; `vercel.json` now pins `"framework": "nextjs"`.
- 8 Dec, 8:07pm: served. David installed the app, signed in, registered for alerts and received the test alert. The first "Turn on alerts" tap failed because the push functions did not answer the browser's preflight; fixed, redeployed, verified with a preflight from the Mac. Sign-ups then closed with `supabase config push`.
- 8 Dec: an independent review of the whole plan: 31 findings. The decisions taken from it are in DECISIONS; the questions for David are in OPEN_QUESTIONS 36 to 40.
- 8 Dec, evening: `app.setup_status`, `app.mark_opened`, the `/api/opened` route and the service worker's tap recording; Setup step 4 "The phone is logging". 64 database checks pass. The pack generator `phone/make.py`, `scripts/build-pack.sh`, `scripts/new-device.sh make` (key straight into the signed DOS Config). Ingest accepts the queue file as it is (14-check proof, remote PASS). Four device-only faults found with probe shortcuts and fixed in the generator. Mac test key `macbook-air` issued and revoked.
- 8 Dec, 11:05pm: the quit-week path on the server. Migrations `rules_and_record` and `review_fixes`: `nudge.rule`, `nudge.tick`, `ops.call_rules` on a one-minute cron, `ops.setting` (functions_url, owner_user_id, rules_last_tick), `app.record`, `app.clean_summary`, `ledger.reply`, Today with the open craving. Functions `rules` (new), `ingest` (reply channel) and `push-send` (shared sender) deployed. Web: Clean screen, `/api/record`, Now card, `?opened=` fallback, service worker fixes, API answers 401 in JSON. Pack: DOS Craving (menus, banner, timer, log, card), DOS Docked, DOS Undocked; `build-pack.sh` adds only what the library lacks. 124 database checks. Nothing reached the phone: screen locked.
- 8 Dec, 9:55pm: served. The phone's own key, DOS Config tapped on the phone, heartbeat and pings in the real ledger, bet 1 passed at 9:58pm, Setup step 4 green. PocketSmith connected to all four banks with a developer key stored (the first key was replaced after it printed on screen). Westpac subscriptions moved to NAB or cancelled: Claude, Netflix, Apple, Paramount+, GitHub, Supabase, Stake; Goodlife and Vodafone pending.

## Files the documents mention that do not exist yet

| File | Written when |
| --- | --- |
| `docs/PHONE_SETUP.md` | Only if a shortcut ever fails to import; the signed-pack path made it unnecessary on 8 December |

## Dates that do not move

| Date | What |
| --- | --- |
| Fri 11 Dec | The quit-week path live on the phone |
| Sun 13 Dec, 6pm | Quit-day gate: craving button, clean tap, dock alert. Re-check Mon 14 Dec, 6pm |
| Mon 14 Dec, evening | Devices leave the house |
| Tue 15 Dec | Quit date. Chapter 1 starts |
| Sat 19 Dec | Slice 1b, "Christmas armour" |
| Mon 21 Dec | Westpac closure call (fee date 11 January; last safe day Mon 4 Jan) |
| Tue 22 Dec | Broker decision due. PlayStation back from repair around now |
| Tue 5 Jan | Slice 2 |
| Tue 26 Jan | Slice 3. Chapter 1 ends |

## Bets (filled in during session one)

| # | Bet | Result |
| --- | --- | --- |
| 1 | The phone logs events while locked and offline | PASS, 8 Dec 9:58pm, iOS 27.2.1: two pings in Aeroplane Mode and one after landed in one batch with true times, none twice |
| 2 | Web push reaches the installed app | PASS, 8 Dec 8:07pm, iOS 26.6.2: registered, sent, delivered, seen on the Lock Screen and tapped |
| 3 | An Apple Pay tap carries merchant and amount for the NAB card | Not tested |
| 4 | Bank alerts can be captured; automations arrive inside imported shortcuts (iOS 27) | Library sync PASS (8 Dec). Triggers inside a file: FAIL by evidence (8 Dec, no trigger key in the file format); automations are made by hand once. Capture is best-effort by decision, never an exit test |

## Local development

`supabase start` runs on ports 55321 to 55329 (another project on this Mac holds the defaults). `supabase test db` runs the database checks; `supabase functions serve` then `scripts/prove-ingest.sh local` proves the endpoint. Scripts are written for the bash 3.2 that ships with macOS.
