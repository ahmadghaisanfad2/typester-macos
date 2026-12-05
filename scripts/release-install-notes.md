### Install
1. Download `Alir-__VERSION__.dmg`, open it and drag **Alir** to **Applications**.
2. Open Alir from Applications. It lives in the menu bar.

**macOS blocks the first launch.** Alir is open source but not notarized by Apple,
so macOS says it can't verify that "Alir" is free of malware. Allow it once:

- **System Settings (macOS 15 Sequoia / 26 and later):** open Alir once and click
  **Done**, then go to **System Settings → Privacy & Security**, scroll to
  **Security**, click **Open Anyway** next to "Alir was blocked…", confirm with
  **Open Anyway** and your Mac password. Control-click → Open no longer skips this
  check on macOS 15+. (On macOS 13–14, Control-click Alir → **Open** → **Open**
  also works.)
- **Terminal:** `xattr -dr com.apple.quarantine /Applications/Alir.app`

Only the first launch needs this; in-app updates install without asking. Rather
check first? The source is in this repository and `./scripts/build-release.sh`
builds the same DMG.

### Updating from Typester
Alir is the new name of Typester; settings, API keys and permissions carry over.
Already running Typester 1.15.0 or newer? Use menu bar icon → **Check for
Updates…**. That update installs in place (the file may keep the name
`Typester.app` until the following update renames it to `Alir.app`). If you
install from the DMG instead, quit Typester first; Alir moves a leftover
`Typester.app` to the Trash on first launch.

Coming from 1.15.2 or earlier: in the Keychain prompt enter your Mac login password
and click **Always Allow**, then re-add the app in **System Settings → Privacy &
Security → Accessibility** and relaunch.
