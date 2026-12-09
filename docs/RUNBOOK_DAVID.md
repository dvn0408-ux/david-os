# Your runbook: every step only you can do

Version 1 · 8 December 2026 · Claude Code keeps this file current

Claude Code builds everything. This is the list of things it cannot do for you: taps on your phone, bank logins, approvals, and the quit itself.

**How to use it**

- Do the parts in order. Each step says what you should see afterwards.
- If you see something else, stop and type `stuck:` followed by what you see, in Claude Code.
- Menu names are from iOS 26 and 27 and can move between versions. If a name is not where this says, pull down on the Settings screen and search for it.
- Steps marked **(with Claude Code)** happen during a session, and it will prompt you.

## Dates

| Date | What |
| --- | --- |
| Tonight, Tue 8 Dec | Part 1 (1.4 and 1.5 can wait), the database (3.4, done), the app on the phone with alerts (4.1 and 4.2), purchase alerts in the bank apps (5.3) |
| Wed 9 Dec | Part 2: update the iPhone. Then type `phone` for the first device tests |
| Fri 11 Dec | The quit-week pack on your phone: craving button, clean tap, dock alert (Part 4) |
| Sun 13 Dec, 6pm | Part 6.5: the quit-day check. Re-check Mon 14 Dec, 6pm |
| Mon 14 Dec, evening | Every device and accessory leaves the house (Part 6.6). Screen Time limit and the Home Screen strip (1.4, 1.5) |
| Tue 15 Dec | Quit date |
| 16 to 19 Dec | Part 5: banks connected, money on the Money screen |
| By Sat 19 Dec | Christmas events entered (Part 6.3) |
| Tue 22 Dec | Broker decision (Part 7.3) |
| Week of 14 Dec, and no later than Mon 4 Jan | Westpac card closed (Part 5.6). Its fees land on or after 11 January |

## Your time

| Part | Minutes |
| --- | --- |
| 1. Tonight | 25 |
| 2. Update the iPhone | 10 of yours, 30 of waiting |
| 3. Start the build | 20 |
| 4. Phone setup | 30 |
| 5. Money | 60, over several days |
| 6. Before the 15th | 30 |
| 7. This week's other jobs | 60 |

---

## Part 1. Tonight (25 minutes, no software)

### 1.1 The charger

Decided on 8 December: the phone charges in the bedroom and is the alarm, because it cannot be heard from the monitor room. The app counts every pick-up after the 10:15pm dock and every minute on the phone after the alarm, and shows both each morning.

### 1.2 Set the sleep schedule and the alarm (5 min)

1. Open the **Clock** app, then **Alarms**.
2. At the top is **Sleep | Wake Up**. Tap **Change** (or **Set Up** if you have never used it), then **Edit Sleep Schedule in Health**.
3. Set **Bedtime 10:45 PM** and **Wake Up 7:30 AM**, active every day.
4. Turn **Alarm** on. Turn **Snooze** off. Pick a loud sound.
5. Set **Wind Down** to 30 minutes, so it starts at 10:15 PM.
6. Go back to Alarms and switch off or delete every other morning alarm.

You should see: one wake-up alarm, 7:30 AM, every day, snooze off.

Why snooze is off: stopping the alarm is how your wake time gets recorded, and you have to walk to the phone to do it.

### 1.3 Test that you can hear it (3 min)

1. Add an ordinary alarm for 2 minutes from now.
2. Put the phone on its charger. Lie on your bed with the doors as they will be overnight.

You should hear it clearly. If not: **Settings > Sounds & Haptics**, raise the **Ringtone and Alerts** slider and try a different sound. Delete the test alarm afterwards.

### 1.4 Screen Time limit for Instagram and TikTok (8 min)

Decided 8 December: done on the evening of Monday 14 December, with 6.6, so it starts on the 15th.

1. **Settings > Screen Time**. If it is off, turn it on.
2. Scroll to the bottom: **Lock Screen Time Settings**. Set a 4-digit passcode that is different from your phone passcode. Enter your Apple Account when asked, for recovery.
3. Tap **App Limits > Add Limit**.
4. Open the **Social** category and tick **Instagram** and **TikTok** only.
5. Scroll to **Websites > Add Website**. Add `instagram.com`, then `tiktok.com`.
6. Tap **Next**. Set **1 hr 0 min**, every day. Turn **Block at End of Limit** on. Tap **Add**.
7. Back on the Screen Time page, turn **Share Across Devices** on, so the Mac counts toward the same hour.

You should see: one limit covering Instagram, TikTok and two websites, 1 hr, every day.

Leave **Downtime** off for now. Claude Code will test that it does not block the app before you use it.

### 1.5 Strip the pull (4 min)

Decided 8 December: done on the evening of Monday 14 December, with 1.4.

1. **Settings > Notifications > Instagram**. Turn **Allow Notifications** off. Do the same for **TikTok**.
2. On the Home Screen, touch and hold **Instagram**, then **Remove App > Remove from Home Screen**. Do the same for **TikTok**.

You should see: neither app on any Home Screen page. They are still in the App Library.

### 1.6 Make NAB the card you pay with (2 min)

1. **Settings > Wallet & Apple Pay > Default Card**. Choose the **NAB** card.
2. From now on, put nothing new on the Westpac card.

You should see: the NAB card at the front when you open Wallet.

### 1.7 Check what Wallet knows (1 min)

1. Open **Wallet** and tap the **NAB** card.

If you see a list of recent purchases with shop names and amounts, your taps can be logged the moment you pay. Tell Claude Code what you saw. It is question 5 in its list.

### 1.8 Tonight

- 10:15pm: phone on the charger, and not picked up again.
- 10:45pm: lights out.
- 7:30am: walk to the phone, stop the alarm, drink a glass of water.

---

