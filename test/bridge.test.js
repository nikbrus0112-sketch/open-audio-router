import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createBridge, validateRequest, forMac, HOST_NAME } from '../src/bridge.js';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const fixture = (name) => JSON.parse(readFileSync(join(ROOT, 'shared/protocol', name + '.json'), 'utf8'));
const tick = () => new Promise((r) => setTimeout(r, 0));

function fakePort() {
  const port = { sent: [], listeners: { msg: [], dis: [] } };
  port.postMessage = (m) => port.sent.push(JSON.parse(JSON.stringify(m)));
  port.onMessage = { addListener: (f) => port.listeners.msg.push(f) };
  port.onDisconnect = { addListener: (f) => port.listeners.dis.push(f) };
  port.receive = (m) => port.listeners.msg.forEach((f) => f(m));
  port.disconnect = () => port.listeners.dis.forEach((f) => f());
  return port;
}

function setup(overrides = {}) {
  const port = fakePort();
  const calls = [];
  let err;
  const timers = [];
  const bridge = createBridge({
    connectNative: (name) => { assert.equal(name, HOST_NAME); return port; },
    lastError: () => err,
    hello: { version: '0.3.0', extensionId: 'x' },
    getState: async () => ({ activeTabId: 12, rows: fixture('mixer').rows.map((r) => ({ ...r, canBoost: true, canCapture: true })), devices: [] }),
    getLevels: async () => fixture('levels').levels,
    setInterval: (f) => { timers.push(f); return timers.length; },
    clearInterval: (t) => { timers[t - 1] = null; },
    handlers: {
      setSiteDevice: async (m) => { calls.push(m); return { status: 'ok' }; },
      setForceDevice: async () => { throw Object.assign(new Error('Capture this tab first'), { code: 'not-captured' }); },
      setVolume: async (m) => calls.push(m),
      activateTab: async (m) => calls.push(m),
      allRouted: async (m) => calls.push(m),
    },
    ...overrides,
  });
  return { bridge, port, calls, timers, setErr: (e) => (err = e) };
}

test('bridge: hello then a mixer push on connect, rows adapted for the Mac app', async () => {
  const { bridge, port } = setup();
  bridge.connect();
  await bridge.push();
  assert.equal(port.sent[0].type, 'hello');
  const mixer = port.sent.find((m) => m.type === 'mixer');
  assert.ok(mixer);
  assert.deepEqual(mixer.rows.map((r) => [r.tabId, r.canBoost, r.canCapture]), [[12, false, false], [7, true, false]]);
  assert.equal(bridge.status, 'connected');
});

test('bridge: requests are answered with the same id, errors carry a code', async () => {
  const { bridge, port, calls } = setup();
  bridge.connect();
  port.receive(fixture('request-setSiteDevice'));
  port.receive(fixture('request-setForceDevice'));
  port.receive({ id: 9, type: 'startForce', tabId: 1 });
  port.receive({ id: 10, type: 'setVolume', tabId: -1, percent: 50 });
  await tick(); await tick();
  const reply = (id) => port.sent.find((m) => m.id === id);
  assert.deepEqual(reply(1), fixture('response-ok'));
  assert.equal(reply(5).ok, false);
  assert.equal(reply(5).code, 'not-captured');
  assert.equal(reply(9).code, 'bad-request'); // no startForce: Chrome needs a click to capture
  assert.equal(reply(10).code, 'bad-request');
  assert.deepEqual(calls, [fixture('request-setSiteDevice')]);
});

test('bridge: meters on/off controls the 10 Hz levels stream', async () => {
  const { bridge, port, timers } = setup();
  bridge.connect();
  port.receive(fixture('meters'));
  await tick();
  assert.equal(timers.filter(Boolean).length, 1);
  await timers[0]();
  assert.deepEqual(port.sent.at(-1), fixture('levels'));
  port.receive({ type: 'meters', on: false });
  await tick();
  assert.equal(timers.filter(Boolean).length, 0);
});

test('bridge: missing host is quiet and reads lastError', () => {
  const { bridge, port, setErr } = setup();
  bridge.connect();
  setErr({ message: 'Specified native messaging host not found.' });
  port.disconnect();
  assert.equal(bridge.status, 'no-host');
  assert.equal(bridge.connected(), false);
  assert.match(bridge.lastError, /not found/);
});

test('bridge: every request fixture validates', () => {
  for (const f of readdirSync(join(ROOT, 'shared/protocol')).filter((n) => n.startsWith('request-'))) {
    assert.equal(validateRequest(JSON.parse(readFileSync(join(ROOT, 'shared/protocol', f), 'utf8'))), null, f);
  }
  assert.equal(validateRequest({ id: 1, type: 'setSiteDevice', tabId: 1, label: 'x'.repeat(201) }), 'needs tabId and label');
  assert.equal(validateRequest({ type: 'activateTab', tabId: 1 }), 'missing id');
  assert.deepEqual(forMac({ rows: [] }).rows, []);
});

test('manifest key gives the documented stable extension ID', () => {
  const manifest = JSON.parse(readFileSync(join(ROOT, 'manifest.json'), 'utf8'));
  const hex = createHash('sha256').update(Buffer.from(manifest.key, 'base64')).digest('hex').slice(0, 32);
  const id = [...hex].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join('');
  assert.equal(id, 'dfjogmehimmddiedhjdmpeapcabippbg');
  assert.match(readFileSync(join(ROOT, 'docs/bridge-protocol.md'), 'utf8'), new RegExp(id));
  assert.ok(manifest.permissions.includes('nativeMessaging'));
});
