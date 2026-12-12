// Service worker: owns state, talks to the offscreen engine (capture mode) and
// to content scripts (site mode), and handles keyboard shortcuts.
import { hostFromUrl, getRule, setRule, normalizeHost } from './lib/rules.js';
import { nextLabel, displayName } from './lib/devices.js';
import { clampPercent, DEFAULT_PERCENT } from './lib/volume.js';
import { buildRows, RECENT_MS } from './lib/mixer.js';
import { createBridge } from './bridge.js';

const OFFSCREEN_URL = 'src/offscreen/offscreen.html';

// ---------- storage helpers ----------
async function getRules() {
  const { siteRules } = await chrome.storage.local.get('siteRules');
  return siteRules || {};
}
async function getCachedDevices() {
  const { devices } = await chrome.storage.local.get('devices');
  return devices || [];
}
// Capture sessions survive service-worker restarts in session storage.
async function getForced() {
  const { forced } = await chrome.storage.session.get('forced');
  return forced || {};
}
// Every read-modify-write of a stored object goes through one queue, so
// concurrent updates (two tabs reporting at once, tab close mid-write) can't drop entries.
let writeQueue = Promise.resolve();
function mutate(area, key, fn) {
  const run = writeQueue.then(async () => {
    const obj = (await chrome.storage[area].get(key))[key] || {};
    await chrome.storage[area].set({ [key]: fn(obj) || obj }); // fn may edit in place or return a new object
  });
  writeQueue = run.catch(() => {});
  return run;
}
const mutateForced = (fn) => mutate('session', 'forced', fn);
async function getSiteStatus() {
  const { siteStatus } = await chrome.storage.session.get('siteStatus');
  return siteStatus || {};
}

// ---------- offscreen ----------
let creating = null;
async function ensureOffscreen() {
  if (creating) return creating;
  // An extension has at most one offscreen document, so any one is ours (the smoke
  // harness creates it with a test-only query string, which an exact URL match would miss).
  const contexts = await chrome.runtime.getContexts({ contextTypes: ['OFFSCREEN_DOCUMENT'] });
  if (contexts.length) return;
  if (!creating) {
    creating = chrome.offscreen
      .createDocument({
        url: OFFSCREEN_URL,
        reasons: ['USER_MEDIA'],
        justification: 'Play a captured tab’s audio on the output device the user picked.',
      })
      .finally(() => {
        creating = null;
      });
  }
  await creating;
}

async function offscreen(type, payload = {}) {
  await ensureOffscreen();
  const res = await chrome.runtime.sendMessage({ target: 'offscreen', type, ...payload });
  if (!res || !res.ok) {
    const err = new Error((res && res.error) || 'Offscreen engine did not respond');
    err.code = (res && res.code) || 'error';
    throw err;
  }
  return res;
}

// ---------- capture mode ----------
async function startForce(tabId, label, percent = DEFAULT_PERCENT) {
  // A tab can only be captured once: release any existing session first.
  try {
    const contexts = await chrome.runtime.getContexts({ contextTypes: ['OFFSCREEN_DOCUMENT'] });
    if (contexts.length) await offscreen('stop', { tabId });
  } catch (_) {}
  const streamId = await chrome.tabCapture.getMediaStreamId({ targetTabId: tabId });
  await offscreen('start', { tabId, streamId, label, percent: clampPercent(percent) });
  await mutateForced((f) => {
    f[tabId] = { label: label || '', percent: clampPercent(percent) };
  });
  await updateBadge(tabId);
}

async function stopForce(tabId) {
  await mutateForced((f) => {
    delete f[tabId];
  });
  try {
    const contexts = await chrome.runtime.getContexts({ contextTypes: ['OFFSCREEN_DOCUMENT'] });
    if (contexts.length) await offscreen('stop', { tabId });
  } catch (_) {}
  await updateBadge(tabId);
}

async function setForceDevice(tabId, label) {
  await offscreen('setDevice', { tabId, label });
  await mutateForced((f) => {
    if (f[tabId]) f[tabId].label = label || '';
  });
}

async function setVolume(tabId, percent) {
  const forced = await getForced();
  const p = clampPercent(percent);
  if (!forced[tabId]) {
    // Volume needs the capture pipeline; start it on the tab's saved device.
    const tab = await chrome.tabs.get(tabId);
    const rule = getRule(await getRules(), hostFromUrl(tab.url));
    await startForce(tabId, rule ? rule.label : '', p);
    return;
  }
  await offscreen('setVolume', { tabId, percent: p });
  await mutateForced((f) => {
    if (f[tabId]) f[tabId].percent = p;
  });
}

