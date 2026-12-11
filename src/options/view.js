// Settings view (System Settings style): sidebar + four panes. Pure: no extension
// APIs; options.js (controller) builds the state and supplies the handlers.
//
// state = {
//   pane: 'devices' | 'sites' | 'shortcuts' | 'about',
//   devices: [{ label }], labelsHidden: bool, testing: label | null (tone playing),
//   rules: [{ host, label }] (sorted), query: string,
//   toast: { text, undo: bool } | null,
//   shortcuts: [{ name, description, keys: [] }],
//   version: '0.2.0', repoUrl: 'https://…',
// }
// handlers: onTest(label), onSetup(), onSearch(q), onRuleDevice(host, label),
//   onForget(host), onUndo(), onChangeShortcuts()
import { icon } from '../ui/icons.js';
import { displayName, findDevice } from '../lib/devices.js';

export const PANES = [
  { id: 'devices', label: 'Devices', icon: 'speaker', tone: 'accent' },
  { id: 'sites', label: 'Saved Sites', icon: 'sites', tone: 'ok' },
  { id: 'shortcuts', label: 'Shortcuts', icon: 'keyboard', tone: 'gray' },
  { id: 'about', label: 'About', icon: 'info', tone: 'gray' },
];

function h(tag, props = {}, ...children) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k === 'class') e.className = v;
    else if (k === 'text') e.textContent = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k in e && typeof v !== 'string') e[k] = v;
    else e.setAttribute(k, v);
  }
  e.append(...children.filter(Boolean));
  return e;
}

// Keyed list update: reuses each item's DOM so focus survives re-renders.
function keyed(list, cache, items, key, create, update) {
  const seen = new Set();
  items.forEach((item, i) => {
    const k = key(item);
    let r = cache.get(k);
    if (!r) cache.set(k, (r = create(item)));
    seen.add(k);
    update(r, item);
    if (list.children[i] !== r.el) list.insertBefore(r.el, list.children[i] || null);
  });
  for (const [k, r] of cache) {
    if (!seen.has(k)) {
      r.el.remove();
      cache.delete(k);
    }
  }
}

function deviceIcon(label) {
  return icon(/airpods|headphone|headset|buds|beats/i.test(label) ? 'headphones' : 'speaker');
}

function fillSelect(select, devices, label) {
  const opts = [{ value: '', text: displayName('') }, ...devices.map((d) => ({ value: d.label, text: d.label }))];
  if (label && devices.length && !findDevice(devices, label)) opts.push({ value: label, text: `${label} (not connected)` });
  else if (label && !devices.some((d) => d.label === label)) opts.push({ value: label, text: label });
  const sig = JSON.stringify(opts);
  if (select.dataset.sig !== sig) {
    select.replaceChildren(...opts.map((o) => h('option', { value: o.value, text: o.text })));
    select.dataset.sig = sig;
  }
  if (select.value !== label) select.value = label;
}

function paneHead(title, sub) {
  return h('header', { class: 'pane-head' }, h('h2', { text: title }), sub && h('p', { class: 'muted', text: sub }));
}

