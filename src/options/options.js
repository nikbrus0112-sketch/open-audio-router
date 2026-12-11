// Settings controller: loads devices, saved sites and shortcuts, routes by
// #hash, plays test tones and handles forget/undo. All rendering is in view.js.
import { render, PANES } from './view.js';
import { shortcutKeys } from '../lib/shortcuts.js';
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
let forgotten = []; // sites forgotten while the current Undo toast is up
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
    .map((c) => ({ name: c.name, description: c.description, keys: shortcutKeys(c.shortcut) }));
}

// A short 440 Hz tone at −20 dBFS on one device, with 20 ms fades so it doesn't click.
// Everything, including resume(), is raced against a timeout so a stuck device can't
// leave the Test buttons disabled.
async function playTone(label) {
  let sinkId = '';
  if (label) {
    const dev = findDevice(outs, label);
    if (!dev) throw new Error(`Device not found: ${label}`);
    sinkId = dev.deviceId;
  }
  const ctx = new AudioContext({ sinkId });
  const play = async () => {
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
    await ended;
  };
  try {
    await Promise.race([play(), new Promise((r) => setTimeout(r, TONE.seconds * 1000 + 1000))]);
  } finally {
    await ctx.close().catch(() => {});
  }
}

const focusOn = (selector) => root.querySelector(selector)?.focus(); // call right after draw()

function showToast(toast) {
  clearTimeout(toastTimer);
  state.toast = toast;
  if (toast) {
    toastTimer = setTimeout(() => {
      state.toast = null;
      forgotten = [];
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
  onRuleDevice: async (host, label) => {
    try {
      await send('setRule', { host, label });
    } catch (e) {
      showToast({ text: `Couldn’t save ${host}: ${e.message}`, undo: false });
      await loadRules(); // put the menu back to what's actually stored
      draw();
    }
  },
  onForget: async (host) => {
    const rule = state.rules.find((r) => r.host === host);
    if (!rule) return;
    try {
      await send('deleteRule', { host });
    } catch (e) {
      showToast({ text: `Couldn’t forget ${host}: ${e.message}`, undo: false });
      return draw();
    }
    forgotten.push({ host, label: rule.label });
    showToast({ text: forgotten.length === 1 ? `Forgot ${host}` : `Forgot ${forgotten.length} sites`, undo: true });
    draw();
    focusOn('#undo'); // the focused row is gone; keep keyboard users in place
  },
  onUndo: async () => {
    if (!forgotten.length) return;
    const restore = forgotten;
    try {
      for (const { host, label } of restore) await send('setRule', { host, label });
    } catch (e) {
      showToast({ text: `Couldn’t restore: ${e.message}`, undo: true });
      return draw();
    }
    forgotten = [];
    showToast(null);
    await loadRules();
    draw();
    focusOn(`#rules button[data-host="${CSS.escape(restore[0].host)}"]`);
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