## Part 2. Update the iPhone (recommended, Wednesday morning)

You are on iOS 26.6.2. iOS 27 lets the phone log your bank's purchase alerts and lets the phone setup arrive mostly ready-made. Doing it before the build means everything is tested once, on the version you will live on. If you would rather not, tell Claude Code "staying on iOS 26" and skip to Part 3.

Do this in the morning, after the alarm, never overnight.

1. **Settings > [your name] > iCloud > iCloud Backup > Back Up Now**. Wait for "Last successful backup" to show today.
2. **Settings > General > Software Update**. Choose iOS 27. It may sit lower on the screen under **Also Available**. Tap **Update Now**. Keep the phone on Wi-Fi and on the charger. Allow about 30 minutes.
3. When it restarts: **Settings > General > About**. **iOS Version** should read 27.2 or later.
4. **Settings > General > Software Update > Automatic Updates**. Turn off the automatic installing of iOS updates. Leave security responses on. Turn installing back on after 26 January.
5. Check that the 7:30 alarm (Clock) and the 1-hour limit (Screen Time) are still there.
6. On the Mac: **Apple menu > System Settings**, your name at the top. It should be the same Apple Account as on the iPhone.

You should see: iOS 27.2 or later, the alarm and the limit unchanged, and the same Apple Account on both devices.

---

## Part 3. Start the build (20 minutes)

### 3.1 Put the folder in place

Done on 8 December. The folder is `~/Developer/david-os`, and the private repository `david-os` is on GitHub under `dvn0408-ux`. Never unzip the handover into it again.

### 3.2 Start Claude Code (1 min)

1. Open the **Claude** app, **Code** tab, and open a session in the folder `~/Developer/david-os`. (Or in **Terminal**: `cd ~/Developer/david-os && claude`.)
2. Type `next` and press Return.

You should see five lines: Served, Broken, This session, Need from David, Risk.

If you see anything else, type: `Read CLAUDE.md and follow the session protocol.`

### 3.3 Answer its first questions

Answered on 8 December. In every session, say **go ahead** when you agree with what it proposes, and nothing starts before that.

**Your own Terminal tab.** Some commands are yours to run, so the value you type never reaches Claude. Open **Terminal**, then paste `cd ~/Developer/david-os` and press Return once; the commands in this runbook are typed into that window.

### 3.4 Create the database yourself (5 min, costs about US$10 a month)

You create this one, so you see the price before you confirm and the password never passes through Claude.

1. Go to `supabase.com/dashboard` and sign in.
2. Click **New project**. Organisation: **dvn0408@gmail.com's Org**.
3. Name: `david-os`.
4. Database password: click **Generate a password**, copy it, and save it in your password manager as "david-os database".
5. Region: **Oceania (Sydney)**.
6. Read the cost shown, then click **Create new project**. Wait about 2 minutes.
7. Open **Project Settings > General** and copy the **Project ID**. It is 20 letters.
8. Paste the Project ID into Claude Code. It is not a secret.

You should see: three projects in your dashboard. `trading-platform` and `finance-os` are untouched.

### 3.5 Approvals it will ask for (5 min) (with Claude Code)

Each opens your browser. Approve only what Claude Code has just told you to expect.

| It says | You do |
| --- | --- |
| GitHub sign-in | Approve in the browser. It creates one private repository, `david-os` |
| Supabase connection | Sign in and choose your organisation. The connection is limited to the `david-os` project |
| Linking the database | It gives you a command. Type the database password from your password manager when asked. Nothing shows as you type |
| Vercel sign-in | Approve. It creates one new project. It does not touch `trading-platform-app` |

### 3.6 Keys and passwords

- When Claude Code needs a key, it gives you a command to run in a **second Terminal tab** (press Command-T). The command asks for the key with hidden typing.
- Paste keys there. Never paste a key or password into the conversation.
- Save each key in your password manager first.

---

## Part 4. Phone setup (30 minutes) (with Claude Code)

Do this when Claude Code says the phone pack is ready. Type `phone` and it takes you through these one at a time, checking each on its side.

### 4.1 Install the app

1. On the iPhone, open **Safari** and go to `david-os-five.vercel.app`. (Not `david-os`: that one belongs to someone else.)
2. Tap **Share**, then **Add to Home Screen**, then **Add**.
3. Close Safari. Open the app from its new icon. Always use the icon.
4. Sign in with your email. Type the 6-digit code it emails you. Only two codes an hour can be sent, so type it carefully.

You should see: the app opens full screen, with no Safari bar.

### 4.2 Turn on alerts

1. In the app, tap **Setup** at the bottom. Tap **Turn on alerts**, then **Allow** on the iPhone's prompt. The step turns green.
2. Tap **Send a test alert**. Lock the phone.

You should see: "David OS is connected" on the Lock Screen within a minute. Tap it: the app opens on Setup.

If none arrives: **Settings > Notifications**, find **David OS**, turn **Allow Notifications** on. Check that no Focus is on. Then tap **Send another**.

3. **Settings > Focus > Sleep > Apps**, and add **David OS** to the allowed list, so the 10:15pm alert gets through Wind Down. Done 8 December.
4. **Settings > Notifications > David OS > Show Previews > When Unlocked**, so nothing about cravings shows on the Lock Screen.

### 4.3 Add the shortcuts

The shortcuts are built and signed on the Mac, added there, and the Shortcuts library carries them to the iPhone on its own. Nothing is typed on the phone. The first seven went on 8 December. The pack now has twenty-one: Log, Flush, Ping, Craving, Docked, Undocked, Wake, Instagram Opened, Instagram Closed, TikTok Opened, TikTok Closed, Tap, Bank NAB, Bank ubank, Bank CommBank, Bank Up, Note, Water, Morning, Evening, Steps, plus Config. The single DOS Bank of 8 December is gone: one bank shortcut per bank app, so every alert carries its bank.

