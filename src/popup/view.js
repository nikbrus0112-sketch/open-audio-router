// Popup view: renders the whole mixer from a state object. No extension APIs here;
// popup.js (controller) builds the state and supplies the handlers.
//
// state = {
//   rows: buildRows() output (src/lib/mixer.js), active tab first,
//   devices: [{ label }], labelsHidden: bool,
//   levels: { [tabId]: { level, peak } } (smoothed 0..1, captured tabs only),
//   message: { text, tone } | null (transient status/error for this tab),
//   shortcuts: [{ keys: ['⌥', '⇧', 'R'], label: 'Capture' }] (optional),
// }
// handlers: onDevice(row, label), onRemember(row, on), onVolume(row, percent),
//   onStop(row), onAllow(row), onSwitchTab(row), onSettings(), onSetup()
import { icon } from '../ui/icons.js';
import { displayName } from '../lib/devices.js';

const DEFAULT_SHORTCUTS = [
  { keys: ['⌥', '⇧', 'R'], label: 'Capture' },
  { keys: ['⌥', '⇧', 'D'], label: 'Next device' },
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

export function pillFor(row) {
  if (!row || row.mode === 'unroutable') return { text: 'Unavailable', tone: '' };
  if (row.mode === 'captured') return { text: 'Captured', tone: 'accent' };
  if (row.mode === 'remembered') {
    if (row.status === 'needs-permission') return { text: 'Needs permission', tone: 'warning' };
    if (row.missing || row.status === 'not-found') return { text: 'Not connected', tone: 'warning' };
    return { text: 'Remembered', tone: 'ok' };
  }
  return { text: 'Default', tone: '' };
}

export function statusFor(row) {
  if (!row) return { text: 'No active tab.', tone: 'warning' };
  if (row.mode === 'unroutable') return { text: 'Chrome doesn’t let extensions change where this page plays.', tone: '' };
  if (row.mode === 'remembered' && (row.missing || row.status === 'not-found'))
    return { text: `${displayName(row.label)} isn’t connected. Playing on the system default.`, tone: 'warning' };
  if (row.status === 'reload-needed') return { text: 'Reload this page once so the extension can reach it.', tone: 'warning' };
  if (row.status === 'error') return { text: 'Something went wrong applying the device.', tone: 'warning' };
  return null;
}

// ---------- shared bits ----------
function fillSelect(select, devices, label, missing) {
  const opts = [{ value: '', text: displayName('') }, ...devices.map((d) => ({ value: d.label, text: d.label }))];
  if (label && !devices.some((d) => d.label === label)) {
    // Only claim "not connected" when we actually know the device list.
    opts.push({ value: label, text: missing || devices.length ? `${label} (not connected)` : label });
  }
  const sig = JSON.stringify(opts);
  if (select.dataset.sig !== sig) {
    select.replaceChildren(...opts.map((o) => h('option', { value: o.value, text: o.text })));
    select.dataset.sig = sig;
  }
  if (select.value !== label) select.value = label;
}

function setSlider(slider, out, percent) {
  if (Number(slider.value) !== percent) slider.value = percent;
  slider.style.setProperty('--fill', `${(slider.value / slider.max) * 100}%`);
  out.textContent = `${slider.value}%`;
}

function meter() {
  return h('div', { class: 'meter', role: 'meter', 'aria-label': 'Level', 'aria-valuemin': '0', 'aria-valuemax': '1' }, h('div', { class: 'meter-fill' }), h('div', { class: 'meter-peak' }));
}

function setMeter(m, lv) {
  const level = lv ? lv.level : 0;
  const peak = lv ? lv.peak : 0;
  m.style.setProperty('--level', level.toFixed(3));
  m.style.setProperty('--peak', peak.toFixed(3));
  m.setAttribute('aria-valuenow', level.toFixed(2));
}

function playingBars() {
  return h('span', { class: 'playing', 'aria-hidden': 'true' }, h('i'), h('i'), h('i'));
}

function setPill(p, row) {
  const { text, tone } = pillFor(row);
  p.textContent = text;
  if (tone) p.dataset.tone = tone;
  else delete p.dataset.tone;
}

// ---------- build ----------
function build(root, handlers) {
  root.classList.add('popup');
  const ui = { rows: new Map() };
  const call = (name, ...a) => handlers[name] && handlers[name](...a);

  ui.settings = h('button', { class: 'icon-btn', 'aria-label': 'Settings', title: 'Settings', onclick: () => call('onSettings') }, icon('gear'));
  const header = h('header', { class: 'popup-head' }, h('h1', { text: 'Open Audio Router' }), ui.settings);

  ui.setupBtn = h('button', { class: 'btn', text: 'Set up', onclick: () => call('onSetup') });
  ui.banner = h('div', { class: 'banner', hidden: true }, icon('warning'), h('span', { class: 'banner-text', text: 'Device names are hidden until you allow it once.' }), ui.setupBtn);

  ui.routedBanner = h('div', { class: 'banner banner-info', hidden: true, role: 'status' }, icon('info'),
    h('span', { class: 'banner-text', text: 'All of Chrome is routed by the Mac app, so device choices here don’t apply right now.' }));

  // This tab
  const c = (ui.card = { row: null });
  c.host = h('strong', { class: 'tab-host' });
  c.title = h('span', { class: 'tab-title' });
  c.text = h('span', { class: 'tab-text truncate' }, c.host, c.title);
  c.pill = h('span', { class: 'pill' });
  c.select = h('select', { id: 'device', 'aria-label': 'Output device for this tab', onchange: () => call('onDevice', c.row, c.select.value) });
  c.remember = h('input', { type: 'checkbox', role: 'switch', class: 'switch', id: 'remember', onchange: () => call('onRemember', c.row, c.remember.checked) });
  c.rememberHint = h('span', { class: 'muted small' });
  c.slider = h('input', { type: 'range', class: 'slider', id: 'volume', min: '0', max: '300', step: '5', value: '100', 'aria-label': 'Volume for this tab' });
  c.pct = h('output', { class: 'pct', for: 'volume' });
  c.slider.addEventListener('input', () => {
    setSlider(c.slider, c.pct, Number(c.slider.value));
    call('onVolume', c.row, Number(c.slider.value));
  });
  c.slider.addEventListener('change', () => call('onVolume', c.row, Number(c.slider.value), true)); // released: send now
  c.volHint = h('p', { class: 'muted small vol-hint', text: 'Moving the slider captures this tab.' });
  c.meter = meter();
  c.allow = h('button', { class: 'btn btn-primary', id: 'allow-site', text: 'Allow on this site', onclick: () => call('onAllow', c.row) });
  c.callout = h('div', { class: 'callout', hidden: true },
    h('p', { text: 'Chrome lets a site switch speakers only after you allow its microphone. Nothing is recorded.' }), c.allow);
  c.status = h('p', { class: 'status small', role: 'status' });
  c.stop = h('button', { class: 'btn', id: 'stop-capture', onclick: () => call('onStop', c.row) }, icon('stop'), 'Stop');
  c.el = h('section', { class: 'card this-tab', 'aria-label': 'This tab', 'data-clip-check': '' },
    h('div', { class: 'tab-line' }, c.text, c.pill),
    h('div', { class: 'field-row' }, h('label', { for: 'device', class: 'field-label', text: 'Output' }), h('span', { class: 'select grow' }, c.select)),
    h('label', { class: 'field-row toggle-row', for: 'remember' }, h('span', { class: 'grow toggle-text' }, h('span', { text: 'Remember for this site' }), c.rememberHint), c.remember),
    h('div', { class: 'field-row' }, icon('speaker', 'icon vol-icon'), c.slider, c.pct),
    c.volHint,
    c.meter,
    c.callout,
    h('div', { class: 'card-foot' }, c.status, c.stop));

  // Playing now
  ui.list = h('ul', { class: 'group mix-list', 'aria-label': 'Other tabs playing sound' });
  ui.empty = h('div', { class: 'card empty-card' }, h('div', { class: 'empty' }, icon('speaker'), h('span', { text: 'Nothing else is playing.' })));
  ui.scroll = h('div', { class: 'scroll', 'data-clip-check': '' }, ui.list, ui.empty);
  const playing = h('section', { class: 'playing-now' }, h('h2', { class: 'section-title', text: 'Playing now' }), ui.scroll);

  ui.foot = h('footer', { class: 'popup-foot' });
  root.replaceChildren(header, ui.banner, ui.routedBanner, c.el, playing, ui.foot);
  ui.call = call;
  return ui;
}

function buildRow(ui, tabId) {
  const r = { row: null };
  const call = ui.call;
  r.bars = playingBars();
  r.title = h('span', { class: 'mix-title truncate' });
  r.host = h('span', { class: 'mix-host muted small truncate' });
  r.pill = h('span', { class: 'pill' });
  r.stop = h('button', { class: 'icon-btn', onclick: () => call('onStop', r.row) }, icon('stop'));
  r.select = h('select', { onchange: () => call('onDevice', r.row, r.select.value) });
  r.slider = h('input', { type: 'range', class: 'slider', min: '0', max: '300', step: '5' });
  r.pct = h('output', { class: 'pct' });
  r.slider.addEventListener('input', () => {
    setSlider(r.slider, r.pct, Number(r.slider.value));
    call('onVolume', r.row, Number(r.slider.value));
  });
  r.slider.addEventListener('change', () => call('onVolume', r.row, Number(r.slider.value), true)); // released: send now
  r.vol = h('span', { class: 'mix-vol' }, r.slider, r.pct);
  r.switch = h('button', { class: 'btn-plain small mix-switch', text: 'Switch to this tab to boost', onclick: () => call('onSwitchTab', r.row) });
  r.meter = meter();
  r.el = h('li', { class: 'row mix-row', 'data-tab-id': String(tabId) },
    h('div', { class: 'mix-top' }, r.bars, r.title, r.host, r.pill, r.stop),
    h('div', { class: 'mix-controls' }, h('span', { class: 'select grow' }, r.select), r.vol, r.switch),
    r.meter);
  return r;
}

// ---------- update ----------
function updateCard(c, row, state) {
  c.row = row;
  const unroutable = !row || row.mode === 'unroutable';
  const captured = !!row && row.mode === 'captured';
  c.host.textContent = row ? row.host || 'This page' : 'No tab';
  c.title.textContent = row && row.title && row.title !== row.host ? ` — ${row.title}` : '';
  c.text.title = row ? `${row.host || ''} ${row.title || ''}`.trim() : '';
  setPill(c.pill, row);
  fillSelect(c.select, state.devices || [], row ? row.label : '', row && row.missing);
  c.remember.checked = !captured;
  c.rememberHint.textContent = unroutable ? '' : captured ? 'Off: capturing just this tab until it closes' : 'On: plays on this device every visit';
  setSlider(c.slider, c.pct, row ? row.percent : 100);
  c.volHint.hidden = captured || unroutable;
  c.meter.hidden = !captured;
  setMeter(c.meter, captured && state.levels ? state.levels[row.tabId] : null);
  c.callout.hidden = !(row && row.mode === 'remembered' && row.status === 'needs-permission');
  c.stop.hidden = !captured;
  const msg = state.message || statusFor(row);
  c.status.textContent = msg ? msg.text : '';
  c.status.dataset.tone = msg ? msg.tone || '' : '';
  for (const ctl of [c.select, c.remember, c.slider, c.allow, c.stop]) ctl.disabled = unroutable;
  if (row && !row.canBoost) c.slider.disabled = true;
}

function updateRow(r, row, state) {
  r.row = row;
  const captured = row.mode === 'captured';
  r.el.dataset.mode = row.mode;
  r.bars.hidden = captured;
  r.bars.classList.toggle('is-idle', !row.audible);
  r.title.textContent = row.title;
  r.title.title = row.title;
  r.host.textContent = row.host || '';
  r.pill.hidden = row.mode === 'default';
  setPill(r.pill, row);
  r.stop.hidden = !captured;
  r.stop.setAttribute('aria-label', `Stop capturing ${row.title}`);
  r.stop.title = 'Stop capture';
  r.select.setAttribute('aria-label', `Output device for ${row.title}`);
  fillSelect(r.select, state.devices || [], row.label, row.missing);
  r.select.disabled = row.mode === 'unroutable';
  r.vol.hidden = !row.canBoost;
  r.switch.hidden = row.canBoost || row.mode === 'unroutable';
  r.slider.setAttribute('aria-label', `Volume for ${row.title}`);
  if (row.canBoost) setSlider(r.slider, r.pct, row.percent);
  r.meter.hidden = !captured;
  setMeter(r.meter, captured && state.levels ? state.levels[row.tabId] : null);
}

function updateList(ui, rows, state) {
  const seen = new Set();
  const animate = ui.rendered; // no entry animation on the first paint
  rows.forEach((row, i) => {
    let r = ui.rows.get(row.tabId);
    if (!r) {
      r = buildRow(ui, row.tabId);
      ui.rows.set(row.tabId, r);
      if (animate) {
        r.el.classList.add('is-entering');
        requestAnimationFrame(() => requestAnimationFrame(() => r.el.classList.remove('is-entering')));
      }
    }
    seen.add(row.tabId);
    updateRow(r, row, state);
    // Only move nodes that are out of place: moving a node would blur a focused control inside it.
    const here = ui.list.querySelectorAll(':scope > .mix-row:not(.is-leaving)')[i];
    if (here !== r.el) ui.list.insertBefore(r.el, here || null);
  });
  for (const [id, r] of ui.rows) {
    if (seen.has(id)) continue;
    ui.rows.delete(id);
    r.el.classList.add('is-leaving'); // fades out (instant under reduced motion), then goes
    setTimeout(() => r.el.remove(), 160);
  }
  ui.list.hidden = rows.length === 0;
  ui.empty.hidden = rows.length > 0;
}

function updateFooter(ui, shortcuts) {
  const sig = JSON.stringify(shortcuts);
  if (ui.foot.dataset.sig === sig) return;
  ui.foot.dataset.sig = sig;
  ui.foot.replaceChildren(
    ...shortcuts.map((s) =>
      h('span', { class: 'shortcut' }, ...(s.keys.length ? s.keys.map((k) => h('kbd', { text: k })) : [h('span', { class: 'muted', text: 'Not set' })]), h('span', { class: 'muted', text: s.label }))
    )
  );
}

const views = new WeakMap();

export function render(root, state, handlers = {}) {
  let ui = views.get(root);
  if (!ui) views.set(root, (ui = build(root, handlers)));
  const rows = state.rows || [];
  ui.banner.hidden = !state.labelsHidden;
  ui.routedBanner.hidden = !state.allRouted;
  updateCard(ui.card, rows.find((r) => r.isActive) || null, state);
  updateList(ui, rows.filter((r) => !r.isActive), state);
  updateFooter(ui, state.shortcuts || DEFAULT_SHORTCUTS);
  ui.rendered = true;
}

// Cheap per-frame meter update (the controller calls this at ~20 Hz).
export function renderLevels(root, levels) {
  const ui = views.get(root);
  if (!ui) return;
  const c = ui.card;
  if (c.row && c.row.mode === 'captured') setMeter(c.meter, levels[c.row.tabId]);
  for (const [id, r] of ui.rows) if (r.row && r.row.mode === 'captured') setMeter(r.meter, levels[id]);
}