// ---------- build ----------
function build(root, handlers) {
  const call = (name, ...a) => handlers[name] && handlers[name](...a);
  const ui = { call, devRows: new Map(), siteRows: new Map(), keyRows: new Map(), nav: {}, panes: {} };
  root.classList.add('settings');

  const nav = h('nav', { class: 'nav', 'aria-label': 'Settings sections' });
  for (const p of PANES) {
    const a = h('a', { href: `#${p.id}`, class: 'nav-item' }, h('span', { class: 'nav-icon', 'data-tone': p.tone }, icon(p.icon)), h('span', { text: p.label }));
    ui.nav[p.id] = a;
    nav.append(a);
  }
  const sidebar = h('aside', { class: 'sidebar' }, h('h1', { class: 'app-name', text: 'Open Audio Router' }), nav);

  // Devices
  ui.setupBtn = h('button', { class: 'btn', text: 'Run setup', onclick: () => call('onSetup') });
  ui.banner = h('div', { class: 'banner', hidden: true }, icon('warning'), h('span', { class: 'banner-text', text: 'Device names are hidden until you allow it once.' }), ui.setupBtn);
  ui.devList = h('ul', { class: 'group', id: 'device-list', 'aria-label': 'Output devices' });
  ui.devEmpty = h('div', { class: 'card', hidden: true }, h('div', { class: 'empty' }, icon('speaker'), h('span', { text: 'No output devices found.' })));
  ui.panes.devices = h('section', { class: 'pane', id: 'pane-devices', 'data-clip-check': '' },
    paneHead('Devices', 'Press Test to play a short tone, so you can tell your speakers and headsets apart.'),
    ui.banner, ui.devList, ui.devEmpty);

  // Saved sites
  ui.search = h('input', { class: 'field', type: 'search', id: 'site-search', placeholder: 'Search sites', 'aria-label': 'Search saved sites', autocomplete: 'off' });
  ui.search.addEventListener('input', () => call('onSearch', ui.search.value));
  ui.siteList = h('ul', { class: 'group', id: 'rules', 'aria-label': 'Saved sites' });
  ui.siteEmpty = h('div', { class: 'card', id: 'rules-empty', hidden: true }, h('div', { class: 'empty' }, icon('sites'), h('span', { class: 'empty-text' })));
  ui.panes.sites = h('section', { class: 'pane', id: 'pane-sites', 'data-clip-check': '' },
    paneHead('Saved Sites', 'Sites set to “Remember for this site” play on their device on every visit.'),
    h('label', { class: 'search' }, ui.search), ui.siteList, ui.siteEmpty);

  // Shortcuts
  ui.keyList = h('ul', { class: 'group', id: 'shortcut-list', 'aria-label': 'Keyboard shortcuts' });
  ui.panes.shortcuts = h('section', { class: 'pane', id: 'pane-shortcuts', 'data-clip-check': '' },
    paneHead('Shortcuts', 'They work on the current tab, even when the popup is closed.'),
    ui.keyList,
    h('div', { class: 'pane-actions' }, h('button', { class: 'btn', id: 'change-shortcuts', text: 'Change in Chrome', onclick: () => call('onChangeShortcuts') })));

  // About
  ui.version = h('span', { id: 'version' });
  ui.repo = h('a', { id: 'repo', target: '_blank', rel: 'noopener' });
  ui.panes.about = h('section', { class: 'pane', id: 'pane-about', 'data-clip-check': '' },
    paneHead('About'),
    h('ul', { class: 'group' },
      h('li', { class: 'row' }, h('span', { class: 'row-main', text: 'Version' }), ui.version),
      h('li', { class: 'row' }, h('span', { class: 'row-main', text: 'Source code' }), ui.repo),
      h('li', { class: 'row' }, h('span', { class: 'row-main', text: 'License' }), h('span', { class: 'muted', text: 'MIT' }))),
    h('h3', { class: 'section-title', text: 'Privacy' }),
    h('div', { class: 'card privacy' },
      h('p', { text: 'Nothing leaves your browser: settings stay in Chrome’s local storage.' }),
      h('p', { text: 'No analytics, no accounts, no network requests.' }),
      h('p', { text: 'The microphone permission is only used to read device names and to let sites switch speakers. Nothing is recorded.' })));

  ui.toastText = h('span', { class: 'toast-text truncate' });
  ui.undo = h('button', { class: 'btn', id: 'undo', text: 'Undo', onclick: () => call('onUndo') });
  ui.toast = h('div', { class: 'toast', role: 'status', hidden: true }, ui.toastText, ui.undo);

  const content = h('main', { class: 'content' }, ...Object.values(ui.panes), ui.toast);
  root.replaceChildren(sidebar, content);
  return ui;
}

