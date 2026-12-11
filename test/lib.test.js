import { test } from 'node:test';
import assert from 'node:assert/strict';
import { normalizeHost, hostFromUrl, getRule, setRule, listRules } from '../src/lib/rules.js';
import { listChoices, labelsHidden, findDevice, nextLabel, normalizeLabel } from '../src/lib/devices.js';
import { clampPercent, percentToGain } from '../src/lib/volume.js';

const DEVICES = [
  { kind: 'audiooutput', deviceId: 'default', label: 'Default - MacBook Air Speakers' },
  { kind: 'audiooutput', deviceId: 'a1', label: 'MacBook Air Speakers' },
  { kind: 'audiooutput', deviceId: 'b2', label: 'AirPods Pro' },
  { kind: 'audiooutput', deviceId: 'c3', label: 'BlackHole 2ch (Virtual)' },
  { kind: 'audioinput', deviceId: 'm1', label: 'MacBook Air Microphone' },
];

test('normalizeHost strips www, case, trailing dot', () => {
  assert.equal(normalizeHost('WWW.YouTube.com.'), 'youtube.com');
  assert.equal(normalizeHost(''), '');
  assert.equal(normalizeHost(undefined), '');
});

test('hostFromUrl only accepts routable pages', () => {
  assert.equal(hostFromUrl('https://www.youtube.com/watch?v=x'), 'youtube.com');
  assert.equal(hostFromUrl('http://localhost:8080/a'), 'localhost');
  assert.equal(hostFromUrl('chrome://extensions'), null);
  assert.equal(hostFromUrl('chrome-extension://abc/popup.html'), null);
  assert.equal(hostFromUrl('https://chromewebstore.google.com/detail/x'), null);
  assert.equal(hostFromUrl('not a url'), null);
  assert.equal(hostFromUrl(undefined), null);
});

test('setRule / getRule round trip, default label deletes', () => {
  let rules = setRule({}, 'www.YouTube.com', 'AirPods Pro', 1);
  assert.deepEqual(getRule(rules, 'youtube.com'), { label: 'AirPods Pro', updatedAt: 1 });
  rules = setRule(rules, 'spotify.com', 'BlackHole 2ch (Virtual)', 2);
  assert.deepEqual(listRules(rules).map((r) => r.host), ['spotify.com', 'youtube.com']);
  rules = setRule(rules, 'youtube.com', '');
  assert.equal(getRule(rules, 'youtube.com'), null);
  assert.equal(Object.keys(rules).length, 1);
});

test('setRule does not mutate input', () => {
  const before = { 'a.com': { label: 'X', updatedAt: 1 } };
  setRule(before, 'b.com', 'Y');
  assert.deepEqual(Object.keys(before), ['a.com']);
});

test('listChoices drops inputs, pseudo devices, blanks and duplicates', () => {
  const dup = [...DEVICES, { kind: 'audiooutput', deviceId: 'zz', label: 'AirPods Pro' }, { kind: 'audiooutput', deviceId: 'q', label: '' }];
  assert.deepEqual(
    listChoices(dup).map((d) => d.label),
    ['MacBook Air Speakers', 'AirPods Pro', 'BlackHole 2ch (Virtual)']
  );
});

test('labelsHidden detects pre-permission enumeration', () => {
  assert.equal(labelsHidden([{ kind: 'audiooutput', deviceId: 'x', label: '' }]), true);
  assert.equal(labelsHidden(DEVICES), false);
  assert.equal(labelsHidden([]), false);
});

test('findDevice: exact, normalized, missing, never pseudo', () => {
  assert.equal(findDevice(DEVICES, 'AirPods Pro').deviceId, 'b2');
  assert.equal(findDevice(DEVICES, '  airpods   pro ').deviceId, 'b2');
  assert.equal(findDevice(DEVICES, 'Default - MacBook Air Speakers').deviceId, 'a1');
  assert.equal(findDevice(DEVICES, 'Sony WH-1000XM5'), null);
  assert.equal(findDevice(DEVICES, ''), null);
  assert.equal(normalizeLabel('Communications - Headset'), 'headset');
});

test('nextLabel cycles Default → each device → Default', () => {
  const c = listChoices(DEVICES);
  assert.equal(nextLabel(c, ''), 'MacBook Air Speakers');
  assert.equal(nextLabel(c, 'MacBook Air Speakers'), 'AirPods Pro');
  assert.equal(nextLabel(c, 'BlackHole 2ch (Virtual)'), '');
  assert.equal(nextLabel(c, 'Unplugged Thing'), 'MacBook Air Speakers');
  assert.equal(nextLabel([], 'x'), '');
});

test('volume clamps to 0–300 and maps to gain', () => {
  assert.equal(clampPercent(-10), 0);
  assert.equal(clampPercent(999), 300);
  assert.equal(clampPercent('150'), 150);
  assert.equal(clampPercent(NaN), 100);
  assert.equal(percentToGain(250), 2.5);
  assert.equal(percentToGain(100), 1);
});
