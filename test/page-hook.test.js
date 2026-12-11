// Runs src/content/page-hook.js in a fake page (node:vm) and checks that it
// routes media elements and AudioContexts, and reports permission state.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const SRC = readFileSync(new URL('../src/content/page-hook.js', import.meta.url), 'utf8');

function makePage({ labels = true, grant = true } = {}) {
  const listeners = { message: [] };
  const docListeners = {};
  const outbox = [];
  const domMedia = [];
  let permitted = labels;

  class HTMLMediaElement {
    constructor() {
      this.sinkId = '';
      this.calls = [];
    }
    setSinkId(id) {
      this.calls.push(id);
      this.sinkId = id;
      return Promise.resolve();
    }
    play() {
      return Promise.resolve('played');
    }
  }
  class AudioContext {
    constructor() {
      this.sinkId = '';
      this.state = 'running';
      this.calls = [];
    }
    setSinkId(id) {
      this.calls.push(id);
      this.sinkId = id;
      return Promise.resolve();
    }
    addEventListener() {}
  }
  const devices = () => [
    { kind: 'audiooutput', deviceId: 'default', label: permitted ? 'Default - Speakers' : '' },
    { kind: 'audiooutput', deviceId: 'site-hash-speakers', label: permitted ? 'Speakers' : '' },
    { kind: 'audiooutput', deviceId: 'site-hash-airpods', label: permitted ? 'AirPods Pro' : '' },
  ];

  const window = {
    HTMLMediaElement,
    AudioContext,
    postMessage(data) {
      outbox.push(data);
      const ev = { source: window, data };
      for (const l of listeners.message) l(ev);
    },
    addEventListener(type, fn) {
      (listeners[type] ||= []).push(fn);
    },
  };
  const document = {
    querySelectorAll: () => domMedia,
    addEventListener(type, fn) {
      (docListeners[type] ||= []).push(fn);
    },
  };
  const navigator = {
    mediaDevices: {
      enumerateDevices: async () => devices(),
      getUserMedia: async () => {
        if (!grant) throw Object.assign(new Error('denied'), { name: 'NotAllowedError' });
        permitted = true;
        return { getTracks: () => [{ stop() {} }] };
      },
      addEventListener() {},
    },
  };
  window.window = window;
  const ctx = vm.createContext({ window, document, navigator, WeakRef, Promise, Set, Map, String, Object, console });
  vm.runInContext(SRC, ctx);

  const statuses = () => outbox.filter((m) => m.__oar === 'to-ext');
  const send = (msg) => window.postMessage({ __oar: 'to-page', ...msg });
  const settle = () => new Promise((r) => setTimeout(r, 10));
  return { window, domMedia, statuses, send, settle, HTMLMediaElement };
}

test('routes existing, later-played and Web Audio sources by label', async () => {
  const p = makePage();
  const existing = new p.window.HTMLMediaElement();
  p.domMedia.push(existing);
  const ctxBefore = new p.window.AudioContext();

  p.send({ type: 'setSink', label: 'AirPods Pro', reqId: 'r1' });
  await p.settle();

  assert.deepEqual(existing.calls, ['site-hash-airpods']);
  assert.deepEqual(ctxBefore.calls, ['site-hash-airpods']);
  const last = p.statuses().at(-1);
  assert.equal(last.status, 'ok');
  assert.equal(last.reqId, 'r1');

  // element created later and never attached to the DOM
  const detached = new p.window.HTMLMediaElement();
  const played = await detached.play();
  assert.equal(played, 'played', 'native play() result is preserved');
  assert.deepEqual(detached.calls, ['site-hash-airpods']);

  // AudioContext created after routing
  const ctxAfter = new p.window.AudioContext();
  assert.deepEqual(ctxAfter.calls, ['site-hash-airpods']);
  assert.ok(ctxAfter instanceof p.window.AudioContext);
});

test('switching back to default resets to empty sinkId', async () => {
  const p = makePage();
  const el = new p.window.HTMLMediaElement();
  p.domMedia.push(el);
  p.send({ type: 'setSink', label: 'Speakers' });
  await p.settle();
  p.send({ type: 'setSink', label: '' });
  await p.settle();
  assert.deepEqual(el.calls, ['site-hash-speakers', '']);
  assert.equal(p.statuses().at(-1).status, 'default');
});

test('reports needs-permission, then routes after grant', async () => {
  const p = makePage({ labels: false, grant: true });
  const el = new p.window.HTMLMediaElement();
  p.domMedia.push(el);
  p.send({ type: 'setSink', label: 'AirPods Pro' });
  await p.settle();
  assert.equal(p.statuses().at(-1).status, 'needs-permission');
  assert.deepEqual(el.calls, []);

  p.send({ type: 'requestPermission', reqId: 'perm' });
  await p.settle();
  const last = p.statuses().at(-1);
  assert.equal(last.status, 'ok');
  assert.equal(last.reqId, 'perm');
  assert.deepEqual(el.calls, ['site-hash-airpods']);
});

test('denied permission stays needs-permission; unknown device is not-found', async () => {
  const p = makePage({ labels: false, grant: false });
  p.send({ type: 'setSink', label: 'AirPods Pro' });
  await p.settle();
  p.send({ type: 'requestPermission' });
  await p.settle();
  assert.equal(p.statuses().at(-1).status, 'needs-permission');

  const q = makePage();
  q.send({ type: 'setSink', label: 'Sony WH-1000XM5' });
  await q.settle();
  assert.equal(q.statuses().at(-1).status, 'not-found');
});

test('untouched pages are never routed', async () => {
  const p = makePage();
  const el = new p.window.HTMLMediaElement();
  await el.play();
  new p.window.AudioContext();
  assert.deepEqual(el.calls, []);
  assert.equal(p.statuses().length, 0);
});

test('ignores messages that are not addressed to it', async () => {
  const p = makePage();
  const el = new p.window.HTMLMediaElement();
  p.domMedia.push(el);
  p.window.postMessage({ type: 'setSink', label: 'AirPods Pro' });
  await p.settle();
  assert.deepEqual(el.calls, []);
});

test('after reset to default the page is left alone; overlapping choices end on the latest', async () => {
  const p = makePage();
  p.send({ type: 'setSink', label: 'Speakers' });
  await p.settle();
  p.send({ type: 'setSink', label: '' });
  await p.settle();
  const later = new p.window.HTMLMediaElement();
  later.sinkId = 'site-own-picker';
  await later.play();
  assert.deepEqual(later.calls, [], 'a site-chosen sink is not forced back to default');

  const q = makePage();
  const el = new q.window.HTMLMediaElement();
  q.domMedia.push(el);
  q.send({ type: 'setSink', label: 'Speakers', reqId: 'a' });
  q.send({ type: 'setSink', label: 'AirPods Pro', reqId: 'b' });
  await q.settle();
  assert.deepEqual(el.calls, ['site-hash-airpods']);
  const byReq = Object.fromEntries(q.statuses().map((s) => [s.reqId, s.status]));
  assert.deepEqual(byReq, { a: 'superseded', b: 'ok' });
});
