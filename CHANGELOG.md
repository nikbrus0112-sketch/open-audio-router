# Changelog

## v0.3.0 (2026-12-11)

Adds **Open Audio Router for Mac**, a menu bar app that routes whole Mac apps, and connects it to the extension.

### New: Mac app (macOS 14.2+)
- **Per-app output and volume.** Send Spotify, Zoom, Music or any app to its own device at 0–300%, using Core Audio process taps. Choices are remembered by device name and re-applied whenever the app plays. If the device is unplugged, the app falls back to the system output until it returns. "System default" follows the Mac's output.
- **One panel for apps and tabs.** The menu bar panel shows the system output picker, every Chrome tab the extension sees (device menu, plus volume and a live meter for captured tabs) and every app playing sound. Meters run only while the panel is open; idle CPU is about 0%.
- **Settings:** saved apps (change device, Forget, Undo), a test tone per device, the Chrome connection (status, extension ID, Install/Repair), open at login, show meters, and About.
- **Browsers are guarded.** Chrome, Edge, Brave, Arc, Vivaldi, Opera and Chromium stay per-tab (handled by the extension) unless you choose **Route all of …**.
- `install.sh` / `install.sh --uninstall`, and `oarctl` for scripting.

### Changed in the extension
- **The extension now has a fixed ID** (`dfjogmehimmddiedhjdmpeapcabippbg`) so the Mac app can talk to it. **If you loaded an earlier version unpacked, Chrome treats this as a new extension: your saved sites, device list and setup start fresh.** Re-run setup and re-pick devices for your sites.
- New `nativeMessaging` permission, used only to talk to the Mac app on this computer. Without the app installed it stays silent.
- When the Mac app routes all of Chrome, the popup says so.

### Known limits
- The Mac app is signed with a self-made certificate, not an Apple Developer ID. The first launch needs **right-click → Open** (or **System Settings → Privacy & Security → Open Anyway**).
- Capturing a tab still starts in Chrome (click the extension or press **⌥⇧R**). Chrome doesn't let the Mac app start a capture.
- The v0.3.0 owner review on a real Mac was waived. The Mac app is covered by automated tests that route a test tone silently through BlackHole and record it, not by listening.
- Everything listed under v0.2.0 still applies to the extension.

## v0.2.0 (2026-12-11)

A redesign in a minimal macOS style, light and dark following the system.

### New
- **Mixer popup.** The current tab sits at the top with its device menu, a "Remember for this site" switch, a 0–300% volume slider and a level meter. Below it, **Playing now** lists every other tab making sound (or heard in the last minute), each with its own device menu.
- **Live level meters** for captured tabs, measured after the volume boost, with a peak marker. Tabs that aren't captured show a small "playing" indicator.
- **Settings redesign** with a sidebar: **Devices** (a 0.8 s test tone on any output), **Saved Sites** (search, change a site's device in place, Undo after Forget), **Shortcuts** (your current keys, with a link to change them) and **About** (version and privacy).
- Toolbar badge colours match the popup: CAP blue, ON green, ! orange.
- Respects "Reduce motion"; every control has an accessible name.

### Changed
- Other tabs can't be captured from the popup (a Chrome rule: capture needs a click on that tab), so their rows offer **Switch to this tab to boost** instead of a dead slider.
- The popup and settings update live while open.

### Known limits
- Level meters only work for captured tabs.
- Capture mode, volume boost, keyboard shortcuts, meters and test tones have not yet been verified on real hardware (automated tests only; see `HUMAN_CHECKS.md`). The v0.2.0 owner review was waived.
- Site mode needs microphone permission on each site you route (a Chrome rule). Players embedded from another site only follow it if the embed also has mic permission.
- Capture mode needs one click (or `Alt+Shift+R`) per tab after a browser restart, and can't run on `chrome://` pages or the Web Store.
- Two devices with exactly the same name are treated as one.
- Chrome has no API to change the *system* default device; only browser tabs are routed.

## v0.1.0 (2026-12-11)

First release: remember a device per site, capture any tab to any device, 0–300% volume boost, unlimited tabs, hotkeys, saved-sites page.