// ---------- site mode ----------
async function setSiteDevice(tabId, label) {
  const tab = await chrome.tabs.get(tabId);
  const host = hostFromUrl(tab.url);
  if (!host) throw Object.assign(new Error('This page can’t be routed'), { code: 'unroutable' });
  await mutate('local', 'siteRules', (r) => setRule(r, host, label));
  return applyInTab(tabId);
}

async function applyInTab(tabId) {
  try {
    return await chrome.tabs.sendMessage(tabId, { target: 'content', type: 'apply' }, { frameId: 0 });
  } catch (_) {
    // Tab was open before the extension was installed/reloaded: no content script yet.
    return { status: 'reload-needed' };
  }
}

async function requestSitePermission(tabId) {
  try {
    return await chrome.tabs.sendMessage(tabId, { target: 'content', type: 'requestPermission' }, { frameId: 0 });
  } catch (_) {
    return { status: 'reload-needed' };
  }
}

// A tab's status only counts while it is still on the site that reported it
// (sites without a rule never report, so a stale status would otherwise linger).
async function currentStatus(tabId, tab) {
  const status = (await getSiteStatus())[tabId];
  if (!status) return null;
  tab = tab || (await chrome.tabs.get(tabId));
  return status.host === hostFromUrl(tab.url) ? status : null;
}

// ---------- badge ----------
// Badge text and colour follow the popup's pill: CAP = accent (Captured),
// ON = green (Remembered), ! = warning (Needs permission / Not connected).
const BADGE = {
  CAP: { color: '#0a84ff', text: '#ffffff' },
  ON: { color: '#1a7530', text: '#ffffff' },
  '!': { color: '#ff9f0a', text: '#000000' },
};
async function updateBadge(tabId) {
  try {
    const forced = await getForced();
    const status = await currentStatus(tabId);
    let text = '';
    if (forced[tabId]) text = 'CAP';
    else if (status && (status.status === 'needs-permission' || status.status === 'not-found')) text = '!';
    else if (status && status.status === 'ok') text = 'ON';
    await chrome.action.setBadgeText({ tabId, text });
    if (text) {
      await chrome.action.setBadgeBackgroundColor({ tabId, color: BADGE[text].color });
      await chrome.action.setBadgeTextColor({ tabId, color: BADGE[text].text });
    }
  } catch (_) {
    /* tab gone */
  }
}

async function flashBadge(tabId, text) {
  try {
    await chrome.action.setBadgeText({ tabId, text });
    setTimeout(() => updateBadge(tabId), 1500);
  } catch (_) {}
}

// ---------- live mixer state (popup port "mixer") ----------
// The popup connects, says { type: 'hello', tabId }, and then gets
// { type: 'mixer', activeTabId, rows, devices } now and after every relevant change.
async function getMixerState(activeTabId) {
  const [tabs, rules, forced, siteStatus, devices, stored] = await Promise.all([
    chrome.tabs.query({}),
    getRules(),
    getForced(),
    getSiteStatus(),
    getCachedDevices(),
    chrome.storage.session.get(['recent', 'allRouted']),
  ]);
  const recent = stored.recent || {};
  const now = Date.now();
  const rows = buildRows({ activeTabId, tabs, forced, rules, siteStatus, recent, devices, now });
  // Rows listed only because they were heard recently drop off when their minute is up.
  const expiries = rows
    .filter((r) => !r.isActive && !r.audible && r.mode !== 'captured' && recent[r.tabId])
    .map((r) => recent[r.tabId] + RECENT_MS - now);
  return { state: { activeTabId, rows, devices, allRouted: !!stored.allRouted }, nextExpiry: expiries.length ? Math.max(0, Math.min(...expiries)) : null };
}

