// Settings controller: loads devices, saved sites and shortcuts, routes by
// #hash, plays test tones and handles forget/undo. All rendering is in view.js.
import { render, PANES } from './view.js';
import { listChoices, labelsHidden, findDevice } from '../lib/devices.js';
import { listRules } from '../lib/rules.js';

const REPO_URL = 'https://github.com/nikbrus0112-sketch/open-audio-router';
const UNDO_MS = 5000;
const TONE = { hz: 440, seconds: 0.8, amplitude: 0.1 }; // 0.1 = −20 dBFS

const root = document.getElementById('root');
const paneFromHash = () => (PANES.some((p) => `#${p.id}` === location.hash) ? location.hash.slice(1) : 'devices');
const state = {
  pane: paneFromHash(),
  devices: [],
  labelsHidden: false,
  testing: null,
  rules: [],
  query: '',
  toast: null,
  shortcuts: [],
  version: chrome.runtime.getManifest().version,
  repoUrl: REPO_URL,
};
let outs = [];
let forgotten = null;
let toastTimer = null;

const draw = () => render(root, state, handlers);

function send(type, payload = {}) {
  return chrome.runtime.sendMessage({ type, ...payload }).then((res) => {
    if (!res || !res.ok) throw new Error((res && res.error) || 'No response from extension');
    return res.result;
  });
}

async function loadDevices() {
  try {
    outs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audiooutput');
  } catch (_) {
    outs = [];
  }
  state.devices = listChoices(outs);
  if (state.devices.length) chrome.storage.local.set({ devices: state.devices, devicesUpdatedAt: Date.now() });
  state.labelsHidden = labelsHidden(outs);
}

async function loadRules() {
  const { siteRules } = await chrome.storage.local.get('siteRules');
  state.rules = listRules(siteRules);
}

async function loadShortcuts() {
  const cmds = await chrome.commands.getAll();
  state.shortcuts = cmds
    .filter((c) => !c.name.startsWith('_'))
    .map((c) => ({ name: c.name, description: c.description, keys: !c.shortcut ? [] : c.shortcut.includes('+') ? c.shortcut.split('+') : [...c.shortcut] }));
}

// A short 440 Hz tone at −20 dBFS on one device, with 20 ms fades so it doesn't click.
async function playTone(label) {
  let sinkId = '';
  if (label) {
    const dev = findDevice(outs, label);
    if (!dev) throw new Error(`Device not found: ${label}`);
    sinkId = dev.deviceId;
  }
  const ctx = new AudioContext({ sinkId });
  try {
    if (ctx.state === 'suspended') await ctx.resume();
    const t = ctx.currentTime;
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.frequency.value = TONE.hz;
    gain.gain.setValueAtTime(0, t);
    gain.gain.linearRampToValueAtTime(TONE.amplitude, t + 0.02);
    gain.gain.setValueAtTime(TONE.amplitude, t + TONE.seconds - 0.02);
    gain.gain.linearRampToValueAtTime(0, t + TONE.seconds);
    osc.connect(gain).connect(ctx.destination);
    const ended = new Promise((resolve) => (osc.onended = resolve));
    osc.start(t);
    osc.stop(t + TONE.seconds);
    await Promise.race([ended, new Promise((r) => setTimeout(r, TONE.seconds * 1000 + 500))]);
  } finally {
    await ctx.close().catch(() => {});
  }
}

function showToast(toast) {
  clearTimeout(toastTimer);
  state.toast = toast;
  if (toast) {
    toastTimer = setTimeout(() => {
      state.toast = null;
      forgotten = null;
      draw();
    }, UNDO_MS);
  }
}

const handlers = {
  onTest: async (label) => {
    if (state.testing !== null) return;
    state.testing = label;
    draw();
    try {
      await playTone(label);
    } catch (e) {
      console.warn('[open-audio-router] test tone', e);
    } finally {
      state.testing = null;
      draw();
    }
  },
  onSetup: () => chrome.tabs.create({ url: chrome.runtime.getURL('src/setup/setup.html') }),
  onSearch: (q) => {
    state.query = q;
    draw();
  },
  onRuleDevice: (host, label) => send('setRule', { host, label }),
  onForget: async (host) => {
    const rule = state.rules.find((r) => r.host === host);
    if (!rule) return;
    await send('deleteRule', { host });
    forgotten = { host, label: rule.label };
    showToast({ text: `Forgot ${host}`, undo: true });
    draw();
  },
  onUndo: async () => {
    if (!forgotten) return;
    const { host, label } = forgotten;
    forgotten = null;
    showToast(null);
    draw();
    await send('setRule', { host, label });
  },
  onChangeShortcuts: () => chrome.tabs.create({ url: 'chrome://extensions/shortcuts' }),
};

addEventListener('hashchange', () => {
  state.pane = paneFromHash();
  draw();
});
// Shortcuts may have been changed in chrome://extensions/shortcuts meanwhile.
addEventListener('focus', () => loadShortcuts().then(draw).catch(() => {}));
navigator.mediaDevices?.addEventListener?.('devicechange', () => loadDevices().then(draw));
chrome.storage.onChanged.addListener((c, area) => {
  if (area === 'local' && c.siteRules) loadRules().then(draw);
});

(async () => {
  draw();
  await Promise.all([loadDevices(), loadRules(), loadShortcuts().catch(() => {})]);
  draw();
  document.documentElement.dataset.ready = '1';
})();
