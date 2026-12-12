# Open Audio Router for Mac

A menu bar app that sends each **Mac app's** sound to its own output device, with a 0–300% volume per app. It also mirrors the Chrome extension's tabs, so browser tabs and apps sit in one panel.

- **Apps:** pick an output for Spotify, Zoom, Music or any app that plays sound. The choice is remembered and applied whenever the app plays, even after a restart. "System default" follows whatever the Mac's output is.
- **Chrome tabs:** every tab the extension sees, with its device menu. Captured tabs get a volume slider and a live meter.
- **Output:** the Mac's default output, one click away.
- **Settings:** saved apps (change device, Forget, Undo), a test tone per device, the Chrome connection (Install/Repair, extension ID), open at login, meters, and About.

No accounts, no analytics, no network connections. Audio is never recorded or stored.

## Requirements
- macOS **14.2** or newer (Core Audio process taps).
- Apple silicon or Intel.
- For the Chrome part: the Open Audio Router extension (v0.3.0 or newer) in a Chromium browser.

## Install from the release zip
1. Download `OpenAudioRouter-mac-v0.3.0.zip` from [Releases](https://github.com/nikbrus0112-sketch/open-audio-router/releases) and double-click it.
2. In Terminal, run the installer from the unzipped folder:
   ```sh
   cd ~/Downloads/OpenAudioRouter-mac-v0.3.0 && ./install.sh
   ```
   It copies the app to `~/Applications` and connects it to every Chromium browser it finds (Chrome, Chrome Beta/Dev/Canary, Chromium, Brave, Edge, Vivaldi).
3. **First launch (Gatekeeper).** The app is signed with a self-made certificate, not an Apple Developer ID, so macOS won't open it with a double-click the first time. In `~/Applications`, **right-click → Open**, then **Open**. If macOS only offers to move it to the Bin, go to **System Settings → Privacy & Security** and click **Open Anyway** next to "Open Audio Router".
4. Reload the extension in `chrome://extensions` so it connects to the app.

`./install.sh --uninstall` removes the app and the browser connections. Your saved apps and settings stay in `~/Library/Application Support/OpenAudioRouter`.

## Permission
The first time the app routes an app, macOS asks to let **Open Audio Router** record system audio. That's how Core Audio process taps work: the app taps the other app's sound and plays it to the device you picked. Nothing is recorded to disk. You can turn it off any time in **System Settings → Privacy & Security → Screen & System Audio Recording**.

## Browsers are guarded
A process tap on Chrome catches **all** of its tabs and would undo the extension's per-tab choices. So Chrome, Edge, Brave, Arc, Vivaldi, Opera and Chromium show **Per-tab (Chrome extension)** in the panel and aren't routed as a whole. If you don't use the extension, opt a browser in with **⋯ → Route all of …** in the panel or **Settings → Chrome**.

Capturing a tab still starts in Chrome (click the extension or press **⌥⇧R**). Chrome only lets an extension capture from a click on the tab, so the panel offers **Open tab** for tabs that aren't captured yet.

## Build from source
Needs Xcode 16 or the Command Line Tools with Swift 6.

```sh
mac/scripts/build-app.sh    # → mac/build/Open Audio Router.app (+ oarctl)
mac/scripts/install.sh      # installs that build
mac/scripts/test.sh         # swift test (works with Command Line Tools only)
mac/scripts/screens.sh      # renders the panel and settings to mac/build/screens
mac/scripts/package.sh      # → dist/OpenAudioRouter-mac-v<version>.zip
```

`build-app.sh` signs with a certificate named **Open Audio Router Local** if you have one (see [SETUP.md](SETUP.md)), so the audio permission survives rebuilds; otherwise it signs ad hoc.

`oarctl` controls the running app from Terminal: `oarctl state`, `oarctl route <bundle id> <device> [percent]`, `oarctl tabs`, `oarctl ui-state`, `oarctl settings open chrome`, and more. See `mac/Sources/OpenAudioRouter/App.swift`.

## Known limits
- Self-signed: the Gatekeeper step above is needed once per install.
- Two devices with exactly the same name are treated as one.
- Tab volume and meters need the tab to be captured in Chrome.
- Not yet verified by hand on the owner's Mac. The automated tests route a test tone silently through BlackHole and record the result.
