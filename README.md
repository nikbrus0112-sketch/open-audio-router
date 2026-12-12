# Open Audio Router

[![test](https://github.com/nikbrus0112-sketch/open-audio-router/actions/workflows/test.yml/badge.svg)](https://github.com/nikbrus0112-sketch/open-audio-router/actions/workflows/test.yml)

A free, open-source Chrome extension that sends any tab's audio to any output device: speakers, headphones, AirPods, or a virtual cable like BlackHole or VB-Cable for Discord and OBS.

No accounts, no license keys, no paid tier, no analytics. Nothing leaves your browser.

## Screenshots

| Popup: a captured tab boosted to 250% | Popup: every tab that's playing (dark) |
|---|---|
| <img src="docs/screens/popup-captured-boosted-light.png" width="360" alt="Popup mixer with the current tab captured to AirPods Pro at 250% and a live level meter"> | <img src="docs/screens/popup-six-tabs-dark.png" width="360" alt="Popup mixer in dark mode listing six tabs, each with its own device menu"> |

| Settings: saved sites | Settings: devices with test tones (dark) |
|---|---|
| <img src="docs/screens/options-sites-light.png" width="450" alt="Saved Sites pane with search, an inline device menu per site and an Undo toast"> | <img src="docs/screens/options-devices-dark.png" width="450" alt="Devices pane in dark mode with a Test button per output device"> |

## Mac app (new in v0.3.0)

A menu bar app for macOS 14.2+ that routes each **Mac app** (Spotify, Zoom, Music…) to its own output with 0–300% volume, and shows the extension's Chrome tabs in the same panel. See [`mac/README.md`](mac/README.md) for install, the one-time Gatekeeper step and permissions.

| Menu bar panel: Chrome tabs and apps | Menu bar panel (dark) |
|---|---|
| <img src="docs/screens/mac-panel-light.png" width="340" alt="Menu bar panel with the system output menu, a captured YouTube tab at 200% with a meter, a remembered radio tab, Chrome shown as per-tab, and Music on the MacBook speakers"> | <img src="docs/screens/mac-panel-dark.png" width="340" alt="Menu bar panel in dark mode with Spotify routed to AirPods Pro at 150% and zoom.us on the system default"> |

## What it does

| | |
|---|---|
| **Remember for this site** | Pick a device for youtube.com once and it's used on every visit, in every tab, after restarts. |
| **Capture just this tab** | Turn *Remember for this site* off (or press `Alt+Shift+R`). Works on any site, including ones that block the method above. Lasts until the tab closes. |
| **Volume boost** | 0–300% per captured tab. |
| **Unlimited tabs** | Route as many tabs to as many devices as you like. |
| **Hotkeys** | `Alt+Shift+R` capture this tab (again to stop) · `Alt+Shift+D` next device. Change them at `chrome://extensions/shortcuts`. |
| **Mixer popup** | The current tab at the top, plus every tab that's playing sound, each with its own device menu. |
| **Live level meters** | A moving level bar for each captured tab, after the volume boost. Meters need capture mode: Chrome only lets an extension measure audio it captures, so other playing tabs show a small "playing" indicator instead. |
| **Test tones** | Settings → Devices plays a short tone on any output, so you can tell your speakers apart. |
| **Saved sites** | Search every remembered site, change its device in place, and undo an accidental Forget. |

## Install (unpacked)

1. Clone this repo (`git clone https://github.com/nikbrus0112-sketch/open-audio-router.git`) or download the zip from [Releases](https://github.com/nikbrus0112-sketch/open-audio-router/releases) and unzip it.
2. Open `chrome://extensions`, turn on **Developer mode**.
3. Click **Load unpacked** and choose the folder containing `manifest.json`.
4. A setup tab opens. Click **Show my devices**, then **Allow**. This lets the extension read your device *names*; the microphone is closed straight away and nothing is recorded.

Requires Chrome 116 or newer (also works in Edge, Brave and other Chromium browsers).

## Using it

Click the toolbar icon on a tab that's playing audio. The top card is the current tab: pick a device and choose how with the **Remember for this site** switch.

- **Remember for this site (on).** Chrome only lets a website switch speakers if that site has microphone permission. The first time, the popup shows **Allow on this site**: click it and choose Allow in Chrome's prompt. The extension never records, but the site *could* use your mic later, so only do this for sites you trust. You can revoke it any time from the padlock menu. The toolbar badge shows **ON** when it's working and **!** when it needs your attention.
- **Capture just this tab (off).** No site permissions needed. Chrome shows a "sharing audio" indicator on the tab while it's captured, and after a browser restart you click the icon (or press `Alt+Shift+R`) again to re-capture. The badge shows **CAP**.

Moving the volume slider switches the tab to capture mode, because volume boost needs the capture pipeline.

Below the card, **Playing now** lists the other tabs making sound. You can change a tab's saved device from there. Chrome only lets an extension capture the tab whose icon you clicked, so boosting another tab takes one click on **Switch to this tab to boost**. The gear opens Settings (devices, saved sites, shortcuts, about).

## How it works

- **Site mode:** a content script in the page's main world calls `HTMLMediaElement.setSinkId()` on every `<audio>`/`<video>` (including ones created later, and ones inside shadow DOM once they call `play()`) and `AudioContext.setSinkId()` on every Web Audio context. Devices are remembered by *name*, because Chrome gives each site a different hashed ID for the same device. Embedded iframes follow the top page's choice.
- **Capture mode:** `chrome.tabCapture` hands the tab's audio stream to an offscreen document, which plays it through an `AudioContext` with a gain node (volume) pointed at the chosen device with `setSinkId()`.

## Develop

```sh
npm test          # unit tests, no dependencies (Node 20+)
npm run smoke     # loads the extension in headless Chrome (pip install playwright)
npm run screens   # renders every popup/settings state in light and dark to test/screens/
npm run package   # dist/open-audio-router-v<version>.zip
```

`npm run smoke` needs a Chrome build that still honours `--load-extension` (Chrome for Testing or Chromium; branded Chrome 137+ ignores it). Point `CHROME=/path/to/binary` at it if needed. Playwright's bundled Chromium works: `python3 -m playwright install chromium`.

Hands-on checks that need real speakers are listed in [`HUMAN_CHECKS.md`](HUMAN_CHECKS.md).

## Known limits

- Site mode needs microphone permission on each site you route (a Chrome rule, not ours). If Chrome tightens this, capture mode still works.
- In site mode, players embedded from another site (for example a YouTube embed) only follow the choice if that embed is also allowed to use the microphone; otherwise they stay on the default device. Capture mode covers them.
- Capture mode can't run on `chrome://` pages or the Web Store, and needs one click per tab after a restart.
- Two devices with exactly the same name are treated as one.
- Chrome has no API for an extension to change the *system* default device; this only routes browser tabs.
- Level meters only work for captured tabs (Chrome only lets extensions measure audio they capture).
- Capture mode, volume boost, keyboard shortcuts, meters and test tones have not yet been verified on real hardware.

## License

MIT. Written from scratch; no code from other audio-routing extensions.
