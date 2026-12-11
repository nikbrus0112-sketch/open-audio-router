# Changelog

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
