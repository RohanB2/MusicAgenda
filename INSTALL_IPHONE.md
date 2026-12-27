# Putting Music Agenda on your iPhone

You need the Mac with this project, Xcode, a cable, and an Apple ID (a free one is fine).

## First time

### 1. Connect the phone
Plug it into the Mac and unlock it. If it asks, tap **Trust** and enter your passcode.

### 2. Turn on Developer Mode (on the iPhone)
1. Open **Settings → Privacy & Security**.
2. Scroll to the very bottom and tap **Developer Mode**.
3. Turn it on and tap **Restart**.
4. After the restart, unlock the phone, tap **Turn On** and enter your passcode.

No Developer Mode in the list? Keep the phone plugged in, open Xcode, then close and reopen Settings on the phone.

### 3. Check your Apple ID (in Xcode)
Open **Xcode → Settings → Accounts**. If your Apple ID isn't listed, click **+** and sign in.

### 4. Install
1. Open `MusicAgenda.xcodeproj`.
2. At the top of the window, choose the **MusicAgenda** scheme, then your iPhone as the destination.
3. Press **Run** (Cmd + R) and keep the phone unlocked. The first time is slow.
4. If the Mac asks to use a key in your keychain, enter your Mac login password and choose **Always Allow**.

### 5. Trust yourself as the developer (on the iPhone)
If the phone says **Untrusted Developer**:
1. Open **Settings → General → VPN & Device Management**.
2. Tap your Apple ID under **Developer App**, then tap **Trust**.
3. Open Music Agenda. The phone needs internet for this step.

### 6. Pair it with the Mac
1. On the Mac, open Music Agenda → **Settings** (Cmd + ,) → **Sync with iPhone**. It shows a code.
2. On the iPhone, open Music Agenda → **Home** → the gear → type the code → **Pair**.
3. Tap **Allow** on both when asked about the local network.

Your library then appears on the phone.

### 7. Add the widget (optional)
Hold an empty spot on the Home Screen → **Edit** → **Add Widget** → search for "Music Agenda".

## Every 7 days

With a free Apple ID the iPhone app stops opening after 7 days. To renew it, connect the phone and do step 4 again. Your library stays.

## Good to know

- **Don't delete the iPhone app to fix or renew it.** Deleting it erases the library on the phone. Run it from Xcode over the top instead.
- **The 7-day limit is only for the iPhone.** The Mac app keeps working.
- **Syncing needs both apps open and near each other.** It can't happen in the background.
- **Changes save on each device first,** so you can use either one alone and sync later. If both changed the same thing, the newer change wins.
- **Backups:** Settings → **Save a Backup…** in either app.

## If something goes wrong

| Problem | Try |
|---|---|
| Xcode says Developer Mode is disabled | Do step 2 again, including **Turn On** after the restart. |
| Xcode says it doesn't support the phone's iOS version, or can't mount the developer disk image | Update Xcode. An older Xcode may not work with a newer iOS. |
| Signing error | In Xcode, click the project → **Signing & Capabilities**, and choose your Personal Team for both **MusicAgenda** and the widget target. |
| App won't open after about a week | Do step 4 again. |
| Sync keeps looking | Turn on Music Agenda under **Privacy & Security → Local Network** in Settings on both devices, then choose **Sync Now**. |
| Sync fails on campus or guest Wi-Fi | Those networks can block it. Try home Wi-Fi or a hotspot, or move a backup file across. |
