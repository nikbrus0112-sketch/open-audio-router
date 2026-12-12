# Hands-on checks (about 10 minutes)

> **Status:** checks 1–5 were waived by the owner on 2026-12-11 for v0.1.0; for v0.2.0 all six were waived with the owner review, phase 12.2; for v0.3.0 the Mac app checks below were waived with phase 19.2 (not verified by ear, eye or keyboard). They remain the checklist for confirming a release on real hardware.

Automated tests can't hear your speakers or press real keys, so these checks are yours. Connect at least two outputs first (for example MacBook speakers + headphones/AirPods). Write the answers under each item.

**Install:** `chrome://extensions` → Developer mode on → Load unpacked → this folder.

1. **Phase 2.2 – device names.** In the setup tab that opens, click *Show my devices* → Allow.
   Do the names match System Settings → Sound → Output? → 

2. **Phase 3.3 – remember for this site.** Play a YouTube video. Click the icon → leave *Remember for this site* on → pick your headphones → if shown, *Allow on this site* → Allow. Reload the page. Quit and reopen Chrome, play again.
   Where was the sound each time (after pick / after reload / after restart)? →

3. **Phase 4.2 – capture this tab.** On a different site playing audio: icon → turn *Remember for this site* off (captures the tab) → pick headphones. Then press *Stop*.
   Sound only in headphones while captured? Back to normal after Stop? →

4. **Phase 4.3 – volume boost.** Capture a tab with a talking-head video. Slider to 0%, 100%, 250%.
   Silent / normal / clearly louder? Lip-sync OK? →

5. **Phase 5.3 – hotkeys.** On a playing tab press `Alt+Shift+R`, then `Alt+Shift+D` twice, then `Alt+Shift+R`.
   Capture turned on (badge CAP)? Device changed each press? Capture turned off? →

6. **Phase 12.2 – v0.2.0 look and listen.** Reload the extension. Play YouTube in one tab and Spotify Web or SoundCloud in another.
   Open the popup on the YouTube tab, capture it to headphones at 200% and watch the meter. Check the other tab's row under *Playing now*. Open Settings → Devices and press *Test* on each device. Repeat in macOS dark mode.
   Looks clean, nothing cut off? Meter follows the music? Each test tone from the named device? →


## Mac app (v0.3.0, phase 19.2, waived)

**Install:** unzip `OpenAudioRouter-mac-v0.3.0.zip`, run `./install.sh`, then in `~/Applications` right-click **Open Audio Router → Open**. Reload the extension. Connect two outputs and play Music or Spotify plus a YouTube tab.

1. Click the menu bar icon (speaker). Does the panel look right in light and dark mode? →
2. Route Music/Spotify to headphones at 150 %. Only in the headphones, and louder? Lip-sync OK on a video? →
3. Change the YouTube tab's device from the panel. Did the tab move? →
4. Change the system output from the top menu. Did the Mac's output change? →
5. Unplug the headphones (the app falls back to the system output), then replug them. Does the route come back? →
6. Settings → General → turn on **Open at login**, restart the Mac. Is the menu bar icon there after login? →
