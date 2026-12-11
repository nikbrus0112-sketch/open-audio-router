import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { buildRows, RECENT_MS } from '../src/lib/mixer.js';

const NOW = 1_000_000;
const tab = (id, url, extra = {}) => ({ id, url, title: `Tab ${id}`, audible: false, ...extra });
const ids = (rows) => rows.map((r) => r.tabId);
const DEVICES = [{ deviceId: 'a', label: 'AirPods Pro' }, { deviceId: 'b', label: 'MacBook Air Speakers' }];

test('mixer: silent active tab is still listed, first, as default', () => {
  const rows = buildRows({ activeTabId: 1, tabs: [tab(1, 'https://a.com/')], now: NOW });
  assert.equal(rows.length, 1);
  assert.deepEqual(
    { mode: rows[0].mode, isActive: rows[0].isActive, label: rows[0].label, percent: rows[0].percent, canCapture: rows[0].canCapture },
    { mode: 'default', isActive: true, label: '', percent: 100, canCapture: true }
  );
});

test('mixer: active tab first even when other tabs are audible', () => {
  const rows = buildRows({ activeTabId: 3, tabs: [tab(1, 'https://a.com/', { audible: true }), tab(3, 'https://c.com/')], now: NOW });
  assert.deepEqual(ids(rows), [3, 1]);
});

test('mixer: two audible tabs, then recently audible, most recent first', () => {
  const rows = buildRows({
    activeTabId: 9,
    tabs: [tab(9, 'https://x.com/'), tab(2, 'https://b.com/'), tab(4, 'https://d.com/', { audible: true }), tab(5, 'https://e.com/'), tab(1, 'https://a.com/', { audible: true })],
    recent: { 2: NOW - 30_000, 5: NOW - 5_000 },
    now: NOW,
  });
  assert.deepEqual(ids(rows), [9, 1, 4, 5, 2]); // audible ties break by tab id
});

test('mixer: recent decays after 60 s', () => {
  const tabs = [tab(1, 'https://a.com/'), tab(2, 'https://b.com/')];
  assert.deepEqual(ids(buildRows({ activeTabId: 1, tabs, recent: { 2: NOW - RECENT_MS + 1 }, now: NOW })), [1, 2]);
  assert.deepEqual(ids(buildRows({ activeTabId: 1, tabs, recent: { 2: NOW - RECENT_MS }, now: NOW })), [1]);
});

test('mixer: silent tab with only a saved rule is not listed', () => {
  const rows = buildRows({
    activeTabId: 1,
    tabs: [tab(1, 'https://a.com/'), tab(2, 'https://music.example/')],
    rules: { 'music.example': { label: 'AirPods Pro' } },
    now: NOW,
  });
  assert.deepEqual(ids(rows), [1]);
});

test('mixer: captured-but-silent (muted by capture) tab is still listed with its session', () => {
  const rows = buildRows({
    activeTabId: 1,
    tabs: [tab(1, 'https://a.com/'), tab(7, 'https://v.com/')],
    forced: { 7: { label: 'AirPods Pro', percent: 250 } },
    devices: DEVICES,
    now: NOW,
  });
  const r = rows.find((x) => x.tabId === 7);
  assert.deepEqual(
    { mode: r.mode, label: r.label, percent: r.percent, canBoost: r.canBoost, canCapture: r.canCapture, missing: r.missing },
    { mode: 'captured', label: 'AirPods Pro', percent: 250, canBoost: true, canCapture: true, missing: false }
  );
});

test('mixer: other audible tab that is not captured cannot be captured or boosted', () => {
  const rows = buildRows({ activeTabId: 1, tabs: [tab(1, 'https://a.com/'), tab(2, 'https://b.com/', { audible: true })], now: NOW });
  assert.deepEqual([rows[1].canCapture, rows[1].canBoost], [false, false]);
});

test('mixer: chrome://, Web Store and extension pages are unroutable and not capturable', () => {
  for (const url of ['chrome://extensions/', 'https://chromewebstore.google.com/detail/x', 'chrome-extension://abc/popup.html']) {
    const [r] = buildRows({ activeTabId: 1, tabs: [tab(1, url)], rules: { 'chromewebstore.google.com': { label: 'X' } }, now: NOW });
    assert.deepEqual([r.mode, r.host, r.canCapture, r.canBoost], ['unroutable', null, false, false], url);
  }
});

test('mixer: remembered rule gives mode, label and the site status for that host', () => {
  const [r] = buildRows({
    activeTabId: 1,
    tabs: [tab(1, 'https://www.music.example/song')],
    rules: { 'music.example': { label: 'AirPods Pro' } },
    siteStatus: { 1: { status: 'needs-permission', host: 'music.example', label: 'AirPods Pro' } },
    devices: DEVICES,
    now: NOW,
  });
  assert.deepEqual([r.mode, r.label, r.status, r.host, r.missing], ['remembered', 'AirPods Pro', 'needs-permission', 'music.example', false]);
});

test('mixer: stale status reported by another host is ignored', () => {
  const [r] = buildRows({
    activeTabId: 1,
    tabs: [tab(1, 'https://b.com/')],
    siteStatus: { 1: { status: 'needs-permission', host: 'a.com' } },
    now: NOW,
  });
  assert.equal(r.status, null);
});

test('mixer: a rule whose device is not connected is flagged missing', () => {
  const [r] = buildRows({ activeTabId: 1, tabs: [tab(1, 'https://a.com/')], rules: { 'a.com': { label: 'Old USB DAC' } }, devices: DEVICES, now: NOW });
  assert.deepEqual([r.label, r.missing], ['Old USB DAC', true]);
  // Without a device list we can't know, so nothing is flagged.
  const [r2] = buildRows({ activeTabId: 1, tabs: [tab(1, 'https://a.com/')], rules: { 'a.com': { label: 'Old USB DAC' } }, now: NOW });
  assert.equal(r2.missing, false);
});

test('mixer: forced keys from storage may be strings; untitled tabs fall back to host', () => {
  const rows = buildRows({ activeTabId: 1, tabs: [tab(1, 'https://a.com/'), tab(2, 'https://b.com/', { title: '' })], forced: { '2': { label: '', percent: 80 } }, now: NOW });
  assert.deepEqual([rows[1].tabId, rows[1].mode, rows[1].percent, rows[1].title], [2, 'captured', 80, 'b.com']);
});

test('mixer: missing active tab just yields the other rows', () => {
  assert.deepEqual(ids(buildRows({ activeTabId: 99, tabs: [tab(1, 'https://a.com/', { audible: true })], now: NOW })), [1]);
});

test('mixer.js is pure (no chrome.* calls)', () => {
  const src = readFileSync(new URL('../src/lib/mixer.js', import.meta.url), 'utf8').replace(/\/\/.*$|\/\*[\s\S]*?\*\//gm, '');
  assert.doesNotMatch(src, /\bchrome\./);
});
