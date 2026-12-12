# Chrome ↔ Mac app bridge protocol

The extension talks to the Mac app through Chrome **native messaging**:

```
extension (service worker) ⇄ stdio, 4-byte little-endian length + UTF-8 JSON ⇄ oar-native-host ⇄ bridge.sock (newline-delimited JSON) ⇄ Open Audio Router.app
```

- Host name: `com.openaudiorouter.bridge`. `mac/scripts/install.sh` (or Settings → Chrome → Install) writes its manifest into each Chromium browser's `NativeMessagingHosts` folder.
- Extension ID: **`dfjogmehimmddiedhjdmpeapcabippbg`**. It's fixed by the `key` in `manifest.json` (from `scripts/make_key.py`), so it's the same for every unpacked install, in any folder. The host manifest's `allowed_origins` is `chrome-extension://dfjogmehimmddiedhjdmpeapcabippbg/`.
- `oar-native-host` relays messages unchanged in both directions. While the app isn't running it keeps retrying the socket every 2 s and remembers only the latest `hello` and `mixer`, which it replays on connect. Its own first line on every connect is `{type:"host", browser, pid}`: the bundle ID of the browser that launched it ("" if unknown), so the app knows which browser each connection is.
- Without the Mac app, `connectNative` fails once ("host not found"). The extension reads `runtime.lastError` (so nothing is logged) and tries again at the next service-worker start.

Example messages for every type live in `shared/protocol/*.json`. The Node tests (`test/bridge.test.js`) and the Swift tests (`mac/Tests/OARBridgeTests`) both use them.

## Extension → app

| Message | When |
|---|---|
| `{type:"hello", version, extensionId}` | on connect |
| `{type:"mixer", activeTabId, rows, devices, allRouted}` | on connect and after every change (same debounced source as the popup, ≤ 1 per 100 ms). `rows` are the popup's mixer rows, with `canCapture: false` and `canBoost` only for captured tabs (the app can't start a capture). |
| `{type:"levels", levels:{[tabId]:{rms, peak}}}` | 10 Hz while the app has asked for meters; linear values from captured tabs |
| `{id, ok:true, result}` / `{id, ok:false, code, error}` | reply to an app request |

## App → extension

| Message | Effect |
|---|---|
| `{type:"meters", on}` | start/stop the 10 Hz `levels` stream (the menu bar panel is open/closed); sent on every connect |
| `{id, type:"setSiteDevice", tabId, label}` | remember `label` for the tab's site and apply it (site mode); `label: ""` = system default |
| `{id, type:"setForceDevice", tabId, label}` | change a captured tab's device; `not-captured` error otherwise |
| `{id, type:"setVolume", tabId, percent}` | change a captured tab's volume (0–300); `not-captured` error otherwise |
| `{id, type:"activateTab", tabId}` | bring the tab and its window to the front |
| `{id, type:"allRouted", on}` | the app routes all of this browser natively: the popup shows "All of Chrome is routed by the Mac app". Sent once the host says which browser it is, when the opt-in changes, and `on:false` when the app quits |

There's deliberately no `startForce`. Chrome only lets an extension start a capture from a click on its icon or its keyboard shortcut, so the menu bar offers **Open tab** and tells the user to press ⌥⇧R.

Validation is the same as the popup's: `tabId` a non-negative integer, `label` a string of at most 200 characters, `percent` finite (clamped to 0–300). A bad request gets `{id, ok:false, code:"bad-request"}`.
