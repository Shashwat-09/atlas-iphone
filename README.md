# Atlas for iPhone

The native iPhone app for Atlas, written in SwiftUI. It is built on a Windows laptop with xtool (through WSL) and put
on your own iPhone by cable, without the App Store. It holds no laptop address and no key: you type the address and
pair the phone inside the app.

What it does: Home, Chat, Save, Brain and Laptop screens; reminders that ring with no internet and the laptop off
(notifications with Done and Snooze 10 Minutes, or a real alarm on iOS 26); laptop messages while the app is open;
"Record a talk" (the phone on the table, also with the screen locked and the laptop off; the laptop makes the notes, the
to-dos and who said what, and the sound leaves the phone once the laptop has all of it);
"Save to Atlas" in the Share Sheet (saves wait on the phone when the laptop is off); widgets, Live Activities and
controls; unlock the laptop with Face ID.

## Set up (once), in order

1. **WSL Ubuntu.** In PowerShell (admin): `wsl --install -d Ubuntu-24.04`. Pick a Linux user name and password.
2. **Pass the iPhone through to WSL.** In PowerShell (admin): `winget install --exact dorssel.usbipd-win`. Plug the
   iPhone in and unlock it. `usbipd list` shows it; once run `usbipd bind --busid <id>`; each time run
   `usbipd attach --wsl --busid <id> --auto-attach` and leave that window open.
3. **Tools in Ubuntu, in one command.** From PowerShell in the project folder (no admin):
   `wsl -d Ubuntu-24.04 -u root -- bash scripts/iphone/setup-wsl.sh <your-linux-user>`. It installs the iPhone USB
   tools, Swift 6.4 (signature checked) and xtool; if a download drops, run it again and it carries on. Tap **Trust** on the iPhone; `idevice_id -l` should list it (if not:
   `sudo usbmuxd -f -v`).
4. **Xcode `.xip`.** (No Apple developer site access, or no room for it? Skip 4, 5 and 7 and build on GitHub's Mac
   instead: see the next section.) Download Xcode 27.1 (what xtool asks for now; the app needs 26 or newer) from
   developer.apple.com/download/all with your Apple ID (several GB). Keep it
   for the next step; delete it once `swift sdk list` shows `darwin`.
5. **Sign in to xtool.** In Ubuntu, run `xtool setup`: choose Password for a free Apple ID, log in, and give it the
   path to `Xcode.xip` (your Windows Downloads folder is `/mnt/c/Users/<you>/Downloads`). A second Apple ID used only
   for signing is safer.
6. **Check.** `scripts/iphone/check-tools.sh` lists anything still missing, with the fix.
7. **Build and install, with your own bundle id.** `scripts/iphone/refresh.sh --id com.yourname.atlas` (ids are unique
   across all Apple accounts). It builds from a copy in your Linux home, `~/atlas-iphone`, so your id never goes into
   the project's files, and it remembers the id. Keep the iPhone plugged in and unlocked.
   If asked, turn on Developer Mode: Settings > Privacy & Security > Developer Mode, then restart.
8. **(Only if you build without refresh.sh)** `scripts/iphone/set-id.sh com.yourname.atlas` puts the id into the
   project's files themselves.
9. **Trust the developer.** On the iPhone: Settings > General > VPN & Device Management > your Apple ID > Trust.
10. **Every 7 days (free Apple ID):** plug in, attach with usbipd, run `scripts/iphone/refresh.sh`.
11. **Face ID key.** In the app, open Laptop and register the Face ID key. Then on the laptop, in an admin
    PowerShell, run `install.ps1 -UpdateKeysOnly` so the laptop accepts the new key.

Before sharing the code anywhere, run `scripts/iphone/check-no-secrets.sh`.

## No Xcode download: build on GitHub's Mac

GitHub lends Mac machines that already have Xcode, so the app can be built there and only signed on the laptop. You
still need steps 1 to 3 above (Ubuntu, usbipd, the tools) for installing it on the iPhone.

1. **Once, a build repository.** In Git Bash, in the folder above the project:
   `gh repo create <you>/atlas-iphone --public --clone` (or `--private`), then rename the new folder to
   `atlas-iphone-build`. Public: GitHub's Mac machines are free with no minute limit, and anyone can read the app's
   code (it holds no address, key or name). Private: about 190 free Mac minutes a month (a build takes several); with
   no payment method on file GitHub stops builds when they run out rather than charging.
2. **Send the app.** Commit your changes, then run `scripts/iphone/push-build.sh` in Git Bash (add `--public` for a
   public repository). It sends only `apps/iphone`, exactly as committed, after `check-no-secrets.sh` passes, with your
   GitHub no-reply address as the author. The build starts by itself; it prints how to follow it.
