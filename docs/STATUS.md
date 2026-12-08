# Status

Updated 8 December 2026, 10:05pm, by Claude Code at the end of session one. Rewritten at the end of every session.

**Served tonight.** The app is installed on David's phone, signed in, with push alerts proven (bet 2). The phone pack (DOS Config, DOS Log, DOS Flush, DOS Ping) is on the phone with its own device key, and the phone has written its first real lines to the ledger: a heartbeat at 9:55pm and six test pings. Bet 1 passed at 9:58pm: two pings tapped in Aeroplane Mode and one after landed in one batch, each with its true time, none twice. Setup step 4 is green. An alert tap now records `opened_at`. The phone is on iOS 27.2.1 and alerts survived the update.

| | |
| --- | --- |
| Served on David's phone | The installed app, alerts, and the pack: DOS Ping writes a real ledger line, online or offline |
| Days lived on the system | 0 (quit date 15 December) |
| Events a day | 7 today, all test lines |
| Nudges acted on | 0. Taps on an alert are now recorded; nothing has asked for an action yet |
| Current slice | 1, "The ledger is alive", due Sunday 13 December |
| Next | Wednesday: DOS Craving on the Action Button with the 10-minute follow-up push, the clean tap, the 10:15pm dock alert. Then the reviewer's fixes (below) |

**Lessons from the pack, so they are not relearned.** Shortcuts on macOS 26 takes the content of "Append to File" and the date of "Format Date" as inline text tokens (`WFTextTokenString`), not as bare attachments; the inline "Current Date" token with a custom format renders blank; "Delete Files" asks unless `WFDeleteFileConfirmDeletion` is false, and iOS asks once anyway; the phone-side joining of lines was moved to the server, which accepts the queue file as it is. Every fault was found only by running on the device, with probe shortcuts; the generator carries the fixes.

**Reviewer's fixes still open** (from the 8 December review of the opened tap and Setup): `sw.js` should await and catch `client.navigate` and fall back to `?opened=<id>` when the record call fails; Setup steps 2 and 3 should turn green on server evidence, not browser state; the `/api/opened` route should answer 400 on a bad id; error states for the Setup rpc; tests for a revoked device in `setup_status`, a stranger's subscription in `mark_opened`, and the push TTL for the dock alert. Do these before Friday's craving follow-up relies on `opened_at`.

## Build order (decided 8 December, so the 14 December gate passes)

| When | What reaches the phone |
| --- | --- |
| Tue 8 Dec | Ledger, ingest, device key, app installed, push proven, the pack on the phone, bet 1 passed. Done |
| Wed 9 Dec | DOS Craving with the 10-minute follow-up, clean tap, dock alert; bet 4 (a signed shortcut with a trigger arrives switched off and fires) |
| Thu 10 Dec | Reviewer's fixes; Today screen first cut; the Setup proof for every shortcut |
| Fri 11 Dec | DOS Craving on the Action Button with the 10-minute follow-up push. Clean tap and morning confirmation. 10:15pm dock alert live for the first real night |
| Sat 12 to Sun 13 Dec | Today screen, Inbox, Money from Apple Pay taps (bet 3). Sun 6pm: the quit-day check |
| Mon 14 Dec | 6pm re-check. Devices leave the house |
| 16 to 19 Dec | PocketSmith, bank-alert capture rate, three-sighting matching, Timeline, Setup proof, design round and photo tour |

## Waiting on David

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
| 4 | Bank alerts can be captured; automations arrive inside imported shortcuts (iOS 27) | Half proven: signed shortcuts added on the Mac reached the phone through the library within a minute. Triggers not yet tested. Capture is best-effort by decision, never an exit test |

## Local development

`supabase start` runs on ports 55321 to 55329 (another project on this Mac holds the defaults). `supabase test db` runs the database checks; `supabase functions serve` then `scripts/prove-ingest.sh local` proves the endpoint. Scripts are written for the bash 3.2 that ships with macOS.