1. On the Mac, screen unlocked, in your own Terminal tab, paste this and press Return:

```
scripts/build-pack.sh
```

   If it answers `no such file or directory`, the tab is not in the project folder. Paste `cd ~/Developer/david-os`, press Return, then paste the command again. Every command in this runbook is typed from that folder.

   It adds only the shortcuts the library lacks. When every one is already there it answers "already in the library, not reopened: …" and then "nothing to add": that is the right answer, nothing is wrong. When some were missing it ends with "Added n:" and their names (or "Added n of m" with the ones still missing). Most of the time Shortcuts adds them on its own; if a window with **Add Shortcut** appears, click it. `scripts/build-pack.sh --list` shows which are in and which are not.
2. Then paste this and press Return. It makes the phone's key, builds **DOS Config** with the key inside, and adds it. The key is never shown, copied or typed anywhere. Done 8 December; only for a new phone.

```
scripts/new-device.sh make iphone-17-pro
```

   If the phone is ever lost or replaced, `scripts/new-device.sh revoke iphone-17-pro` stops that key.
3. **Replacing a shortcut, and bringing back one you deleted.** Shortcuts has no "replace": adding a shortcut that already exists makes a second copy, and then nothing works. So:
   1. Delete the old tile on the Mac: open **Shortcuts**, right-click the tile, **Delete**, **Delete**. If you deleted it on the phone instead, wait a minute for the Mac to follow, then check the tile is gone on the Mac too. Claude Code cannot delete tiles; that step is yours.
   2. In the Terminal tab: `scripts/build-pack.sh "DOS Craving"` with the name, or `scripts/build-pack.sh` alone to add every one that is missing. If the Mac's library still lists a named one, the script stops and says so rather than making the copy; wait, or delete the tile, and run it again.
   3. Deleting a shortcut also clears what pointed at it. After **DOS Craving** comes back, redo 4.4 step 1 (the Action Button). After **DOS Note**, redo 4.4 step 2 (the left Lock Screen control); after **DOS Water**, 4.6 step 1 (the right one). An automation that ran the deleted shortcut still shows its name in the "Run" row but runs nothing: it says "No such file or directory". Pick the shortcut again in every automation that runs it: 4.8 lists them.
4. On the iPhone, open **Shortcuts**. Within a minute the **DOS** shortcuts are there. If they are not after five minutes: Files app > iCloud Drive > **David OS**, tap each file, **Add Shortcut**. DOS Config travels only through the library, so tell Claude Code if that one is missing.
5. Tap **DOS Config** once. The first run asks permission for the DavidOS folder, for running DOS Log and DOS Flush, and for the server: **Always Allow** on each, never Don't Allow. It says "Phone connected". DOS Flush may also ask "Allow DOS Flush to delete 1 file" (the queue, cleared after the server accepted it) and, now and then, to save one (the queue keeping a line that arrived while it was sending): **Delete** or **Save**, or **Always Allow** if offered.
6. Open David OS from its icon, **Setup**. Step 4, "The phone is logging", is green with the time of the heartbeat. DOS Morning sends one every morning too.
7. **The automations are made by hand, once each.** A shortcut file cannot carry an automation (checked 8 December against the system's own definitions: the second half of bet 4 fails). The flow that worked on 9 December, for every row below: **Shortcuts > Automation** (bottom tab) **> +** (bottom centre); in the "Describe a shortcut" box type the sentence, tap return; a card appears; tap **Edit** (top right) and check the two rows; tap the blue **⌄** on the first row: **Automation** on, **Notify** off, **Confirm Before Run** off; tap **<**. If the box answers that it cannot do that, tap **+** again and pick the trigger from the list instead (the trigger's name is in brackets), then **Run Immediately**, **Next**, **Run Shortcut**, pick the name, **Done**. The first time each one runs, the phone may ask "Allow DOS … to run?": **Always Allow**.

   | # | Type this sentence | Rows after Edit | Proof on Setup |
   | --- | --- | --- | --- |
   | 1 | `When my iPhone is connected to the charger, run the shortcut DOS Docked immediately` | When power Connects; Run DOS Docked | Charger automations: proven 9 December, 8:02am |
   | 2 | `When my iPhone is disconnected from the charger, run the shortcut DOS Undocked immediately` | When power Disconnects; Run DOS Undocked | same row |
   | 3 | `When my alarm is stopped, run the shortcut DOS Wake immediately` (trigger: Alarm, Is Stopped, your wake-up alarm or Any) | When Alarm Is Stopped; Run DOS Wake | "DOS Wake" turns green the first morning, with the time |
   | 4 | `When Instagram is opened, run the shortcut DOS Instagram Opened immediately` (trigger: App, Is Opened) | When Instagram Is Opened; Run DOS Instagram Opened | "Instagram and TikTok automations" green once both apps have opened |
   | 5 | `When Instagram is closed, run the shortcut DOS Instagram Closed immediately` (App, Is Closed) | When Instagram Is Closed; Run DOS Instagram Closed | same row; minutes appear on Today |
   | 6 | `When TikTok is opened, run the shortcut DOS TikTok Opened immediately` | When TikTok Is Opened; Run DOS TikTok Opened | same row |
   | 7 | `When TikTok is closed, run the shortcut DOS TikTok Closed immediately` | When TikTok Is Closed; Run DOS TikTok Closed | same row |
   | 8 | `When I make a transaction with any card in Wallet, run the shortcut DOS Tap immediately` (trigger: Transaction, Any Card) | When Transaction with Any Card; Run DOS Tap | "DOS Tap (Apple Pay)" green after the first tap payment |
   | 9 | `When I get a notification from NAB, run the shortcut DOS Bank NAB immediately` (trigger: Notifications, the NAB app) | When NAB sends a notification; Run DOS Bank NAB | "DOS Bank (bank alerts)" green after the first alert |
   | 10 | the same sentence for **ubank** with **DOS Bank ubank**, then **CommBank** with **DOS Bank CommBank**, then **Up** with **DOS Bank Up** | one automation per bank app, each running its own bank's shortcut | same row |

   Row 8 and rows 9 and 10 have not yet run on a phone (VERIFY). Row 8: that the Transaction trigger hands DOS Tap the transaction itself, so the merchant, the amount and the card come through: after the first tap payment, Money shows the purchase with its amount and merchant; if Feeds lists it as unreadable instead, tell Claude Code. Rows 9 and 10: that the Notifications trigger exists on iOS 27 and gives the shortcut the alert's text. An automation that hands over nothing logs nothing and shows "Tap arrived empty." or "Bank alert arrived empty.": tell Claude Code. If either sentence is refused and the trigger is not in the list, say so to Claude Code; nothing else depends on them. Rows 9 and 10 need the purchase alerts turned on in each bank app (5.3). No Westpac automation: its card is closing. Never add a notification automation for Messages, Mail, WhatsApp or any social app: bank apps only.