// port -> { tabId (undefined until the popup says hello), seq, posted }
const mixerPorts = new Map();
let expiryTimer = null;
async function pushMixer(port) {
  const p = mixerPorts.get(port);
  if (!p || p.tabId === undefined) return;
  const seq = ++p.seq;
  try {
    const { state, nextExpiry } = await getMixerState(p.tabId);
    if (mixerPorts.get(port) !== p || seq < p.posted) return; // closed, or a newer push already went out
    p.posted = seq;
    port.postMessage({ type: 'mixer', ...state });
    if (nextExpiry !== null) {
      clearTimeout(expiryTimer);
      expiryTimer = setTimeout(schedulePush, nextExpiry + 50);
    }
  } catch (_) {
    /* port closed mid-read */
  }
}
// Bursts of changes (several storage writes per user action) collapse into one push,
// sent at most 100 ms after the first change (a steady stream can't postpone it).
let pushTimer = null;
function schedulePush() {
  if ((!mixerPorts.size && !bridge.connected()) || pushTimer) return;
  pushTimer = setTimeout(() => {
    pushTimer = null;
    mixerPorts.forEach((_, port) => pushMixer(port));
    bridge.push();
  }, 100);
}

chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== 'mixer') return;
  mixerPorts.set(port, { tabId: undefined, seq: 0, posted: 0 });
  port.onMessage.addListener((m) => {
    const p = mixerPorts.get(port);
    if (p && m && m.type === 'hello') {
      p.tabId = Number.isInteger(m.tabId) ? m.tabId : null;
      pushMixer(port);
    }
  });
  port.onDisconnect.addListener(() => mixerPorts.delete(port));
});

chrome.tabs.onUpdated.addListener((tabId, info) => {
  // Remember when each tab was last heard, so it stays in the mixer for a minute after it goes quiet.
  if ('audible' in info) mutate('session', 'recent', (r) => void (r[tabId] = Date.now()));
  if ('audible' in info || 'title' in info || 'url' in info) schedulePush();
});
chrome.storage.onChanged.addListener((changes) => {
  if (['siteRules', 'forced', 'siteStatus', 'devices', 'recent', 'allRouted'].some((k) => k in changes)) schedulePush();
});

// Capture actions for one tab run one at a time: a second start while the first
// is still opening the stream would fail with "active stream" and drop the change.
const tabQueues = new Map();
function serial(tabId, fn) {
  const run = (tabQueues.get(tabId) || Promise.resolve()).then(fn);
  const tail = run.catch(() => {});
  tabQueues.set(tabId, tail);
  tail.then(() => tabQueues.get(tabId) === tail && tabQueues.delete(tabId));
  return run;
}

// ---------- messages ----------
const handlers = {
  setSiteDevice: (m) => setSiteDevice(m.tabId, m.label),
  requestSitePermission: (m) => requestSitePermission(m.tabId),
  startForce: (m) => serial(m.tabId, () => startForce(m.tabId, m.label, m.percent)),
  stopForce: (m) => serial(m.tabId, () => stopForce(m.tabId)),
  setForceDevice: (m) => serial(m.tabId, () => setForceDevice(m.tabId, m.label)),
  setVolume: (m) => serial(m.tabId, () => setVolume(m.tabId, m.percent)),
  // Save a site's device without needing a tab (settings page inline edit and undo).
  setRule: async (m) => {
    const host = typeof m.host === 'string' ? normalizeHost(m.host) : '';
    if (!/^[a-z0-9.\-[\]:]+$/.test(host)) throw new Error('Not a host name');
    if (typeof m.label !== 'string' || m.label.length > 200) throw new Error('Not a device name');
    await mutate('local', 'siteRules', (r) => setRule(r, host, m.label));
  },
  deleteRule: async (m) => {
    await mutate('local', 'siteRules', (r) => setRule(r, m.host, ''));
  },
};

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.target === 'offscreen' || msg.target === 'content') return;

  if (msg.type === 'siteStatus' && sender.tab) {
    const tabId = sender.tab.id;
    mutate('session', 'siteStatus', (all) => {
      // The page's MAIN world can post anything through the content script: keep only strings.
      const str = (v, n) => (typeof v === 'string' ? v.slice(0, n) : '');
      all[tabId] = { status: str(msg.status, 40) || 'error', label: str(msg.label, 200), host: str(msg.host, 300), at: Date.now() };
    }).then(() => updateBadge(tabId));
    return;
  }
  if (msg.type === 'cacheDevices' && Array.isArray(msg.devices)) {
    chrome.storage.local.set({ devices: msg.devices, devicesUpdatedAt: Date.now() });
    return;
  }
  if (msg.type === 'captureEnded') {
    stopForce(msg.tabId);
    return;
  }

  const fn = handlers[msg.type];
  if (!fn) return;
  Promise.resolve()
    .then(() => fn(msg))
    .then(
      (result) => sendResponse({ ok: true, result }),
      (e) => sendResponse({ ok: false, code: e.code || e.name || 'error', error: String(e.message || e) })
    );
  return true;
});

