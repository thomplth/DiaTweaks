# Keep iCloud Passwords signed in

Apple’s iCloud Passwords extension and `PasswordManagerBrowserExtensionHelper` normally hold the pairing session key from the 6-digit verification code only in memory, and the helper exits as soon as Dia quits—requiring a new 6-digit code after every relaunch.

This opt-in tweak keeps the pairing session alive across Dia relaunches and DiaTweaks updates within the same macOS login session:

- **Persistent local relay:** `diapatch` runs a per-user relay daemon that keeps `PasswordManagerBrowserExtensionHelper` running when Dia quits and holds the session key in RAM only (never written to disk).
- **Local extension copy:** On launch, DiaTweaks stages a local unpacked copy of your installed Apple iCloud Passwords extension with a per-Mac key and a versioned background worker that saves the session key to the relay in memory after pairing and resumes it on relaunch.
- **Strict peer verification:** The relay socket lives in a `0700` directory (`0600` socket) and only accepts connections whose peer matches this `diapatch` binary’s code signature (`LOCAL_PEERTOKEN`) and whose parent matches the installed Dia binary (`LOCAL_PEERPID`). Only this Mac’s unpacked extension ID is listed in `com.diapatches.icloudpasswords.json`.
- **Handover on updates:** A new DiaTweaks comes with a new `diapatch`, which the running relay doesn’t know. The patched Dia’s signed `Info.plist` names the one it was built with. If that Dia meets the same signing requirement as the one before, the relay starts its `diapatch` paused, checks that it is the named one before it runs, and passes on the session through a private socket pair. Otherwise it wipes the session and you pair again. That includes the first update from a version without the handover, and a Dia signed ad hoc.
- **Automatic cleanup:** Session keys are wiped from RAM with `memset_s` if Apple’s helper sends a relogin/disabled event (`cmd: 9` / `cmd: 10`), if the helper exits, if decryption fails, when the tweak is turned off, or when you log out, restart, or uninstall DiaTweaks.

## Setup

1. Install Apple’s **iCloud Passwords** extension from the Chrome Web Store first (so DiaTweaks can stage a local copy from it).
2. Turn on **Keep iCloud Passwords Signed In** in **Settings → Patches** (or run `diatweaks enable persistICloudPasswords`) and relaunch Dia.
3. The persistent copy uses the extension management permission to disable Apple’s original extension in that profile once the local relay answers. The original stays installed for updates. If you turn persistence off, re-enable the original in `chrome://extensions`.
4. Pair **iCloud Passwords (Persistent)** once with the 6-digit macOS verification code. Subsequent Dia relaunches resume that session automatically.

## Security tradeoffs

Because the session key stays in memory in the relay daemon across Dia relaunches, a newly launched Dia process inherits the previous process’s pairing without asking for another 6-digit code until you log out, reboot, or turn the tweak off. The same goes for a new DiaTweaks installed on this Mac: whoever can sign with the “DiaPatches Local Signing” key in your login keychain can install one that inherits the session. Keep this tweak opt-in and only enable it if your macOS login/Touch ID boundary matches your threat model.

The checks keep other programs from connecting to the relay directly. They can’t protect the session from malware that already runs as you and can replace files in the DiaTweaks folder, because it could put itself between Dia and `diapatch`.
