# Status

Updated 8 December 2026, 11:25pm, by Claude Code at the end of session two. Rewritten at the end of every session.

**Nothing new proven on the phone tonight.** The server side of the quit-week path is live and the installed app has a Clean screen, but the three new shortcuts (DOS Craving, DOS Docked, DOS Undocked) could not be added to the library because the Mac's screen was locked, and no craving has been logged. Wednesday morning's first job is one command and a five-minute phone test.

| | |
| --- | --- |
| Served on David's phone | The installed app (now with Clean, the craving follow-up card and the clean tap), alerts, and the pack: DOS Ping writes a real ledger line, online or offline |
| Days lived on the system | 0 (quit date 15 December) |
| Events a day | 7 yesterday, all test lines; 0 real lines yet |
| Nudges acted on | 0. The first rule-sent alert will be the dock alert at 10:15pm Wednesday |
| Current slice | 1, "The ledger is alive", due Sunday 13 December |
| Next | Wednesday: add the three shortcuts (`scripts/build-pack.sh`), the Action Button, the two charger automations by hand, the craving test with its 10-minute alert. Then the Setup proof for the tick and the remaining reviewer items |

**Live on the server since 11:05pm.** Rules are rows (`nudge.rule`: N1 dock alert, N6 craving follow-up). `pg_cron` calls the `rules` function every minute through `pg_net`; every run so far answered 200 and `ops.setting rules_last_tick` moves each minute. `app.record` lets the app write clean marks and craving verdicts as the device `app`. `ledger.reply` gives the phone its craving card (why line, replacements, record). `app.clean_summary` feeds the Clean screen. 124 database checks pass (42 ledger, 22 app, 60 nudge), each rule with a known-bad fixture. A hostile review by fresh agents raised 24 findings; the ones that matter for the quit week are fixed (streak ends on a same-day slip; a dock before 9pm counts; marks count for the day they name; stale alerts retired, never sent late; alerts only to the owner; the cron fails loudly when unset). Left for Thursday: tier legend on screens, numbers that open their ledger lines, the Setup step for the tick, the pack's device VERIFYs below.

**Lessons tonight.** `supabase db push` and `supabase start` read the database password from the macOS Keychain and hang on a Keychain prompt in Claude's shell; the migrations were applied with `supabase db query --linked -f <file>` and recorded with `supabase migration repair --status applied`, and the checks ran in a plain `supabase/postgres` container (the stack's `auth.uid()` and `auth.users.email_confirmed_at` shimmed in). Shortcuts cannot import a file while the screen is locked. A shortcut file cannot carry an automation: bet 4's second half fails by evidence (no trigger key exists in the file format; triggers are rows in the Shortcuts database), so the charger automations are made by hand once.

**VERIFY on the phone (Wednesday).** The Choose from Menu and Start Timer actions as generated; the intensity arriving as a number, not a string; the craving card after a logged craving; the reply card's If on a null `show`; that a hand-made charger automation runs DOS Docked with the screen locked; the N6 push at +10 minutes; the dock alert at 10:15pm if the phone is off the charger.

**Reviewer's fixes still open** (from the 8 December reviews): Setup steps 2 and 3 on server evidence; error states for the Setup rpc; a Setup step for the rules tick (red when `rules_last_tick` is older than three minutes); the tier legend and "everything opens" on Clean and Today; tests for a revoked device in `setup_status`; the pack's battery level once its rendering is proven.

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