8. **Back Tap is off.** On 9 December a double tap through the case ran DOS Water instead of DOS Note and logged a bottle by mistake, so the two Lock Screen controls replace it (4.4 step 2 and 4.6). **Settings > Accessibility > Touch > Back Tap**: **Double Tap** None, **Triple Tap** None.

9. **First-run permissions.** DOS Note, DOS Morning and DOS Evening ask to use speech recognition the first time: **OK**. DOS Steps (it also runs at the end of DOS Morning) asks for Health: **Turn On All** (or Steps at least), then **Allow**. If it shows "No steps from Health", Shortcuts may not read Steps: Health app > your picture (top right) > **Apps** > **Shortcuts** > turn **Steps** on (the path is VERIFY on iOS 27), then tap DOS Steps again. Nothing is logged until Health gives a number: no zero stands in for an unread count. The hand fix of the filter from 9 December is not needed after the rebuild: the first action reads **Find Health Samples where Start Date is today**, the second **Calculate Statistics: Sum of Health Samples**. Every shortcut asks once for DOS Log: **Always Allow**.

**The craving test (the Action Button).** After 4.4 step 1:

1. Lock the phone. Hold the Action Button. A menu "What do you need?" appears: tap one. Then "How strong, 1 to 5?": tap one.
2. You should see a banner "Remember your potential. God's watching." with the replacements for that need, and a 10-minute timer running in Clock. If the phone is online, a card follows with your record ("This is the first one." the first time). Tap Done.
3. Ten minutes later an alert arrives: "10 minutes up. Did it pass?" Tap it. The Clean screen opens on that craving: tap **It passed** or **It didn't**.
4. Open David OS, **Clean**. The craving is listed with its outcome. If the alert never comes, open Clean yourself: the craving is there with "Open", and Claude Code reads why the alert did not fire.

The first run asks permission to run DOS Log and to start a timer: **Always Allow**.

**The offline test (bet 1). Passed 8 December, 9:58pm.** Aeroplane Mode on. Tap **DOS Ping** twice; each shows "could not connect" or "offline", because the lines are queued, not lost. Aeroplane Mode off, tap DOS Ping once more: it shows "Reply:" and the three lines land in one batch with their true times. Setup's "Check again" shows the count. Run it again after the 9 December rebuild (4.7): DOS Flush now takes out of the queue only what the server accepted.

### 4.4 Buttons

1. **Settings**, pull the list down and type **Action** in the search box, tap **Action Button**. Swipe the picture left until the name reads **Shortcut**, tap **Choose a Shortcut…**, type **DOS**, pick **DOS Craving**. The text under the picture reads **DOS Craving**. Done 9 December; redo it after DOS Craving is re-added (4.3 step 3).
2. **The left Lock Screen control runs DOS Note.** Touch and hold the Lock Screen until it zooms out, tap **Customise**, then the Lock Screen. Tap **−** on the left control to take the torch off, tap the **+** where it was, search **Shortcut**, tap **Shortcut**, then **Choose** and pick **DOS Note**. Tap **Done**. Set 9 December, 9:27am; redo it after DOS Note is re-added (4.3 step 3). The labels may read slightly differently on iOS 27 (VERIFY).

You should see: holding the Action Button opens the craving menu. Holding the left Lock Screen control starts listening; say a sentence, pause, and a banner "Noted." repeats it. The sentence is in the Inbox, and Setup "DOS Note (Lock Screen control)" is green. If it hears nothing: "Nothing heard." and nothing is logged.

### 4.5 Places

Later slice. The arrive and leave shortcuts are not in the pack yet; nothing to do here.

### 4.6 The water bottle

Decided 8 December: no NFC stickers. Since 9 December a bottle is logged by holding the right Lock Screen control (Back Tap misfired through the case, 4.3 step 8).

1. The same flow as 4.4 step 2, on the right control (the camera, by default): **Shortcut**, **Choose**, **DOS Water**, **Done**. Set 9 December, 9:27am; redo it only if DOS Water is ever re-added.
2. Second path, hands free: "Hey Siri, DOS Water" runs the same shortcut (Siri runs a shortcut by its name).