3. **Download the app** when the build is green: `gh run download <run-id> -R <you>/atlas-iphone -n Atlas-ipa -D <folder>`
   (GitHub keeps it 14 days, so keep the downloaded file).
4. **Sign in to xtool, once, in Ubuntu:** `xtool auth login`, choose Password, then your Apple ID, password and code.
   No Xcode is needed for signing.
5. **Install.** Plug in the iPhone, unlock it, attach it with usbipd (step 2 above), then in Ubuntu
   `xtool install /mnt/c/<folder>/Atlas.ipa`. xtool registers the app under your Apple ID, which renames it to
   `XTL-<id>.com.example.atlas` (and its App Group the same way; the app follows that), signs it and installs it. Then
   Developer Mode and Trust, as in steps 7 and 9.
6. **Every 7 days:** run the same `xtool install` with the same `Atlas.ipa`. A new build is needed only when the app
   changes.

## Install with Sideloadly instead (Windows only, no Ubuntu or usbipd)

1. Get `Atlas.ipa` from the GitHub build (above).
2. Install Sideloadly (sideloadly.org) and Apple's Devices app or iTunes, so Windows sees the iPhone.
3. Plug in the iPhone, unlock it and tap Trust. In Sideloadly drop in `Atlas.ipa`, pick the iPhone, type an Apple ID
   (one used only for signing is safer) and press Start. Leave Advanced Options as they are: the automatic bundle ID,
   and keep the extensions (widgets and Save to Atlas; with them the app uses 3 of the 10 app ids a free Apple ID gets
   per week).
4. Developer Mode and Trust, as in steps 7 and 9 of the first list.
5. Every 7 days: Sideloadly's automatic refresh, or install the same `Atlas.ipa` again with the same Apple ID (the
   app keeps its data).

Each signer renames the App Group its own way; the app reads the real one from its signing profile
(`AtlasKit/AppGroupName.swift`), so widgets and Save to Atlas keep working with Sideloadly, AltStore or xtool.

## Free Apple ID or the paid plan

| | Free Apple ID | Paid plan (99 USD a year) |
| --- | --- | --- |
| The app itself | Opens for 7 days, then reinstall once a week | Lasts a year |
| Reminders ring with no internet and the laptop off | Yes | Yes |
| Done and Snooze on the notification | Yes | Yes |
| Real alarm through silent mode (AlarmKit, iOS 26) | Expected yes, check on your iPhone | Yes |
| Reminders that break through Focus | No (use the real alarm) | Yes |
| Messages from the laptop while the app is open | Yes | Yes |
| Messages from the laptop while the app is closed (push) | No: Atlas Web on your Home Screen keeps doing these | Yes |
| "Claude is working" in the Dynamic Island, updated by the laptop | No | Yes |
| Widgets | Yes, refreshed when the app syncs | Yes, the laptop can refresh them |
| Control Center, Siri, Shortcuts, Spotlight | Yes (Siri to check) | Yes |
| Save to Atlas from the Share Sheet | Yes, uses one more app id (maybe one of 3 slots) | Yes |
| Face ID unlock of the laptop | Yes, with the app's own key | Yes |
| Friends with iPhones | Each needs their own Apple ID and weekly reinstall | TestFlight or Ad Hoc |

Background refresh runs when iOS allows it (about every 30 to 60 minutes at best). Reminders already set keep ringing
without it.

## What to check first on the iPhone

1. **AlarmKit:** turn on "Ring like an alarm" in Settings, allow it, make a reminder 2 minutes ahead, put the phone
   on silent. It should ring full screen with Stop and Snooze 10 Minutes. If not, reminders stay normal notifications.
2. **Reminders:** a reminder rings in airplane mode; Done and Snooze 10 Minutes on the notification work; hiding
   previews on the Lock Screen shows only "Reminder".
3. **App Intents:** "Ask Atlas" in Shortcuts and Siri.
4. **Widgets:** add Today and Next reminder; they update after the app opens.
5. **Share extension slot:** share a link from Safari and tap Atlas; it says "Saved to Atlas." If Atlas is missing in
   the row, scroll to More and switch it on. If the install complains about too many apps, the free plan's 3-app
   limit is the cause: remove an old sideloaded app.
6. **Offline save:** share a link with the laptop off; open Atlas later and it goes through.
7. **Record a talk:** record 3 minutes with the screen locked, get a phone call in the middle, and stop from the Lock
   Screen. It should pause for the call, go on by itself, and show in Talks. Then once with the laptop off: it says "Will
   be sent when your laptop is on" and goes by itself later, also with Atlas closed (not swiped away: iOS then stops the
   uploads until Atlas is opened again).
