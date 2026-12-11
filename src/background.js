// Service worker: owns state, talks to the offscreen engine (capture mode) and
// to content scripts (site mode), and handles keyboard shortcuts.
import { hostFromUrl, getRule, setRule } from './lib/rules.js';
import { nextLabel, displayName } from './lib/devices.js';
import { clampPercent, DEFAULT_PERCENT } from './lib/volume.js';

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
async function saveForced(forced) {
  await chrome.storage.session.set({ forced });
}
async function getSiteStatus() {
  const { siteStatus } = await chrome.storage.session.get('siteStatus');
  return siteStatus || {};
}

// ---------- offscreen ----------
let creating = null;
async function ensureOffscreen() {
  const contexts = await chrome.runtime.getContexts({
    contextTypes: ['OFFSCREEN_DOCUMENT'],
    documentUrls: [chrome.runtime.getURL(OFFSCREEN_URL)],
  });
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
  const forced = await getForced();
  forced[tabId] = { label: label || '', percent: clampPercent(percent) };
  await saveForced(forced);
  await updateBadge(tabId);
}

async function stopForce(tabId) {
  const forced = await getForced();
  if (forced[tabId]) {
    delete forced[tabId];
    await saveForced(forced);
  }
  try {
    const contexts = await chrome.runtime.getContexts({ contextTypes: ['OFFSCREEN_DOCUMENT'] });
    if (contexts.length) await offscreen('stop', { tabId });
  } catch (_) {}
  await updateBadge(tabId);
}

async function setForceDevice(tabId, label) {
  await offscreen('setDevice', { tabId, label });
  const forced = await getForced();
  if (forced[tabId]) forced[tabId].label = label || '';
  await saveForced(forced);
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
  forced[tabId].percent = p;
  await saveForced(forced);
}

// ---------- site mode ----------
async function setSiteDevice(tabId, label) {
  const tab = await chrome.tabs.get(tabId);
  const host = hostFromUrl(tab.url);
  if (!host) throw Object.assign(new Error('This page can’t be routed'), { code: 'unroutable' });
  await chrome.storage.local.set({ siteRules: setRule(await getRules(), host, label) });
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

// ---------- badge ----------
async function updateBadge(tabId) {
  try {
    const forced = await getForced();
    const status = (await getSiteStatus())[tabId];
    let text = '';
    let color = '#1a7f37';
    if (forced[tabId]) text = 'CAP';
    else if (status && (status.status === 'needs-permission' || status.status === 'not-found')) {
      text = '!';
      color = '#b35900';
    } else if (status && status.status === 'ok') text = 'ON';
    await chrome.action.setBadgeText({ tabId, text });
    if (text) await chrome.action.setBadgeBackgroundColor({ tabId, color });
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

// ---------- state for the popup ----------
async function getTabState(tabId) {
  const tab = await chrome.tabs.get(tabId);
  const host = hostFromUrl(tab.url);
  const rules = await getRules();
  const forced = await getForced();
  const status = (await getSiteStatus())[tabId] || null;
  const forcedTabs = [];
  for (const [id, f] of Object.entries(forced)) {
    try {
      const t = await chrome.tabs.get(Number(id));
      forcedTabs.push({ tabId: Number(id), title: t.title, label: f.label, percent: f.percent });
    } catch (_) {}
  }
  return {
    tabId,
    host,
    rule: host ? getRule(rules, host) : null,
    forced: forced[tabId] || null,
    siteStatus: status,
    forcedTabs,
  };
}

// ---------- messages ----------
const handlers = {
  getTabState: (m) => getTabState(m.tabId),
  setSiteDevice: (m) => setSiteDevice(m.tabId, m.label),
  requestSitePermission: (m) => requestSitePermission(m.tabId),
  startForce: (m) => startForce(m.tabId, m.label, m.percent),
  stopForce: (m) => stopForce(m.tabId),
  setForceDevice: (m) => setForceDevice(m.tabId, m.label),
  setVolume: (m) => setVolume(m.tabId, m.percent),
  deleteRule: async (m) => {
    await chrome.storage.local.set({ siteRules: setRule(await getRules(), m.host, '') });
  },
};

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.target === 'offscreen' || msg.target === 'content') return;

  if (msg.type === 'siteStatus' && sender.tab) {
    const tabId = sender.tab.id;
    getSiteStatus().then(async (all) => {
      all[tabId] = { status: msg.status, label: msg.label, host: msg.host, at: Date.now() };
      await chrome.storage.session.set({ siteStatus: all });
      await updateBadge(tabId);
    });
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

// ---------- keyboard shortcuts ----------
chrome.commands.onCommand.addListener(async (command, tab) => {
  if (!tab || tab.id === undefined) {
    [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  }
  if (!tab) return;
  const tabId = tab.id;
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

// ---------- lifecycle ----------
chrome.tabs.onRemoved.addListener(async (tabId) => {
  const forced = await getForced();
  if (forced[tabId]) await stopForce(tabId);
  const all = await getSiteStatus();
  if (all[tabId]) {
    delete all[tabId];
    await chrome.storage.session.set({ siteStatus: all });
  }
});

chrome.runtime.onInstalled.addListener(async ({ reason }) => {
  if (reason === 'install') {
    await chrome.tabs.create({ url: chrome.runtime.getURL('src/setup/setup.html') });
  }
});

// After a browser restart the offscreen engine is gone, so stale capture
// entries are dropped (Chrome requires a fresh click/shortcut to capture again).
chrome.runtime.onStartup.addListener(() => saveForced({}));
