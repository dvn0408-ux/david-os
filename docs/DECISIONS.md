# Decisions

One line each, newest first. A decision that replaces an older one says which. No rulings about rulings.

| Date | Decision | Decided by |
| --- | --- | --- |
| 8 Dec 2026 | The phone stays the alarm and charges in the bedroom; it cannot be heard from the monitor room. Replaces the no-charger-in-the-bedroom rule. The app measures overnight pick-ups and minutes on the phone after the alarm instead | David |
| 8 Dec 2026 | Wallet shows merchant and amount for the NAB card (open question 5), so the Wallet trigger is the first thing bet 3 tests | David, from Wallet |
| 8 Dec 2026 | No NFC stickers. Water is logged from a Lock Screen control that runs DOS Water; the dock sticker idea is dropped | David |
| 8 Dec 2026 | The app's permanent address is `https://david-os-five.vercel.app`. `david-os`, `davidos` and `dos-app` on vercel.app were all taken; Vercel assigned `david-os-five`. A custom domain can be added in front later without reinstalling, but the installed app keeps this address | Claude, within David's go-ahead for the Vercel project |
| 8 Dec 2026 | No GP visit and no Quitline before the quit date. The app and the paper card are the support | David |
| 8 Dec 2026 | Clean means no weed and no vaping. Nicotine replacement is allowed, logged as `nrt.used`, never a slip | David |
| 8 Dec 2026 | The 9pm tap means "clean so far". The day is confirmed by one tap when the 7:30am alarm is stopped. A day not confirmed by noon shows as unconfirmed and the streak does not advance | Claude, at David's request |
| 8 Dec 2026 | Every device and accessory leaves the house on the evening of Monday 14 December, the night before, not the morning of the 15th | David |
| 8 Dec 2026 | Build order: the quit-week path first (ledger, DOS Config, Log, Flush and Craving, the charger triggers, push, the craving and clean screens), live on the phone by Friday 11 December. PocketSmith, bank-alert parsing, three-sighting matching and the Timeline move to 16 to 19 December | Claude, so the 14 December gate can pass |
| 8 Dec 2026 | The quit-day check runs Sunday 13 December at 6pm and is re-checked Monday 14 December at 6pm. It reads the dock alerts actually sent on the nights before | Claude |
| 8 Dec 2026 | Apple Pay taps are the instant purchase source. Bank alerts are best-effort capture with a visible capture rate, never an exit test | Claude, after reports of the iOS 27 trigger missing alerts |
| 8 Dec 2026 | The device key is made by `scripts/new-device.sh` in David's own Terminal and goes to the clipboard without being shown. The phone's queue drops only lines the server lists as settled | Claude |
| 8 Dec 2026 | Dock time is 10:15pm everywhere. The spec and brief said 10:30 and 10:45 | Claude, following the runbook David lives by |
| 8 Dec 2026 | Vercel functions run in Sydney. Sign-in is an emailed code typed inside the app. Signups close once David's user exists, and every policy names his user id | Claude |
| 8 Dec 2026 | Local development runs on ports 55321 to 55329, so it never collides with another project on the Mac | Claude |
| 8 Dec 2026 | One connected place. The David OS app is the only thing David opens day to day. Phone gestures and sensors feed it without opening anything. PocketSmith, Supabase, Vercel, GitHub and Shortcuts are setup-only: when one needs him, the app says so | David |
| 8 Dec 2026 | Claude Code picks the strongest option on technical choices and says what it picked. David is asked about his life, money and accounts, and before anything that costs money, creates an account or cannot be undone | David |
| 8 Dec 2026 | The iPhone moves to iOS 27.2 or later on the morning of Wednesday 9 December, before the phone pack (open question 1) | David |
| 8 Dec 2026 | The private repository `david-os` lives on the GitHub account `dvn0408-ux` (open question 3) | David |
| 8 Dec 2026 | Action Button runs DOS Craving. Double Back Tap runs DOS Note (open question 6) | David |
| 8 Dec 2026 | Work is committed straight to `main`. No feature branches | David |
| 8 Dec 2026 | The Westpac card is closed before its fee date of 11 January 2027, not after two more statements | David, after checking the fee date |
| 8 Dec 2026 | Claude Code builds, deploys and maintains everything. Nothing is built in chat | David |
| 8 Dec 2026 | Alerts come from the app itself. No Telegram | David |
| 8 Dec 2026 | About US$10 a month for a new Supabase project is approved | David |
| 8 Dec 2026 | Spending stays on credit cards for the points, cleared in full monthly, counted as normal spending on the day of purchase | David |
| 8 Dec 2026 | NAB is the main card from now on. Pay lands in ubank. Up is the travel card | David |
| 8 Dec 2026 | No Up API integration: Up is covered by bank alerts and the PocketSmith feed like every other bank | Claude, follows from the above |
| 8 Dec 2026 | The morning brief is written by code in slice 1. Claude's judgement is added in slice 2 through a narrow connection limited to this project | Claude, to keep law 7 and the project boundary |
| 8 Dec 2026 | David sets the Screen Time passcode himself for now. The app's own log is reviewed each Monday | David |
| 8 Dec 2026 | The PlayStation returns around 22 December to a room that is not the bedroom, with a weekly limit | David |
| 8 Dec 2026 | Ellie already knows everything and is the person David tells. She only ever gets access to the shared tracker, which is built later | David |
| 8 Dec 2026 | PocketSmith for all banks. UniSuper entered by hand each quarter. Stake stays with the trading platform. No athletedata, no Sharesight, no self-managed super fund for now | David |
| 8 Dec 2026 | Three non-negotiables: clean, the morning anchor, movement | David |
| 8 Dec 2026 | Quit date for weed and vaping: 15 December 2026 | David |
| 8 Dec 2026 | Personal tracker first. The shared tracker with Ellie later | David |
- 8 Dec: sign-ups closed on the real project after David's first sign-in. One account, his, for the life of the system. A new phone signs in with the same email.
- 8 Dec: every function the app calls answers the browser's preflight and names the app's address as the only allowed origin. Found when the first "Turn on alerts" tap failed on the phone.
- 8 Dec: the MacBook and the iPhone are on the same Apple Account, so shortcuts and the clipboard move between them (open question 4 closed).
- 8 Dec: a Home Screen web app can be allowed through the Sleep Focus; David OS is on that list, and its previews show only when unlocked. The VERIFY on RUNBOOK 4.2 is cleared.
- 8 Dec: no NAB autopay. David pays the full statement by hand when it issues. The app reminds him on statement day and shows the due day on Money, once he gives both days.
- 8 Dec: purchase alerts are on in the NAB, ubank and CommBank apps.
- 8 Dec: pause screen for Instagram and TikTok; YouTube has its time counted and no pause (question 7).
- 8 Dec: spend pause for Uber Eats and every food-delivery or shopping app on the phone: DoorDash, Menulog and Amazon where installed. Any that is not installed is skipped at import (question 8).
- 8 Dec: no fixed ceiling on pushes. David's rule: as many as are useful. Usefulness is measured: every rule's acted-on rate is on the Alerts screen, and a rule that is rarely acted on is cut. Quiet hours 10:45pm to 7:30am stand, with the 10:15pm dock alert before them and the morning brief at the alarm (question 11).
- 8 Dec: NAB statement issues on the 6th or 7th of the month, due on the 21st. No autopay. Reminder on the 7th and a "pay by" line on Money until paid (question 14).
- 8 Dec: weed and vapes cost about $150 a week, combined. "Money not spent" counts from that, tier estimated, from 15 December (question 15).
- 8 Dec: neutral alert titles, previews only when unlocked, nothing from the app on screen while screen-sharing on the Mac (question 36).
- 8 Dec: his why line is "Remember your potential." Shown on the craving screen from Friday 11 December, seeded with the craving slice (question 16 closed).
- 8 Dec: no NFC stickers. Water is logged by triple Back Tap (DOS Water), with "Hey Siri, log a bottle" as the second path. Double Back Tap stays DOS Note. An NFC card he already owns may be tried later; nothing is bought.
- 8 Dec: tonight's remaining jobs that need the phone (two-factor on the four accounts, PocketSmith, runbook 1.4 and 1.5) wait until the iOS 27 update has restarted the phone.
- 8 Dec: no paper card and no Lifeline line (question 40 closed). The fallback for the quit-day gate is DOS Craving working with no network: menu, why line, replacements and timer run on the phone, the log queues. Design requirement for the craving slice, not an option.
- 8 Dec: Westpac statements and a transactions export go in `private/westpac/` on the Mac, ignored by git; Claude reads them to list recurring merchants. David signs in to the bank and changes the card at each merchant; Claude never handles a bank login or a card number.
- 8 Dec: the Screen Time limit (RUNBOOK 1.4) and the Home Screen strip (1.5) start on 15 December; both are done on the evening of Monday 14 December with the devices-out step. FileVault was already on.
- 8 Dec: the phone pack is generated by `phone/make.py`, signed on the Mac with `shortcuts sign --mode anyone`, added on the Mac, and carried to the iPhone by the Shortcuts library. The device key goes from `new-device.sh` straight into the signed DOS Config file; no clipboard, no typing on the phone.
- 8 Dec: the offline queue is a text file in the Shortcuts folder of iCloud Drive (`DavidOS/queue.txt`), appended first and deleted only after the server answers with a count. It works on iOS 26, 27 and macOS; the iOS 27 storage actions are not used. A body the server refuses outright is parked in `dead.txt` so the queue cannot jam.
- 8 Dec: the Mac tests the pack with its own key (`macbook-air`), revoked once the phone's key is live. One Shortcuts library serves both devices, so DOS Config carries the phone's key after that; the Mac gets its own path in slice 3.
- 8 Dec: spend-pause apps are Uber Eats, Shop, Guzman y Gomez, MyMacca's, KFC and Hungry Jack's. Push alerts have no daily cap; usefulness is measured by the acted-on rate. nib health insurance stays on the Westpac card until a decision on Monday 2 February (renewal 18 March). Stake Black cancelled.
- 8 Dec: David's weekday as he gave it: wake 7:30, work fully remote 7:30 to 4, gym (Goodlife Jindalee, short drive) between 11 and 1 depending on meetings, dinner 6:30 to 7:30, dock alert 10:15pm. The Today screen and the first rules are built on this. Weed and vapes sit by the bed and go before Monday 14 December. Bank statement exports for NAB, ubank and CommBank are not needed while PocketSmith's feeds hold at least three months; the photo tour is dropped.
- 8 Dec: rules are rows in `nudge.rule`. A one-minute tick (`pg_cron` calls the `rules` function through `pg_net`) queues what is due and sends it. The endpoint takes no key: it is idempotent, so a stranger calling it does no more than the next minute would. An alert not sent within 20 minutes of being queued is retired, never sent late.
- 8 Dec: N1 (the dock alert) fires at 10:15pm and 10:45pm when the latest charger event of the last 24 hours is not a connect; no charger event at all counts as not docked. N6 fires 10 to 40 minutes after a craving with no resolution. Both are exempt from quiet hours. Alerts go only to the owner's devices (`ops.setting owner_user_id`).
- 8 Dec: the app writes to the ledger as the device named `app` through `app.record()`, as the signed-in user. That device's key was discarded at creation, so nothing outside the app can use it.
- 8 Dec: the clean streak ends on a slip the same day, not at 4am, and a clean mark counts for the day it names. A day with one substance unmarked ends the run: unmeasured is not a pass.
- 8 Dec: a shortcut file cannot carry an automation (no trigger key exists in the file format; the second half of bet 4 fails by evidence). The charger automations are made by hand on the phone once, RUNBOOK 4.3 step 7.
- 8 Dec: DOS Docked and DOS Undocked carry no battery level until the way the number renders inside the text is proven on the phone. The schema does not need it, and the dock line must land.
- 8 Dec: DOS Craving shows the replacement banner and starts the timer before it logs, because a failed post stops the chain; offline, the line is queued and the banner already seen. The server's card with his record follows when online.
- 9 Dec: his why line in full is "Remember your potential. God's watching." On the craving card, the Clean screen and the pack's banner (migration why_line; pack rebuild pending).
- 9 Dec: pay is recognised by the ubank payee text containing "chewzie" ("DIRECT CREDIT CHEWZIE PTY LTD"), stored as ops.setting income_payee_pattern (question 13 closed).
- 9 Dec: total monthly outgoings cap is $3,000 all in, rent $1,600 of it; the pace line on Money runs against the $3,000 and the discretionary room is what is left after rent and the recurring bills found in the feed (ops.setting money_month_limit, rent_monthly).
- 9 Dec: Christmas-week events are not known until the day, so entry is a one-tap form in the app on the day; the pre-event alert fires 60 minutes before an entered event, and week one's alcohol cap is zero (questions 17 and 37).
- 9 Dec: PlayStation limit one hour a day (question 18). Bedroom TV: no timer plug, he turns it off (question 19). Nothing relies on the Westpac card; the US-trip travel insurance has lapsed with the trip (question 39). The name stays "David OS" until he picks one.
- 9 Dec: alarm 7:30 weekdays, 8:30 weekends. Gym four times a week, usually Monday to Thursday, between 11 and 1, flexible: the quota is the four. Fully working from home. In bed by 11 at the latest. Water: a one-litre bottle, two a day minimum, three ideal. NAB: no autopay, paid from ubank; statement about the 6th, due about the 21st to the 25th (the feed confirms). Craving windows as he guesses them before data: after waking about 8 to 8:30, lunch, 4 to 5 when work ends, dinner, bed. All stored in ops.setting.
- 9 Dec: no fun-money line; he would rather save or invest. Big commissions go mostly to deposit, investing or trading, no emergency fund (split 80 deposit and investing, 20 trading pot, settable). Alcohol is not a problem for him; the event cap stays a number set per event, default two. Rewards chosen by Claude, swappable: 72 hours clean, a Saturday with no screen limits and the PlayStation; first four-gym week, one piece of gym kit under $150; first month under $3,000, the difference moved to the deposit and shown on Money. Self-forecasts wait until he has seen one (questions 21, 22, 23, 27).
- 9 Dec: the hard craving windows are waking (coffee about 8:30, then outside with the laptop), lunch and bed; 4 to 5 and dinner are easy. Devices are binned on Monday 14 December evening; nobody nearby uses. Afternoons after work: a walk, then learning or building, 4 to 6. Wind-down chosen by Claude: dock 10:15, read in bed, lights out by 11, a show only Friday and Saturday. Takeaway cap one a week. Ellie two or three evenings a week. His line: "Nah, I'm good." Weekday timetable seeded from this (ops.setting weekday_timetable). Gym program to come.
- 9 Dec: now about a quarter of weed and one vape a week, about $150 a week together; he falls asleep stoned every night, sleeps 10:30 or 11 to 7:30 or 8; one or two coffees, the last at lunch; everyone close knows he is stopping; pickleball on weekends. Week-one sleep plan ruled by Claude (ops.setting week_one_sleep_plan): fixed 7:30 wake, dock at 10, read, up and read on the couch if awake over 30 minutes, no coffee after 1pm, training before 1pm, the sleep points held out of the score for 15 to 21 December while time off phone stays measured.
- 9 Dec: gym program is Ottermode V2 upper only, Monday to Thursday (data/gym_program.md): bench from 65 kg toward 90 kg by about March, 2.5 kg a week; protein 130 to 145 g; water target raised to three litres, four on the program's word.
- 9 Dec: the last attempt (March 2025, about a month, ended at a mate's house with a weed pen he then bought) sets the rules: the danger window is days 21 to 45, not week one; any evening at someone's place is a risk event with the visit protocol; an evening transfer to a person is asked about once the next morning; the guard is raised by the system at days 21 and 28.
- 9 Dec: Ethan is the one who uses and has been told. After the line he changes the subject. The relapse thought was the reward need ("I earned it after the gym"), so a sixth window sits after the gym and the reward card answers that thought.
- 9 Dec: no nicotine replacement (his call, offered and declined); no Ellie Focus; bedtime book Atomic Habits, from the weekend.
