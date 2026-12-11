import { listChoices, labelsHidden, displayName } from '../lib/devices.js';
import { clampPercent, DEFAULT_PERCENT } from '../lib/volume.js';

const $ = (id) => document.getElementById(id);
const els = {
  host: $('host'),
  banner: $('setup-banner'),
  device: $('device'),
  volume: $('volume'),
  volumeOut: $('volume-out'),
  volumeHint: $('volume-hint'),
  status: $('status'),
  allow: $('allow-site'),
  stop: $('stop-capture'),
  capturedSection: $('captured-section'),
  captured: $('captured'),
};

let tabId = null;
let state = null;

function send(type, payload = {}) {
  return chrome.runtime.sendMessage({ type, ...payload }).then((res) => {
    if (!res) throw new Error('No response from extension');
    if (!res.ok) throw Object.assign(new Error(res.error), { code: res.code });
    return res.result;
  });
}

function mode() {
  return document.querySelector('input[name="mode"]:checked').value;
}
function setMode(m) {
  document.querySelector(`input[name="mode"][value="${m}"]`).checked = true;
}

function showStatus(text, kind = '') {
  els.status.textContent = text || '';
  els.status.className = `status ${kind}`;
}

const STATUS_TEXT = {
  ok: (label) => [`Site mode: playing on ${displayName(label)}.`, 'ok'],
  default: () => ['Site mode: using the system default output.', ''],
  'needs-permission': () => [
    'Chrome only lets a site switch speakers after you give it microphone permission. Click “Allow on this site”, then Allow in Chrome’s prompt. This extension never records; you can revoke it in site settings. Or use “Capture this tab”, which needs no permission.',
    'warn',
  ],
  'not-found': (label) => [`${displayName(label)} isn’t connected right now.`, 'warn'],
  'reload-needed': () => ['Reload this page once so the extension can reach it.', 'warn'],
  superseded: () => ['', ''], // a newer choice is already on its way
  error: (_l, detail) => [`Something went wrong${detail ? ` (${detail})` : ''}.`, 'warn'],
};

function renderSiteStatus(r) {
  if (!r) return showStatus('');
  const f = STATUS_TEXT[r.status] || STATUS_TEXT.error;
  const [text, kind] = f(r.label ?? els.device.value, r.detail);
  showStatus(text, kind);
  els.allow.hidden = r.status !== 'needs-permission';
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

async function loadDevices() {
  let outs = [];
  try {
    outs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audiooutput');
  } catch (_) {}
  let choices = listChoices(outs);
  if (choices.length) {
    chrome.storage.local.set({ devices: choices, devicesUpdatedAt: Date.now() });
  } else {
    const { devices } = await chrome.storage.local.get('devices');
    choices = devices || [];
  }
  els.banner.hidden = !(labelsHidden(outs) && choices.length === 0);
  return choices;
}

function fillDevices(choices, selected) {
  els.device.replaceChildren();
  const opts = [{ label: '' }, ...choices];
  if (selected && !choices.some((c) => c.label === selected)) opts.push({ label: selected, missing: true });
  for (const c of opts) {
    const o = document.createElement('option');
    o.value = c.label;
    o.textContent = c.missing ? `${c.label} (not connected)` : displayName(c.label);
    els.device.append(o);
  }
  els.device.value = selected || '';
}

function renderCaptured() {
  const list = state.forcedTabs || [];
  els.capturedSection.hidden = list.length === 0;
  els.captured.replaceChildren();
  for (const t of list) {
    const li = document.createElement('li');
    const span = document.createElement('span');
    span.textContent = `${t.title || 'Tab'} → ${displayName(t.label)} · ${t.percent}%`;
    span.title = span.textContent;
    const b = document.createElement('button');
    b.textContent = 'Stop';
    b.addEventListener('click', () => run(() => send('stopForce', { tabId: t.tabId })));
    li.append(span, b);
    els.captured.append(li);
  }
}

// Status returned by our own setSiteDevice call. It is fresher than the stored
// one, which the page reports separately and may land after getTabState reads it.
let lastSite = null;

async function refresh() {
  state = await send('getTabState', { tabId });
  if (lastSite) state.siteStatus = lastSite;
  lastSite = null;
  const choices = await loadDevices();
  const forced = state.forced;
  const selected = forced ? forced.label : state.rule ? state.rule.label : '';
  fillDevices(choices, selected);
  setMode(forced ? 'capture' : 'site');
  const percent = forced ? forced.percent : DEFAULT_PERCENT;
  els.volume.value = percent;
  els.volumeOut.textContent = `${percent}%`;
  els.volumeHint.hidden = !!forced;
  els.stop.hidden = !forced;

  if (!state.host) {
    els.host.textContent = 'This page can’t be routed (Chrome blocks extensions here).';
    document.querySelectorAll('#routing select, #routing input, #routing button').forEach((e) => (e.disabled = true));
    showStatus('');
  } else {
    els.host.textContent = state.host;
    if (forced) showStatus(`Capturing this tab → ${displayName(forced.label)}.`, 'ok');
    else renderSiteStatus(state.siteStatus || (state.rule ? null : { status: 'default' }));
  }
  renderCaptured();
}

async function run(fn) {
  try {
    await fn();
  } catch (e) {
    showStatus(explainError(e), 'warn');
    return;
  }
  await refresh();
}

els.device.addEventListener('change', () =>
  run(async () => {
    const label = els.device.value;
    if (mode() === 'capture') {
      if (state.forced) await send('setForceDevice', { tabId, label });
      else await send('startForce', { tabId, label, percent: clampPercent(els.volume.value) });
    } else {
      lastSite = await send('setSiteDevice', { tabId, label });
    }
  })
);

document.querySelectorAll('input[name="mode"]').forEach((r) =>
  r.addEventListener('change', () =>
    run(async () => {
      const label = els.device.value;
      if (mode() === 'capture') {
        await send('startForce', { tabId, label, percent: clampPercent(els.volume.value) });
      } else {
        await send('stopForce', { tabId });
        lastSite = await send('setSiteDevice', { tabId, label });
      }
    })
  )
);

let volTimer = null;
els.volume.addEventListener('input', () => {
  els.volumeOut.textContent = `${els.volume.value}%`;
  clearTimeout(volTimer);
  volTimer = setTimeout(() => run(() => send('setVolume', { tabId, percent: clampPercent(els.volume.value) })), 120);
});

els.allow.addEventListener('click', async () => {
  showStatus('Look for Chrome’s permission prompt next to the address bar…');
  try {
    const r = await send('requestSitePermission', { tabId });
    renderSiteStatus(r);
  } catch (e) {
    showStatus(explainError(e), 'warn');
  }
});

els.stop.addEventListener('click', () => run(() => send('stopForce', { tabId })));
$('open-setup').addEventListener('click', () => chrome.tabs.create({ url: chrome.runtime.getURL('src/setup/setup.html') }));
$('open-options').addEventListener('click', () => chrome.runtime.openOptionsPage());

(async () => {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  tabId = tab ? tab.id : null;
  if (tabId === null) return showStatus('No active tab.', 'warn');
  await refresh().catch((e) => showStatus(explainError(e), 'warn'));
})();
