import { listChoices, labelsHidden, findDevice, displayName } from '../lib/devices.js';
import { listRules } from '../lib/rules.js';

const $ = (id) => document.getElementById(id);
let current = [];

async function loadDevices() {
  let outs = [];
  try {
    outs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audiooutput');
  } catch (_) {}
  current = listChoices(outs);
  if (current.length) chrome.storage.local.set({ devices: current, devicesUpdatedAt: Date.now() });
  $('setup-banner').hidden = !labelsHidden(outs);
  const ul = $('devices');
  ul.replaceChildren();
  for (const d of current) {
    const li = document.createElement('li');
    li.textContent = d.label;
    ul.append(li);
  }
  $('devices-empty').hidden = current.length > 0 || labelsHidden(outs);
}

async function loadRules() {
  const { siteRules } = await chrome.storage.local.get('siteRules');
  const rows = listRules(siteRules);
  const tbody = $('rules');
  tbody.replaceChildren();
  for (const r of rows) {
    const tr = document.createElement('tr');
    const site = document.createElement('td');
    site.textContent = r.host;
    const dev = document.createElement('td');
    dev.textContent = displayName(r.label) + (current.length && !findDevice(current, r.label) ? ' (not connected)' : '');
    const act = document.createElement('td');
    const b = document.createElement('button');
    b.textContent = 'Forget';
    b.dataset.host = r.host;
    b.addEventListener('click', async () => {
      await chrome.runtime.sendMessage({ type: 'deleteRule', host: r.host });
      await loadRules();
    });
    act.append(b);
    tr.append(site, dev, act);
    tbody.append(tr);
  }
  $('rules-empty').hidden = rows.length > 0;
}

$('refresh').addEventListener('click', async () => {
  await loadDevices();
  await loadRules();
});
$('open-setup').addEventListener('click', () => chrome.tabs.create({ url: chrome.runtime.getURL('src/setup/setup.html') }));
$('shortcuts').addEventListener('click', () => chrome.tabs.create({ url: 'chrome://extensions/shortcuts' }));
navigator.mediaDevices?.addEventListener?.('devicechange', async () => {
  await loadDevices();
  await loadRules(); // refresh "(not connected)" marks
});
chrome.storage.onChanged.addListener((c, area) => {
  if (area === 'local' && c.siteRules) loadRules();
});

(async () => {
  await loadDevices();
  await loadRules();
})();
