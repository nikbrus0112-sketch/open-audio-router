// Popup controller: subscribes to the service worker's live mixer state, runs
// the level-meter loop, and turns user actions into background messages.
// All rendering is in view.js.
import { render, renderLevels } from './view.js';
import { shortcutKeys } from '../lib/shortcuts.js';
import { listChoices, labelsHidden } from '../lib/devices.js';
import { clampPercent } from '../lib/volume.js';
import { toBar, toDbfs, smooth, peakHold } from '../lib/meter.js';

const root = document.getElementById('root');
// ?tab=<id> overrides the active-tab lookup. Used only by the smoke tests, which
// open this page in a normal tab and point it at a fixture tab.
const TAB_OVERRIDE = Number(new URLSearchParams(location.search).get('tab')) || null;

const state = { rows: [], devices: [], labelsHidden: false, levels: {}, message: null, shortcuts: undefined };
let tabId = null;
let portDevices = [];
let localDevices = null; // fresher than the worker's cache when the popup can read labels itself
let rememberOn = true; // toggle position for the active row, between the click and the next push
let closing = false;

function send(type, payload = {}) {
  return chrome.runtime.sendMessage({ type, ...payload }).then((res) => {
    if (!res) throw new Error('No response from extension');
    if (!res.ok) throw Object.assign(new Error(res.error), { code: res.code });
    return res.result;
  });
}

function explainError(e) {
  const map = {
    'needs-setup': 'Finish setup first so the extension can see device names.',
    'not-found': 'That device isn’t connected right now.',
    unroutable: 'Chrome doesn’t allow extensions on this page.',
  };
  const msg = map[e.code] || e.message || String(e);
  if (/invoked|activeTab|Extension has not been invoked/i.test(msg)) {
    return 'Chrome needs you to click the extension icon (or press the shortcut) on this tab before it can be captured.';
  }
  if (/Cannot capture a tab with an active stream/i.test(msg)) return 'This tab is already being captured.';
  return msg;
}

const SITE_MESSAGES = {
  'reload-needed': 'Reload this page once so the extension can reach it.',
  error: 'Something went wrong applying the device.',
};

let hiddenLocally = false; // this page can't read device names

function draw() {
  state.devices = localDevices && localDevices.length ? localDevices : portDevices;
  state.labelsHidden = hiddenLocally && !state.devices.length;
  render(root, state, handlers);
}

let port = null;
const askForState = () => port && port.postMessage({ type: 'hello', tabId });

// Controls are updated optimistically (patch the row, then send), so the view never
// redraws the pre-action state while the worker's push is still on its way. On failure
// we ask the worker for the real state again.
async function run(fn, { hint } = {}) {
  state.message = hint || null;
  draw();
  try {
    const r = await fn();
    state.message = r && SITE_MESSAGES[r.status] ? { text: SITE_MESSAGES[r.status], tone: 'warning' } : hint ? state.message : null;
  } catch (e) {
    state.message = { text: explainError(e), tone: 'warning' };
    syncRemember();
    askForState();
  }
  draw();
}

const patch = (tabId, fields) => {
  const row = state.rows.find((r) => r.tabId === tabId);
  if (row) Object.assign(row, fields);
};

// Volume: debounced while dragging, sent at once on release or when the popup closes.
// While a change is pending, pushes don't move that slider under the user's finger.
const volTimers = new Map();
const pendingPercent = new Map();
function sendVolume(tabId) {
  clearTimeout(volTimers.get(tabId));
  volTimers.delete(tabId);
  if (!pendingPercent.has(tabId)) return;
  const percent = pendingPercent.get(tabId);
  run(() => send('setVolume', { tabId, percent })).finally(() => {
    if (pendingPercent.get(tabId) === percent) pendingPercent.delete(tabId);
  });
}