You should see: a short buzz at once, then a banner "Bottle logged. Counted on Today." (the server sends no water card, so this is the phone's own banner), and the bottle on Today. If the buzz comes and no banner follows, tell Claude Code: the empty reply is being read as a card (VERIFY). One long hold can run the shortcut twice; the server counts one bottle per 60 seconds, so it is still one bottle. Two real bottles inside a minute also count once: leave a minute between them.

If you have an NFC card lying around (a transit card, an old hotel or building key card), Claude Code can try it as a third path later. Nothing to buy.

### 4.7 The 9 December rebuild (20 minutes)

Shortcuts has no "replace" (4.3 step 3). A changed shortcut is deleted on the Mac, added again by the script, then picked again everywhere that runs it. The re-added one is a new copy: the Action Button, a Lock Screen control or an automation that ran the old one still shows its name but runs nothing ("No such file or directory", 4.8).

| | Shortcuts |
| --- | --- |
| Changed: delete, then add again | DOS Flush, DOS Craving, DOS Instagram Opened, DOS TikTok Opened, DOS Tap, DOS Note, DOS Morning, DOS Steps |
| Gone: delete | DOS Bank (one shortcut per bank replaces it) |
| New: the script adds them | DOS Bank NAB, DOS Bank ubank, DOS Bank CommBank, DOS Bank Up |
| Unchanged: leave alone | DOS Log, DOS Ping, DOS Docked, DOS Undocked, DOS Wake, DOS Instagram Closed, DOS TikTok Closed, DOS Water, DOS Evening, DOS Config |

Shortcuts that run other shortcuts (DOS Log, DOS Flush, DOS Steps) find them by name, so nothing inside the pack needs re-picking. Claude Code watches Setup and the ledger while you go; each step names the evidence, so neither of us has to take the other's word.

**On the Mac, screen unlocked (5 minutes)**

1. Open **Shortcuts**. For each of these nine tiles: right-click it, **Delete**, then **Delete** again when it asks. DOS Flush, DOS Craving, DOS Instagram Opened, DOS TikTok Opened, DOS Tap, DOS Note, DOS Morning, DOS Steps, DOS Bank.

   You should see: the nine tiles gone, the other DOS tiles still there. If you deleted one that is not on the list, carry on: step 2 adds it back, and 4.8 says what to pick again for it.
2. In the Terminal tab that is in the project folder (4.3 step 1), paste this and press Return:

```
scripts/build-pack.sh
```

   You should see: "already in the library, not reopened:" with the unchanged ones (that is right), twelve "signed:" lines, then "Added 12:" with the eight you deleted and DOS Bank NAB, ubank, CommBank and Up, and "The phone has them within a minute."

   If you see something else:
   - "nothing to add", or "Added" with fewer than 12 and one of the nine still under "already in the library": the Mac had not finished deleting. Wait a minute, check the tile is gone, run the command again. It adds only what is still missing.
   - "Added n of 12. Not yet in the library: …": click **Add Shortcut** on each window Shortcuts opens on the Mac. If the screen was locked, run the command again.
   - "no such file or directory": the tab is not in the project folder. Paste `cd ~/Developer/david-os`, press Return, then the command again.
3. On the phone, open **Shortcuts** and type **DOS** in the search box. You should see each of the twelve once, and no DOS Bank on its own. If one shows twice, delete one copy on the Mac (right-click, **Delete**, **Delete**), wait a minute and look again.

**On the phone: pick each changed shortcut again (5 minutes)**

4. The Action Button: 4.4 step 1, pick **DOS Craving**. You should see: the text under the picture reads **DOS Craving**.
5. The left Lock Screen control: 4.4 step 2, pick **DOS Note**. If the control still shows DOS Note, take it off with **−** and add it again: the name stays after the shortcut it named is gone. The right control (DOS Water) did not change: leave it.
6. **Shortcuts > Automation** (bottom tab). For each card below that exists: tap the card, tap the shortcut name in the **Run** row, type **DOS**, pick the shortcut, **Done** (4.8).
   - When Instagram Is Opened: **DOS Instagram Opened**
   - When TikTok Is Opened: **DOS TikTok Opened**
   - When Transaction with Any Card, if you made it: **DOS Tap**
   - A bank card made before today ran DOS Bank, which is gone: pick that bank's own, **DOS Bank NAB**, **DOS Bank ubank**, **DOS Bank CommBank** or **DOS Bank Up**

   Leave the charger, alarm and Is Closed cards: their shortcuts did not change. You should see: each card's Run row names its shortcut. The name alone proves nothing (a stale row shows it too); the tests below are the proof.
7. Automations not made yet (4.3 step 7): row 3 (alarm), row 8 (Transaction), rows 9 and 10 (banks), one sentence each. You should see: their cards in the Automation tab.

**The tests**

| Min | You do | You should see |
| --- | --- | --- |
| 10 | Hold the Action Button, pick a need and a strength | The banner with that need's line, the timer, the card with your record. Clean lists the craving. Ten minutes later the alert; tap it, answer |
| 11 | Hold the left control, say one sentence, pause | "Noted." The sentence in the Inbox |
| 12 | Hold the right control once | A buzz, "Bottle logged. Counted on Today.", one bottle on Today |
| 13 | Open Instagram. Pick "Just open it". Stay 20 seconds | The banner with minutes and the menu "Why?", once. No second menu after you pick (VERIFY: the 20-second guard; if a second menu comes, tell Claude Code). "No such file or directory" instead: step 6 missed this card, 4.8 |
| 14 | Close Instagram, wait a minute, open it again | The banner and the menu again: the guard lets a real reopen through. Minutes on Today |
| 16 | Tap DOS Morning: an energy, Skip | A card with the day mode (or "Checked in." when the server sends none), then "Steps logged." with today's count. Setup "DOS Morning" and "DOS Steps (Apple Health)" green. "No steps from Health": 4.3 step 9 |
| 18 | Aeroplane Mode on, DOS Ping twice; Aeroplane Mode off, DOS Ping once, then once more | The third shows "Reply:" with `accepted` 3; the fourth `accepted` 1 and `duplicates` 0: the queue was cleared, not sent twice |
| 9pm | Run DOS Evening from its tile: Weed, Nicotine, a line or Skip. (The 9pm alert opens Clean, which takes the two marks too.) | "Marked." Two marks on Clean, Setup "DOS Evening" green |
| 10:15pm | The dock alert if the phone is off the charger; plug in | The alert, then no alert once docked |
| 7:30am | Stop the alarm | A banner "Up at 7:31. Water, then the walk.", Setup "DOS Wake" green |
| Next purchase | Pay with the phone; the bank's alert arrives | The purchase in Money within seconds with its amount and merchant; the alert's text on Feeds under its bank. "Tap arrived empty." or "Bank alert arrived empty.": tell Claude Code |

### 4.8 When an automation says "No such file or directory"

It means the automation's Run row points at a copy of a DOS shortcut that has been deleted. Deleting a shortcut and adding it again (4.3 step 3, 4.7) makes a new copy; the Run row keeps the old one and still shows its name.

1. On the phone, open **Shortcuts**, tap **Automation** (bottom).
2. Tap the automation that failed. The table below gives its trigger.
3. Tap the shortcut name in the **Run** row. The list of shortcuts opens.
4. Type **DOS** in the search box and pick the shortcut the table names.
5. Tap **Done** (top right).

You should see: the Run row naming the shortcut. Then make the trigger happen once and look for the proof in the table. If the shortcut is not in the list in step 4, it is not back in the library: on the Mac run `scripts/build-pack.sh` (4.3 step 1), wait a minute, start again at step 3. If it is listed twice: on the Mac, **Shortcuts**, right-click one of the two tiles, **Delete**, **Delete**, wait a minute, start again at step 3.

**Which automation runs which shortcut.** After a shortcut is deleted and added again, pick it again in every row that names it, including the ones that have not failed yet: each fails the next time it runs.

| Automation (as the card reads) | Run row | Proof after picking it again |
| --- | --- | --- |
| When Alarm Is Stopped | DOS Wake | Next morning: "Up at …" banner; Setup "DOS Wake" with the new time |
| When Instagram Is Opened | DOS Instagram Opened | Open Instagram: the banner and the menu "Why?" |
| When Instagram Is Closed | DOS Instagram Closed | Close it: the minutes on Today |
| When TikTok Is Opened | DOS TikTok Opened | Open TikTok: the banner and the menu |
| When TikTok Is Closed | DOS TikTok Closed | Close it: the minutes on Today |
| When Transaction with Any Card | DOS Tap | Next tap payment: the purchase in Money |
| When NAB sends a notification | DOS Bank NAB | Next NAB alert: its text on Feeds under NAB |
| When ubank sends a notification | DOS Bank ubank | The same, under ubank |
| When CommBank sends a notification | DOS Bank CommBank | The same, under CommBank |
| When Up sends a notification | DOS Bank Up | The same, under Up |
| When power Connects | DOS Docked | Plug in: Setup "Charger automations" with the new time |
| When power Disconnects | DOS Undocked | Unplug: the same row |

No Westpac card: its alerts stay off (5.3). If you find one, or a bank card still running the old DOS Bank, swipe it left, **Delete**, and make that bank's row in 4.3 step 7.

The same fix, outside the Automation tab:

| Where | Runs | How |
| --- | --- | --- |
| The Action Button | DOS Craving | 4.4 step 1 |
| The left Lock Screen control | DOS Note | 4.4 step 2 |
| The right Lock Screen control | DOS Water | 4.6 step 1 |

---

## Part 5. Money (60 minutes, over several days)

### 5.1 PocketSmith: connect the banks (25 min)

PocketSmith is the system's settled record of every account. Connect Westpac first: once that card is closed its history may no longer be available.

1. Go to `pocketsmith.com` and sign up with your email.
2. Choose the plan that covers 6 bank connections. It was called Foundation and cost about $15 a month when checked; confirm on their pricing page. Pay monthly.
3. Set the currency to AUD and the time zone to Brisbane.
4. Add a bank feed: search **Westpac** and choose the open banking connection.
5. You are sent to Westpac's own page. Enter your customer ID, then the code Westpac texts you. Tick the Altitude card. Choose the longest sharing period offered. Confirm.
6. Back in PocketSmith, import the longest history offered (90 days).
7. Repeat steps 4 to 6 for **NAB**, **ubank**, **CommBank** and **Up**. In ubank, tick every account, including each Save account.

You should see: five banks, each with a recent sync time and transactions listed. The first sync can take up to an hour.

You never give PocketSmith a bank password. Each bank asks you directly and sends PocketSmith read-only access.

### 5.2 PocketSmith: the developer key (3 min) (with Claude Code)

1. In PocketSmith, open your settings and find **Security & integrations**, then the developer keys. If the menu has moved, search PocketSmith's help for "developer key".
2. Create a key named `David OS`. Copy it. Save it in your password manager.
3. Paste it into the hidden prompt Claude Code gives you (Part 3.6).

You should see: within a few minutes, the app's Money screen shows 90 days of history and the Setup screen ticks each bank.

### 5.3 Turn on purchase alerts in each bank app (5 min)

These are what let the system see a purchase the moment it happens, including online ones (on iOS 27).

| App | Where |
| --- | --- |
| NAB | **More > Settings > Notifications**. Turn push notifications on, then turn on the card transaction alerts for the credit card and "Received payment" |
| ubank | The app's settings, then Notifications. Turn on alerts for money in and card spending |
| Up | On by default |
| CommBank | **Accounts**, the account, **Manage > Transaction Notifications** |
| Westpac | Skip. The card is closing |

You should see: an alert from NAB the next time you pay.

### 5.4 NAB: pay the card in full, automatically (10 min)

Decided 8 December: no autopay. You pay the full statement by hand when it issues, and the app reminds you on statement day. The steps below stay here in case you change your mind: autopay on "full closing balance" costs nothing and removes the one payment that quit week and Christmas could make you miss.

1. In the NAB app, search for **Autopay** (NAB's name for a direct debit that pays the card).
2. Choose **full closing balance**.
3. Pay from your ubank **Bills** account if you have one, otherwise ubank **Spend**. ubank does not allow direct debits from a Save account.
4. If the app only offers NAB accounts, use NAB's direct debit form for an account at another bank. NAB's "credit card repayments" help page links it.
5. Autopay can take a full statement period to start. Pay this month's statement by hand.
6. Note your statement day and due day. The app's Setup screen asks for them.

You should see: "NAB Card Autopay" listed against the paying account once it is active.

### 5.5 ubank: the buckets (10 min, after the first numbers)

Your pay lands in ubank, so the buckets live there. Claude Code proposes the amounts from your 90 days of history. Create the accounts now and fund them when you have the numbers.

1. In the ubank app: **Accounts > Add new account > Save**. Create and name four: **Deposit**, **Emergency**, **Trading pot**, **Fun**.
2. Use the **Bills** account for rent, fixed bills and the card repayment. If you do not have one, add it as a **Bills** account, not a Save account: a direct debit cannot come out of a Save account.
3. When you have the amounts: set an automatic transfer from Spend to each bucket for the day after pay day.

You should see: each bucket as its own account in PocketSmith after its next sync.

The system reads these balances. It never moves money.

### 5.6 Westpac: close the card before 11 January

The $295 card fee was charged on 11 January 2026, so the next one falls on or after 11 January 2027, and the rewards fee rises to $155 on the same date. Make the call around Monday 21 December, after the first quit week. Monday 4 January is the last safe day.

Until then, every purchase lands on the NAB card's $6,000 limit, and autopay may not have started. Pay NAB down from ubank once mid-month in December, and leave the Up card in Wallet as the backup.

Do these in order.

1. **Stop using it.** Done in 1.6.
2. **Keep its history.** Finish 5.1 and confirm the Westpac transactions are in PocketSmith.
3. **Save the statements.** Only you can sign in to the bank, so this part is yours. In Westpac online banking, open the card, then Statements, and download every month of 2026 as a PDF. Also export the card's transactions for 2026 as a CSV if the site offers it. Put them in the folder `private/westpac/` inside `~/Developer/david-os`: it is ignored by git, so it never leaves the Mac.
4. **Move every recurring charge to NAB.** Claude Code reads that folder and gives you the list of every merchant that charged the card more than once. The card change at each merchant is yours: Claude never types a card number anywhere. Check these whether or not they are on the list: Apple (**Settings > [your name] > Payment & Shipping**), Uber and Uber Eats, Amazon, streaming, your phone bill, the gym, tolls, PlayStation.
5. **Check what ends with the card.** Travel insurance on a trip booked with it, or an extended warranty on something bought with it, stops at closure. If a trip is booked on it, close the card after the trip or arrange other cover first.
6. **Wait 3 to 5 days** for pending purchases to settle.
7. **Pay it to zero.** In the Westpac app, pay the full current balance, not the statement balance.
8. **Close it.** Call Westpac cards on 1300 651 999 and say:

   > "Please close my Altitude Qantas Black account ending 9067 today. Confirm the balance is zero, that every Qantas point I have earned will go to my Qantas account, and that no card fee or rewards fee will be charged. Please send me written confirmation."

   If they offer to waive the fee to keep you: the reason for closing is fewer card limits before a home loan, so the default answer is no.
9. **Afterwards.** Remove the card from Wallet. Cut up the plastic. Keep the confirmation email. Check next month for a final statement: if a few dollars of late interest or a late posting appear, pay them the same day, because an unpaid balance on a closed card can be reported as a missed payment.

You should see: written confirmation of closure dated before 11 January.

Worth knowing: lenders count a card's limit against your borrowing power even at a zero balance, and each new card application shows on your credit file. Before a home loan application, fewer cards and no recent applications help. Confirm the detail with a broker when you get there.

### 5.7 Super (5 min, once a quarter)

1. Log in to UniSuper and read your balance.
2. Lock the phone, wake the screen, hold the left Lock Screen control (DOS Note) and say: "Super balance is [amount] as at today." You should see the banner "Noted." with your sentence.
3. While you are there, the first time: check what insurance the account includes and who your beneficiary is. Both are on the spec's protection list.

---

## Part 6. Before 15 December

### 6.1 Buy nothing new

Any vape or weed purchase from now is logged as a slip. What is left leaves the house on the evening of Monday 14 December (6.6).

Clean means no weed and no vaping. Patches, gum or anything a GP prescribes are allowed: the app logs them as NRT, never as a slip.

### 6.2 Tell Ethan

One sentence, in identity language: "I'm not a smoker anymore." Decide now what you say when it is offered: "Nah, I'm good."

### 6.3 Write the Christmas plan (15 min, by Saturday 19 December)

Day 10 to day 16 clean falls on Christmas and New Year's Eve. For every event from 20 December to 2 January, write:

| | |
| --- | --- |
| Who and where | |
| Will weed or vapes be around? | |
| Your role | Driver, cook, or leaving early for the gym |
| Your line | "I'm not a smoker anymore." |
| Leave time | |
| Alcohol cap | A number |
| Morning after | Gym or a long walk |

From slice 1b (due 19 December) the app takes these and reminds you an hour before each event and the morning after. Until then, put them in your calendar with an alert one hour before. Tell Ellie your leave times.

### 6.4 Write your why line (2 min)

One sentence that appears every time you log a craving. Yours, not a slogan. Give it to Claude Code.

### 6.5 Sunday 13 December, 6pm: the check

With Claude Code, confirm three things work on your phone:

1. The Action Button logs a craving and the 10-minute alert arrives.
2. The 9pm clean tap works, and the morning confirmation shows up when you stop the alarm. The 9pm tap means "clean so far"; stopping the 7:30am alarm asks you to confirm last night with one tap, and only a confirmed day counts.
3. The dock alert works. Friday is the dinner: one alert at 6:45pm before it, and the dock alert is held to 11:30pm (none if you have docked by then). Saturday it comes at 10:15pm if the phone is off the charger. The app lists them under Alerts.

Re-check the same three on Monday 14 December at 6pm. If any does not work, the quit date does not move, and the fallback below is already on the phone.

**The fallback is built in, not on paper** (decided 8 December). DOS Craving does its whole job with no network and no server: the need menu, your why line, the replacement list and the 10-minute timer all run on the phone, and the log is queued until the phone is back online. The only thing a dead server costs you is the 10-minute follow-up alert, which the Clock timer covers. Nothing to write out, nothing to carry.

### 6.6 Monday 14 December, evening

Every device, charger, pen and accessory leaves the house the night before, not the morning of. Not into a drawer. Vapes hold lithium batteries, so not the kerbside bin: Brisbane City Council's resource recovery centres take them free, or give the lot to Ellie to get rid of. Delete or block any contact that supplies, and leave any group chat that does.

---

## Part 7. This week's other jobs

| # | Job | How | Minutes |
| --- | --- | --- | --- |
| 7.1 | Monitor room as the only work space | Monitor at eye level, a proper chair, feet flat. The bed is for sleep only | 20 |
| 7.2 | GP appointment | Book a long appointment. Ask for a check-up and blood tests. Optional: ask about a mental health plan | 5 |
| 7.3 | Broker decision by 22 December | Open Pepperstone and CMC demo accounts and run the 10 checks in the spec, under "Broker decision" | 60, over the week |
| 7.4 | Request to the trading platform | Carry `docs/requests/trading-platform-summary.md` to your trading platform's build agent, the way you carry review files now | 2 |
| 7.5 | Why vault | A photo of your parents, one line on what they gave up, a short letter to yourself in December 2027. Keep them in a Notes folder until the app takes them in slice 2 (due 5 January) | 15 |
| 7.6 | The TV in the bedroom | Move it, or buy a timer plug (about $20) set to cut power at 10:15pm | 5 |
| 7.7 | PlayStation, when it is back | Set it up in a room that is not the bedroom. Decide the weekly hours before it is plugged in and tell Claude Code | 5 |
| 7.8 | Two-step sign-in on the accounts that hold the system | Your Google account (it receives the app's sign-in codes), GitHub, Supabase and Vercel: open each one's security settings and turn on two-factor authentication, with a passkey where offered. On the Mac: **System Settings > Privacy & Security > FileVault**, on | 15 |

The weekday timetable is on the app's Today screen from slice 1 and arrives in your phone's calendar as a subscription in slice 1b (due 19 December). Until then it is in the spec under "Weekday timetable".

---

## Part 8. Tidy up old projects (10 minutes, optional, saves no money)

None of these cost anything now. The paused `finance-os` database is free while paused.

| Where | What | How |
| --- | --- | --- |
| Vercel | `usa-trip` (the travel site) | `vercel.com`, open the project, **Settings > General**, scroll to the bottom, **Delete Project**, type the name |
| Vercel | `themepreview`, `finance-os-saas` | The same, if you no longer want them |
| Supabase | `finance-os` | Open the project, **Project Settings > General > Delete project** |
| Mac | The folder `usa-trip-deploy` in your home folder | Move it to the Bin if you no longer need it |

Do not delete `trading-platform` on Supabase or `trading-platform-app` on Vercel.

---

## Part 9. A day on the system (under 2 minutes of input)

| When | You do | Everything else |
| --- | --- | --- |
| 7:30am | Stop the alarm and get up. One tap for energy, 20 seconds of talking | Wake time and time off the phone are recorded. The morning brief arrives as you stop the alarm |
| Morning | Walk before any app | The walk and steps are sensed |
| Any time | A craving: hold the Action Button | The timer, the menu and the follow-up run themselves |
| Any time | Something worth keeping: hold the left Lock Screen control and talk | It is filed for you overnight |
| Any time | Finished a bottle: hold the right Lock Screen control | The bottle on Today |
| Paying | Tap the phone, NAB card | The purchase appears with its category and your pace |
| 9pm | One tap for clean, 30 seconds of talking, the replay's two or three questions | Steps, apps, spending and the timeline are already there |
| 10:15pm | Dock the phone | |
| Monday | The review, 30 minutes | Prepared for you |

---

## Part 10. When something breaks

| What you see | What to do |
| --- | --- |
| A feed is red on the Feeds screen | Open Setup. It names the step that stopped. Redo that step, or type `stuck:` in Claude Code |
| A bank shows "as at" more than 2 days ago | In PocketSmith, open that bank's feed and reconnect it. The bank asks you to approve again |
| The iPhone updated itself | Run the tests in 4.7 (from "Hold the Action Button" to the DOS Ping row) |
| An automation, the Action Button or a Lock Screen control says "No such file or directory" | 4.8: pick the shortcut again |
| No alerts arriving | **Settings > Notifications**, find the app, check it is allowed. Check no Focus is on |
| The phone is lost or replaced | Tell Claude Code: "rotate the device key". Then redo Part 4 on the new phone |
| Anything else | `stuck:` and what you see |

---

## Part 11. What it costs

| Item | Cost |
| --- | --- |
| Supabase, the new project | About US$10 a month |
| PocketSmith | About A$15 a month. Confirm at sign-up |
| App hosting on Vercel | Expected to be free. Claude Code confirms |
| Timer plug, if you choose it | About $20, once |
| Closing Westpac before 11 January | Saves about $450 |
