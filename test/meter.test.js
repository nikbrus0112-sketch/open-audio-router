import { test } from 'node:test';
import assert from 'node:assert/strict';
import { rms, toDbfs, toBar, smooth, peakHold } from '../src/lib/meter.js';

const sine = (amp, n = 4800) => Float32Array.from({ length: n }, (_, i) => amp * Math.sin((2 * Math.PI * 440 * i) / 48000));
const near = (a, b, eps) => assert.ok(Math.abs(a - b) <= eps, `${a} not within ${eps} of ${b}`);

test('meter: silence -> rms 0, -Infinity dBFS, bar 0', () => {
  assert.equal(rms(new Float32Array(1024)), 0);
  assert.equal(rms([]), 0);
  assert.equal(toDbfs(0), -Infinity);
  assert.equal(toBar(toDbfs(0)), 0);
});

test('meter: full-scale sine rms ~0.707 -> bar ~0.95', () => {
  const r = rms(sine(1));
  near(r, Math.SQRT1_2, 0.002);
  near(toDbfs(r), -3.01, 0.03);
  near(toBar(toDbfs(r)), 0.95, 0.005);
  near(rms(sine(0.5)), 0.354, 0.002);
});

test('meter: toBar maps -60..0 dBFS to 0..1 and clamps', () => {
  assert.equal(toBar(-60), 0);
  assert.equal(toBar(-30), 0.5);
  assert.equal(toBar(0), 1);
  assert.equal(toBar(-120), 0);
  assert.equal(toBar(6), 1);
  assert.equal(toBar(NaN), 0);
});

test('meter: attack is faster than release', () => {
  const up = smooth(0, 1, 30); // one attack time constant
  const down = 1 - smooth(1, 0, 30);
  near(up, 1 - Math.exp(-1), 1e-9);
  assert.ok(up > 0.6 && down < 0.1, `up ${up} down ${down}`);
  near(smooth(1, 0, 300), Math.exp(-1), 1e-9); // one release time constant
  assert.equal(smooth(0.5, 0.5, 50), 0.5);
  assert.equal(smooth(0.2, 0.9, 0), 0.2);
});

test('meter: peak jumps up, holds 1 s, then decays toward the level', () => {
  let p = peakHold(null, 0.8, 16);
  assert.deepEqual(p, { value: 0.8, heldMs: 0 });
  p = peakHold(p, 0.3, 500);
  assert.equal(p.value, 0.8);
  p = peakHold(p, 0.3, 500); // 1000 ms held: still on hold
  assert.equal(p.value, 0.8);
  p = peakHold(p, 0.3, 200); // 200 ms past the hold at 1/s
  near(p.value, 0.6, 1e-9);
  p = peakHold(p, 0.3, 2000); // never falls below the current level
  assert.equal(p.value, 0.3);
  p = peakHold(p, 0.9, 16); // a new peak resets the hold
  assert.deepEqual(p, { value: 0.9, heldMs: 0 });
});