// ---------- update ----------
function updateDevices(ui, state) {
  ui.banner.hidden = !state.labelsHidden;
  const devices = state.labelsHidden ? [] : [{ label: '' }, ...(state.devices || [])];
  keyed(ui.devList, ui.devRows, devices, (d) => d.label,
    (d) => {
      const r = { label: d.label };
      r.name = h('span', { class: 'row-main truncate' });
      r.test = h('button', { class: 'btn test-btn', onclick: () => ui.call('onTest', r.label) });
      r.el = h('li', { class: 'row' }, deviceIcon(d.label), r.name, r.test);
      return r;
    },
    (r, d) => {
      const playing = state.testing === d.label;
      r.name.textContent = displayName(d.label);
      r.test.dataset.state = playing ? 'playing' : 'idle';
      r.test.textContent = playing ? 'Playing…' : 'Test';
      r.test.setAttribute('aria-label', `Play a test tone on ${displayName(d.label)}`);
    });
  ui.devList.hidden = devices.length === 0;
  ui.devEmpty.hidden = devices.length > 0 || state.labelsHidden;
}

function updateSites(ui, state) {
  const q = (state.query || '').trim().toLowerCase();
  if (ui.search.value !== (state.query || '')) ui.search.value = state.query || '';
  const all = state.rules || [];
  const shown = q ? all.filter((r) => r.host.includes(q) || (r.label || '').toLowerCase().includes(q)) : all;
  keyed(ui.siteList, ui.siteRows, shown, (r) => r.host,
    (rule) => {
      const r = { host: rule.host };
      r.name = h('span', { class: 'row-main truncate site-host' });
      r.select = h('select', { onchange: () => ui.call('onRuleDevice', r.host, r.select.value) });
      r.forget = h('button', { class: 'btn', text: 'Forget', onclick: () => ui.call('onForget', r.host) });
      r.el = h('li', { class: 'row' }, icon('sites'), r.name, h('span', { class: 'select site-select' }, r.select), r.forget);
      return r;
    },
    (r, rule) => {
      r.el.dataset.host = rule.host;
      r.name.textContent = rule.host;
      r.name.title = rule.host;
      r.select.setAttribute('aria-label', `Output device for ${rule.host}`);
      r.forget.setAttribute('aria-label', `Forget ${rule.host}`);
      r.forget.dataset.host = rule.host;
      fillSelect(r.select, state.devices || [], rule.label);
    });
  ui.siteList.hidden = shown.length === 0;
  ui.siteEmpty.hidden = shown.length > 0;
  ui.siteEmpty.dataset.kind = all.length ? 'no-matches' : 'empty';
  ui.siteEmpty.querySelector('.empty-text').textContent = all.length
    ? `No saved sites match “${state.query.trim()}”.`
    : 'No saved sites yet. Open a site, click the extension icon and pick a device.';
}

function updateShortcuts(ui, state) {
  keyed(ui.keyList, ui.keyRows, state.shortcuts || [], (s) => s.name,
    (s) => {
      const r = {};
      r.desc = h('span', { class: 'row-main' });
      r.keys = h('span', { class: 'keys' });
      r.el = h('li', { class: 'row', 'data-command': s.name }, r.desc, r.keys);
      return r;
    },
    (r, s) => {
      r.desc.textContent = s.description;
      r.keys.replaceChildren(...(s.keys.length ? s.keys.map((k) => h('kbd', { text: k })) : [h('span', { class: 'muted', text: 'Not set' })]));
    });
}

const views = new WeakMap();

export function render(root, state, handlers = {}) {
  let ui = views.get(root);
  if (!ui) views.set(root, (ui = build(root, handlers)));
  const pane = PANES.some((p) => p.id === state.pane) ? state.pane : 'devices';
  for (const p of PANES) {
    ui.panes[p.id].hidden = p.id !== pane;
    if (p.id === pane) ui.nav[p.id].setAttribute('aria-current', 'page');
    else ui.nav[p.id].removeAttribute('aria-current');
  }
  root.dataset.pane = pane;
  updateDevices(ui, state);
  updateSites(ui, state);
  updateShortcuts(ui, state);
  ui.version.textContent = state.version || '';
  ui.repo.textContent = (state.repoUrl || '').replace(/^https:\/\//, '');
  ui.repo.href = state.repoUrl || '#';
  ui.toast.hidden = !state.toast;
  ui.toastText.textContent = state.toast ? state.toast.text : '';
  ui.undo.hidden = !(state.toast && state.toast.undo);
}
