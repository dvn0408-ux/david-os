# Status

Updated 8 December 2026, 8:15pm, by Claude Code in session one (in progress). Rewritten at the end of every session.

**First thing served, 8 December, 8:07pm:** the app is installed on David's phone from its icon, he is signed in, the phone is registered for alerts and the test alert reached his Lock Screen through the real path (`nudge.sent` row, delivered). Sign-ups are closed: his is the only account. The ledger holds two `test.ping` lines and no real event yet; no device key has been issued.

| | |
| --- | --- |
| Served on David's phone | The installed app, signed in, with push alerts proven. No ledger line from the phone yet |
| Days lived on the system | 0 |
| Events a day | 0 |
| Nudges acted on | 0 (the test alert was tapped, but a tap is not yet recorded: see the gap below) |
| Current slice | 1, "The ledger is alive", due Sunday 13 December. Built in the order below |
| Next | Wednesday: iOS 27 after the alarm, then DOS Config, Log and Flush on the phone, the device key, and bets 1 and 4 |

**Known gap.** A tap on an alert opens the app but does not write `opened_at`. Friday's 10-minute craving follow-up needs opened and acted recorded, so the service worker and `push-send` get an `opened` call before then.

## Build order (decided 8 December, so the 14 December gate passes)

| When | What reaches the phone |
| --- | --- |
| Tue 8 Dec | Ledger, ingest and the device key, proven on the real database from the Mac. Done |
| Wed 9 Dec | iPhone on iOS 27.2. DOS Config, Log, Flush on the phone; bets 1 and 4 (triggers, import, offline queue) |
| Thu 10 Dec | Skeleton app installed at its permanent address, signed in, push canary (bet 2). Cut-off 12pm: if a signed shortcut with a trigger has not imported and fired, the four gate shortcuts are hand-built on the Mac |
| Fri 11 Dec | DOS Craving on the Action Button with the 10-minute follow-up push. Clean tap and morning confirmation. 10:15pm dock alert live for the first real night |
| Sat 12 to Sun 13 Dec | Today screen, Inbox, Money from Apple Pay taps (bet 3). Sun 6pm: the quit-day check |
| Mon 14 Dec | 6pm re-check. Devices leave the house |
| 16 to 19 Dec | PocketSmith, bank-alert capture rate, three-sighting matching, Timeline, Setup proof, design round and photo tour |

## Waiting on David

1. Tonight, if he has the minutes: RUNBOOK 4.2 steps 3 and 4 (David OS allowed in the Sleep Focus; previews when unlocked), the Apple Account check on the Mac (open question 4), purchase alerts in the NAB, ubank and CommBank apps (5.3), and the seven typed answers (why line, pause apps, spend-pause apps, pushes, NAB statement and due days, weekly cost of weed and vapes, Lock Screen previews).
2. Runbook 1.4 (Screen Time limit) and 1.5 (Instagram and TikTok off the Home Screen): deferred by David to a later night. The rest of Part 1 is done; the phone stays in the bedroom as the alarm (DECISIONS).
3. Wednesday morning: the iOS 27 update (RUNBOOK Part 2), after the alarm, never overnight. Then `phone`.

## Done so far

- 8 Dec: handover committed. Private repository `david-os` on GitHub (`dvn0408-ux`). Session-one questions answered and recorded in DECISIONS.
- 8 Dec: append-only ledger (`ledger.event`, trigger blocks update, delete and truncate for every role), the event-kind registry with a JSON schema per kind, `ledger.ingest` (device key, validation, idempotency, 4am day key, future stamps, per-event rejection, raw bodies kept 90 days), the `ingest` edge function. 42 database checks and a 12-request HTTP proof pass locally, and each fails when its protection is removed.
- 8 Dec: `scripts/set-secret.sh` (hidden input, declared names only, project guard), `scripts/new-device.sh` (key to the clipboard, hash in the database, revoke), `scripts/prove-ingest.sh` (local and remote).
- 8 Dec: real database created by David (RUNBOOK 3.4), linked, both migrations pushed, `ingest` deployed, remote proof PASS 12 of 12. `.mcp.json` and `.env` written with the project ref. The CLI's `db push` printed a pg-delta certificate error from its diff step on the first run (the link had been made from a shell without the access token); re-linking from the signed-in session wrote the missing files, and `supabase migration list` confirms both migrations applied.
- 8 Dec: web app skeleton (sign-in by emailed 6-digit code, installable manifest and service worker, Today and Setup screens) deployed to Vercel project `david-os` in Sydney at `https://david-os-five.vercel.app`. Push keys made and stored without being shown; `push-subscribe` and `push-send` deployed; `nudge.sent`, `ops.push_subscription` and `app.today_summary` on the real database. 52 database checks pass. Lesson: a Vercel project created before its code has no framework preset and serves only `public/`; `vercel.json` now pins `"framework": "nextjs"`.
- 8 Dec, 8:07pm: served. David installed the app, signed in, registered for alerts and received the test alert. The first "Turn on alerts" tap failed because the push functions did not answer the browser's preflight; fixed, redeployed, verified with a preflight from the Mac. Sign-ups then closed with `supabase config push`.
- 8 Dec: an independent review of the whole plan: 31 findings. The decisions taken from it are in DECISIONS; the questions for David are in OPEN_QUESTIONS 36 to 40.

## Files the documents mention that do not exist yet

| File | Written when |
| --- | --- |
| `docs/PHONE_SETUP.md` | After Wednesday's device tests (brief, section 8.7) |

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
| 1 | The phone logs events while locked and offline | Not tested. Server side proven: a late batch lands once with true times |
| 2 | Web push reaches the installed app | PASS, 8 Dec 8:07pm, iOS 26.6.2: registered, sent, delivered, seen on the Lock Screen and tapped |
| 3 | An Apple Pay tap carries merchant and amount for the NAB card | Not tested |
| 4 | Bank alerts can be captured; automations arrive inside imported shortcuts (iOS 27) | Not tested. Capture is best-effort by decision, never an exit test |

## Local development

`supabase start` runs on ports 55321 to 55329 (another project on this Mac holds the defaults). `supabase test db` runs the database checks; `supabase functions serve` then `scripts/prove-ingest.sh local` proves the endpoint. Scripts are written for the bash 3.2 that ships with macOS.