const handlers = {
  onDevice: (row, label) => {
    const { tabId, mode, isActive, percent } = row;
    patch(tabId, { label, missing: false });
    return run(() => {
      if (mode === 'captured') return send('setForceDevice', { tabId, label });
      if (isActive && !rememberOn) return send('startForce', { tabId, label, percent });
      return send('setSiteDevice', { tabId, label }); // other tabs can't be captured from here
    });
  },
  onRemember: (row, on) => {
    const { tabId, label, percent } = row;
    rememberOn = on;
    patch(tabId, { mode: on ? (label ? 'remembered' : 'default') : 'captured', status: null });
    return run(async () => {
      if (on) {
        await send('stopForce', { tabId });
        return send('setSiteDevice', { tabId, label });
      }
      return send('startForce', { tabId, label, percent });
    });
  },
  onVolume: (row, percent, commit) => {
    const p = clampPercent(percent);
    pendingPercent.set(row.tabId, p);
    patch(row.tabId, { percent: p });
    clearTimeout(volTimers.get(row.tabId));
    if (commit) sendVolume(row.tabId);
    else volTimers.set(row.tabId, setTimeout(() => sendVolume(row.tabId), 120));
  },
  onStop: (row) => {
    patch(row.tabId, { mode: row.label ? 'remembered' : 'default' });
    return run(() => send('stopForce', { tabId: row.tabId }));
  },
  onAllow: (row) =>
    run(() => send('requestSitePermission', { tabId: row.tabId }), {
      hint: { text: 'Look for Chrome’s permission prompt next to the address bar…', tone: '' },
    }),
  onSwitchTab: async (row) => {
    try {
      const tab = await chrome.tabs.update(row.tabId, { active: true });
      await chrome.windows.update(tab.windowId, { focused: true });
    } catch (_) {}
  },
  onSettings: () => chrome.tabs.create({ url: chrome.runtime.getURL('src/options/options.html#devices') }),
  onSetup: () => chrome.tabs.create({ url: chrome.runtime.getURL('src/setup/setup.html') }),
};

function syncRemember() {
  const active = state.rows.find((r) => r.isActive);
  rememberOn = !active || active.mode !== 'captured';
}

// ---------- live state ----------
function connect() {
  port = chrome.runtime.connect({ name: 'mixer' });
  port.onMessage.addListener((m) => {
    if (!m || m.type !== 'mixer') return;
    state.rows = m.rows || [];
    state.allRouted = !!m.allRouted;
    for (const r of state.rows) if (pendingPercent.has(r.tabId)) r.percent = pendingPercent.get(r.tabId);
    portDevices = m.devices || [];
    syncRemember();
    draw();
  });
  // The worker may be stopped while the popup is idle; reconnect and ask again.
  port.onDisconnect.addListener(() => {
    if (!closing) setTimeout(connect, 200);
  });
  port.postMessage({ type: 'hello', tabId });
}

async function loadDevices() {
  let outs = [];
  try {
    outs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audiooutput');
  } catch (_) {}
  const choices = listChoices(outs);
  if (choices.length) {
    localDevices = choices;
    chrome.storage.local.set({ devices: choices, devicesUpdatedAt: Date.now() });
  }
  hiddenLocally = labelsHidden(outs) && !choices.length;
}

async function loadShortcuts() {
  const NAMES = { 'force-route': 'Capture', 'cycle-device': 'Next device' };
  try {
    const cmds = await chrome.commands.getAll();
    state.shortcuts = cmds
      .filter((c) => NAMES[c.name])
      .map((c) => ({ label: NAMES[c.name], keys: shortcutKeys(c.shortcut) }));
  } catch (_) {}
}

// ---------- meters (~20 Hz while the popup is open) ----------
const meters = new Map(); // tabId -> { level, peak: { value, heldMs } }
let lastFrame = 0;
let lastPoll = 0;
let inFlight = false;
let rafId = 0;

function frame(now) {
  rafId = requestAnimationFrame(frame);
  if (now - lastPoll < 50 || inFlight) return;
  if (!state.rows.some((r) => r.mode === 'captured')) {
    if (meters.size) meters.clear();
    return;
  }
  const dt = lastFrame ? now - lastFrame : 50;
  lastPoll = lastFrame = now;
  inFlight = true;
  chrome.runtime
    .sendMessage({ target: 'offscreen', type: 'levels' })
    .then((res) => {
      const raw = (res && res.ok && res.levels) || {};
      const out = {};
      for (const r of state.rows) {
        if (r.mode !== 'captured') continue;
        const lv = raw[r.tabId] || { rms: 0, peak: 0 };
        const prev = meters.get(r.tabId) || { level: 0, peak: null };
        const level = smooth(prev.level, toBar(toDbfs(lv.rms)), dt);
        const peak = peakHold(prev.peak, toBar(toDbfs(lv.peak)), dt); // levels.peak is a linear sample amplitude
        meters.set(r.tabId, { level, peak });
        out[r.tabId] = { level, peak: peak.value };
      }
      state.levels = out;
      renderLevels(root, out);
    })
    .catch(() => {}) // no offscreen engine yet (nothing captured since the browser started)
    .finally(() => (inFlight = false));
}

addEventListener('pagehide', () => {
  closing = true;
  for (const id of [...pendingPercent.keys()]) sendVolume(id); // don't drop a change made just before closing
  cancelAnimationFrame(rafId);
});

(async () => {
  if (TAB_OVERRIDE) tabId = TAB_OVERRIDE;
  else {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    tabId = tab ? tab.id : null;
  }
  draw();
  await Promise.all([loadDevices(), loadShortcuts()]);
  connect();
  navigator.mediaDevices?.addEventListener?.('devicechange', () => loadDevices().then(draw));
  rafId = requestAnimationFrame(frame);
})();