// ---------- Mac app bridge (native messaging) ----------
async function requireCaptured(tabId) {
  if (!(await getForced())[tabId]) {
    throw Object.assign(new Error('Capture this tab in Chrome first (click the extension or press ⌥⇧R)'), { code: 'not-captured' });
  }
}
const bridge = createBridge({
  connectNative: (name) => chrome.runtime.connectNative(name),
  lastError: () => chrome.runtime.lastError,
  hello: { version: chrome.runtime.getManifest().version, extensionId: chrome.runtime.id },
  setInterval: (f, ms) => setInterval(f, ms),
  clearInterval: (t) => clearInterval(t),
  async getState() {
    const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    return (await getMixerState(tab ? tab.id : null)).state;
  },
  async getLevels() {
    if (!Object.keys(await getForced()).length) return {};
    const res = await chrome.runtime.sendMessage({ target: 'offscreen', type: 'levels' });
    return (res && res.ok && res.levels) || {};
  },
  handlers: {
    setSiteDevice: async (m) => {
      const r = (await setSiteDevice(m.tabId, m.label)) || {};
      return { status: r.status || 'unknown', label: r.label ?? m.label };
    },
    setForceDevice: (m) => serial(m.tabId, async () => { await requireCaptured(m.tabId); await setForceDevice(m.tabId, m.label); }),
    setVolume: (m) => serial(m.tabId, async () => { await requireCaptured(m.tabId); await setVolume(m.tabId, m.percent); }),
    activateTab: async (m) => {
      const tab = await chrome.tabs.update(m.tabId, { active: true });
      await chrome.windows.update(tab.windowId, { focused: true });
    },
    allRouted: (m) => chrome.storage.session.set({ allRouted: m.on }),
  },
});
self.__oarBridge = bridge; // inspected by the smoke test
bridge.connect();
// The active tab decides which row is "this tab" in the Mac app's list.
chrome.tabs.onActivated.addListener(() => schedulePush());
chrome.windows.onFocusChanged.addListener(() => schedulePush());

// ---------- keyboard shortcuts ----------
chrome.commands.onCommand.addListener(async (command, tab) => {
  if (!tab || tab.id === undefined) {
    [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  }
  if (!tab) return;
  const tabId = tab.id;
  // Read state inside the queue so a quick second press sees the first one's result.
  await serial(tabId, async () => {
    const host = hostFromUrl(tab.url);
    const rule = host ? getRule(await getRules(), host) : null;
    const forced = (await getForced())[tabId];
    try {
      if (command === 'force-route') {
        if (forced) await stopForce(tabId);
        else await startForce(tabId, rule ? rule.label : '');
      } else if (command === 'cycle-device') {
        const choices = await getCachedDevices();
        const current = forced ? forced.label : rule ? rule.label : '';
        const next = nextLabel(choices, current);
        if (forced) await setForceDevice(tabId, next);
        else if (host) await setSiteDevice(tabId, next);
        await chrome.action.setTitle({ tabId, title: `Open Audio Router → ${displayName(next)}` });
        await flashBadge(tabId, next ? next.slice(0, 4) : 'DEF');
      }
    } catch (e) {
      console.warn('[open-audio-router]', command, e);
      await flashBadge(tabId, 'ERR');
    }
  });
});

// ---------- lifecycle ----------
chrome.tabs.onRemoved.addListener(async (tabId) => {
  schedulePush();
  const forced = await getForced();
  if (forced[tabId]) await stopForce(tabId);
  await mutate('session', 'siteStatus', (all) => {
    delete all[tabId];
  });
  await mutate('session', 'recent', (r) => {
    delete r[tabId];
  });
});

chrome.runtime.onInstalled.addListener(async ({ reason }) => {
  if (reason === 'install') {
    await chrome.tabs.create({ url: chrome.runtime.getURL('src/setup/setup.html') });
  }
});

// After a browser restart the offscreen engine is gone, so stale capture
// entries are dropped (Chrome requires a fresh click/shortcut to capture again).
chrome.runtime.onStartup.addListener(() => chrome.storage.session.set({ forced: {} }));
