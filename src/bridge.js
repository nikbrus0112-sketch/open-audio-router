// Native bridge to the Open Audio Router Mac app (docs/bridge-protocol.md).
// Pure logic plus a small connector; chrome.* comes in through `deps` so tests can fake it.
// When the Mac app isn't installed, connectNative fails once and the bridge stays quiet
// until the next service-worker start.

export const HOST_NAME = 'com.openaudiorouter.bridge';
export const LEVELS_MS = 100; // 10 Hz while the Mac app's panel shows meters

const isTab = (v) => Number.isInteger(v) && v >= 0;
const isLabel = (v) => typeof v === 'string' && v.length <= 200;

// Returns an error message, or null when the request is well formed.
export function validateRequest(m) {
  if (!m || typeof m !== 'object') return 'not an object';
  if (!Number.isInteger(m.id)) return 'missing id';
  switch (m.type) {
    case 'setSiteDevice':
    case 'setForceDevice':
      return isTab(m.tabId) && isLabel(m.label) ? null : 'needs tabId and label';
    case 'setVolume':
      return isTab(m.tabId) && Number.isFinite(m.percent) ? null : 'needs tabId and percent';
    case 'activateTab':
      return isTab(m.tabId) ? null : 'needs tabId';
    case 'allRouted':
      return typeof m.on === 'boolean' ? null : 'needs on';
    default:
      return `unknown request type ${m.type}`;
  }
}

// The Mac app can't start a capture (Chrome only allows that from a click on the
// extension or its shortcut), so only captured rows offer volume there.
export function forMac(state) {
  return {
    ...state,
    rows: (state.rows || []).map((r) => ({ ...r, canCapture: false, canBoost: r.mode === 'captured' })),
  };
}

// deps: { connectNative(name) -> Port, lastError() -> {message}|undefined, getState() -> Promise<state>,
//         getLevels() -> Promise<{[tabId]:{rms,peak}}>, handlers: {type: (msg) => Promise<result>},
//         hello: {...}, setInterval, clearInterval }
export function createBridge(deps) {
  let port = null;
  let status = 'idle'; // idle | connected | no-host | closed
  let lastError = null;
  let meterTimer = null;
  let pushing = Promise.resolve();

  const post = (m) => {
    try {
      port && port.postMessage(m);
    } catch (_) {
      /* disconnected mid-send */
    }
  };

  function stopMeters() {
    if (meterTimer) deps.clearInterval(meterTimer);
    meterTimer = null;
  }

  async function onMessage(m) {
    if (m && m.type === 'meters') {
      stopMeters();
      if (m.on) {
        let wasEmpty = false;
        meterTimer = deps.setInterval(async () => {
          const levels = await deps.getLevels().catch(() => ({}));
          const empty = !Object.keys(levels).length;
          if (!(empty && wasEmpty)) post({ type: 'levels', levels });
          wasEmpty = empty;
        }, LEVELS_MS);
      }
      return;
    }
    if (!m || m.id === undefined) return; // hello/ack from the host: nothing to do
    const bad = validateRequest(m);
    if (bad) return post({ id: m.id, ok: false, code: 'bad-request', error: bad });
    try {
      const result = await deps.handlers[m.type](m);
      post({ id: m.id, ok: true, result: result === undefined ? null : result });
    } catch (e) {
      post({ id: m.id, ok: false, code: e.code || 'error', error: String(e.message || e) });
    }
  }

  return {
    get status() { return status; },
    get lastError() { return lastError; },
    connected: () => status === 'connected',
    connect() {
      if (port) return;
      try {
        port = deps.connectNative(HOST_NAME);
      } catch (e) {
        status = 'no-host'; lastError = String(e.message || e); port = null;
        return;
      }
      status = 'connected';
      port.onMessage.addListener((m) => { onMessage(m); });
      port.onDisconnect.addListener(() => {
        const err = deps.lastError(); // reading it marks it handled (no "Unchecked runtime.lastError")
        lastError = err ? err.message : null;
        status = lastError && /not found|forbidden/i.test(lastError) ? 'no-host' : 'closed';
        port = null;
        stopMeters();
      });
      post({ type: 'hello', ...deps.hello });
      this.push();
    },
    // Sends the current mixer state; calls are serialised so pushes can't arrive out of order.
    push() {
      if (!port) return pushing;
      pushing = pushing.then(async () => {
        if (!port) return;
        const state = await deps.getState();
        post({ type: 'mixer', ...forMac(state) });
      }).catch(() => {});
      return pushing;
    },
  };
}
