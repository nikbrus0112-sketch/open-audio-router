// Popup controller: subscribes to the service worker's live mixer state, runs
// the level-meter loop, and turns user actions into background messages.
// All rendering is in view.js.
import { render, renderLevels } from './view.js';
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

function draw() {
  state.devices = localDevices && localDevices.length ? localDevices : portDevices;
  render(root, state, handlers);
}

async function run(fn) {
  state.message = null;
  try {
    const r = await fn();
    if (r && SITE_MESSAGES[r.status]) state.message = { text: SITE_MESSAGES[r.status], tone: 'warning' };
  } catch (e) {
    state.message = { text: explainError(e), tone: 'warning' };
  }
  draw();
}

const volTimers = new Map();
const handlers = {
  onDevice: (row, label) =>
    run(() => {
      if (row.mode === 'captured') return send('setForceDevice', { tabId: row.tabId, label });
      if (row.isActive && !rememberOn) return send('startForce', { tabId: row.tabId, label, percent: row.percent });
      return send('setSiteDevice', { tabId: row.tabId, label }); // other tabs can't be captured from here
    }),
  onRemember: (row, on) => {
    rememberOn = on;
    return run(async () => {
      if (on) {
        await send('stopForce', { tabId: row.tabId });
        return send('setSiteDevice', { tabId: row.tabId, label: row.label });
      }
      return send('startForce', { tabId: row.tabId, label: row.label, percent: row.percent });
    }).then(() => {
      if (state.message) syncRemember(); // failed: the toggle follows the row's real mode again
    });
  },
  onVolume: (row, percent) => {
    clearTimeout(volTimers.get(row.tabId));
    volTimers.set(row.tabId, setTimeout(() => run(() => send('setVolume', { tabId: row.tabId, percent: clampPercent(percent) })), 120));
  },
  onStop: (row) => run(() => send('stopForce', { tabId: row.tabId })),
  onAllow: (row) => {
    state.message = { text: 'Look for Chrome’s permission prompt next to the address bar…', tone: '' };
    draw();
    return run(() => send('requestSitePermission', { tabId: row.tabId }));
  },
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
  const port = chrome.runtime.connect({ name: 'mixer' });
  port.onMessage.addListener((m) => {
    if (!m || m.type !== 'mixer') return;
    state.rows = m.rows || [];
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
  state.labelsHidden = labelsHidden(outs) && !choices.length && !portDevices.length;
}

async function loadShortcuts() {
  const NAMES = { 'force-route': 'Capture', 'cycle-device': 'Next device' };
  try {
    const cmds = await chrome.commands.getAll();
    state.shortcuts = cmds
      .filter((c) => NAMES[c.name])
      .map((c) => ({ label: NAMES[c.name], keys: !c.shortcut ? [] : c.shortcut.includes('+') ? c.shortcut.split('+') : [...c.shortcut] }));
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
