// Runs in the page's MAIN world at document_start, in every frame.
// "Site mode": routes every <audio>/<video> element and every AudioContext on
// the page to the chosen output with setSinkId(). Chrome only allows a
// non-default sink when the site has microphone permission, and only reveals
// device labels after that grant, so we resolve the saved *label* to this
// origin's deviceId here.
//
// Talks to bridge.js (isolated world) with window.postMessage:
//   in : { __oar: 'to-page', type: 'setSink', label, reqId }
//        { __oar: 'to-page', type: 'requestPermission', reqId }
//   out: { __oar: 'to-ext', type: 'status', status, label, reqId, detail }
// status: 'ok' | 'default' | 'needs-permission' | 'not-found' | 'error'
(() => {
  'use strict';
  if (window.__oarHooked) return;
  Object.defineProperty(window, '__oarHooked', { value: true });

  const md = navigator.mediaDevices;
  const state = { label: null, sinkId: null };
  const elements = new Set(); // WeakRef<HTMLMediaElement>
  const contexts = new Set(); // AudioContext

  // --- device matching (keep in sync with src/lib/devices.js) ---
  const PSEUDO = new Set(['default', 'communications']);
  const norm = (l) =>
    String(l || '').trim().toLowerCase().replace(/^(default|communications)\s*-\s*/, '').replace(/\s+/g, ' ');
  function findDevice(devices, label) {
    const outs = devices.filter((d) => d.kind === 'audiooutput' && !PSEUDO.has(d.deviceId));
    return outs.find((d) => d.label === label) || outs.find((d) => norm(d.label) === norm(label)) || null;
  }

  function post(msg) {
    try {
      window.postMessage(Object.assign({ __oar: 'to-ext' }, msg), '*');
    } catch (_) {}
  }

  // --- apply to media elements ---
  function track(el) {
    for (const ref of elements) if (ref.deref() === el) return;
    elements.add(new WeakRef(el));
  }

  function applyEl(el) {
    if (state.sinkId === null || typeof el.setSinkId !== 'function') return;
    if (el.sinkId === state.sinkId) return;
    el.setSinkId(state.sinkId).catch((e) => {
      if (el.sinkId !== state.sinkId) post({ type: 'status', status: 'error', label: state.label, detail: String(e && e.name) });
    });
  }

  function applyCtx(ctx) {
    if (state.sinkId === null || typeof ctx.setSinkId !== 'function') return;
    if (ctx.state === 'closed') return contexts.delete(ctx);
    const current = typeof ctx.sinkId === 'string' ? ctx.sinkId : '';
    if (current === state.sinkId) return;
    ctx.setSinkId(state.sinkId).catch(() => {});
  }

  function applyAll() {
    if (document.querySelectorAll) {
      for (const el of document.querySelectorAll('audio, video')) track(el);
    }
    for (const ref of [...elements]) {
      const el = ref.deref();
      if (!el) elements.delete(ref);
      else applyEl(el);
    }
    for (const ctx of contexts) applyCtx(ctx);
  }

  // Catch elements created later, detached, or inside shadow roots.
  const proto = window.HTMLMediaElement && window.HTMLMediaElement.prototype;
  if (proto && proto.play) {
    const nativePlay = proto.play;
    proto.play = function play() {
      track(this);
      applyEl(this);
      return nativePlay.apply(this, arguments);
    };
  }
  if (document.addEventListener) {
    document.addEventListener(
      'play',
      (e) => {
        const el = e.target;
        if (el && typeof el.setSinkId === 'function') {
          track(el);
          applyEl(el);
        }
      },
      true
    );
  }

  // Catch Web Audio (games, players that use AudioContext).
  const NativeAC = window.AudioContext;
  if (NativeAC && NativeAC.prototype && 'setSinkId' in NativeAC.prototype) {
    class AudioContext extends NativeAC {
      constructor(...args) {
        super(...args);
        contexts.add(this);
        this.addEventListener('statechange', () => {
          if (this.state === 'closed') contexts.delete(this);
        });
        applyCtx(this);
      }
    }
    window.AudioContext = AudioContext;
    if (window.webkitAudioContext === NativeAC) window.webkitAudioContext = AudioContext;
  }

  // --- resolve label → sinkId for this origin ---
  async function resolve(label) {
    if (!label) return { status: 'default', sinkId: '' };
    if (!md || !md.enumerateDevices) return { status: 'error', detail: 'no-mediaDevices' };
    const devices = await md.enumerateDevices();
    const outs = devices.filter((d) => d.kind === 'audiooutput');
    if (outs.length && outs.every((d) => !d.label)) return { status: 'needs-permission' };
    const dev = findDevice(devices, label);
    if (!dev) return { status: 'not-found' };
    return { status: 'ok', sinkId: dev.deviceId };
  }

  let seq = 0;
  async function setSink(label, reqId) {
    const my = ++seq;
    state.label = label || '';
    try {
      const r = await resolve(state.label);
      // A newer choice arrived while this one resolved: answer the request, change nothing.
      if (my !== seq) return post({ type: 'status', status: 'superseded', label: state.label, reqId });
      if (r.status === 'ok' || r.status === 'default') {
        state.sinkId = r.sinkId;
        applyAll();
        // Back to default: reset once, then stop touching the page so sites
        // with their own speaker picker (Meet, Discord) keep working.
        if (r.status === 'default') state.sinkId = null;
      }
      post({ type: 'status', status: r.status, label: state.label, reqId, detail: r.detail });
    } catch (e) {
      post({ type: 'status', status: 'error', label: state.label, reqId, detail: String(e && e.name) });
    }
  }

  async function requestPermission(reqId) {
    try {
      const stream = await md.getUserMedia({ audio: true });
      stream.getTracks().forEach((t) => t.stop());
    } catch (e) {
      post({ type: 'status', status: 'needs-permission', label: state.label, reqId, detail: String(e && e.name) });
      return;
    }
    await setSink(state.label, reqId);
  }

  if (md && md.addEventListener) {
    md.addEventListener('devicechange', () => {
      if (state.label) setSink(state.label);
    });
  }

  window.addEventListener('message', (e) => {
    if (e.source !== window) return;
    const d = e.data;
    if (!d || d.__oar !== 'to-page') return;
    if (d.type === 'setSink') setSink(d.label, d.reqId);
    else if (d.type === 'requestPermission') requestPermission(d.reqId);
  });
})();
