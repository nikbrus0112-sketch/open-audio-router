// "Capture mode" engine. Lives in an offscreen document (reason USER_MEDIA, so
// Chrome doesn't close it after 30s of silence). For each captured tab it
// plays the tab's audio through its own AudioContext pointed at the chosen
// device, with a gain node for volume boost. Capturing mutes the tab's own
// output, so this replay is the only thing the user hears.
import { findDevice, listChoices } from '../lib/devices.js';
import { percentToGain } from '../lib/volume.js';
import { rms } from '../lib/meter.js';

// tabId -> { stream, ctx, gain, analyser, label, percent }. Graph: source -> gain -> destination,
// with the analyser tapping the gain output so meters show the boosted level.
const sessions = new Map();

function addAnalyser(ctx, gain) {
  const analyser = ctx.createAnalyser();
  analyser.fftSize = 1024;
  gain.connect(analyser);
  return analyser;
}

async function enumerate() {
  const devices = await navigator.mediaDevices.enumerateDevices();
  const outs = devices.filter((d) => d.kind === 'audiooutput');
  const choices = listChoices(outs);
  // Offscreen documents only get chrome.runtime, so the service worker caches the list.
  if (choices.length) {
    chrome.runtime.sendMessage({ type: 'cacheDevices', devices: choices }).catch(() => {});
  }
  return outs;
}

async function sinkIdFor(label) {
  if (!label) return '';
  const outs = await enumerate();
  if (outs.length && outs.every((d) => !d.label)) {
    const err = new Error('Device names are hidden until setup is done');
    err.code = 'needs-setup';
    throw err;
  }
  const dev = findDevice(outs, label);
  if (!dev) {
    const err = new Error(`Device not found: ${label}`);
    err.code = 'not-found';
    throw err;
  }
  return dev.deviceId;
}

async function start({ tabId, streamId, label, percent }) {
  await stop({ tabId });
  // Resolve the device first so the tab never plays on the default output, even briefly.
  const sinkId = await sinkIdFor(label);
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: { mandatory: { chromeMediaSource: 'tab', chromeMediaSourceId: streamId } },
    video: false,
  });
  let ctx;
  try {
    ctx = new AudioContext({ latencyHint: 'interactive', sinkId });
  } catch (e) {
    stream.getTracks().forEach((t) => t.stop());
    throw e;
  }
  const source = ctx.createMediaStreamSource(stream);
  const gain = ctx.createGain();
  gain.gain.value = percentToGain(percent);
  source.connect(gain).connect(ctx.destination);
  const session = { stream, ctx, gain, analyser: addAnalyser(ctx, gain), label: label || '', percent };
  if (sessions.has(tabId)) await stop({ tabId }); // an overlapping start got here first
  sessions.set(tabId, session);
  for (const t of stream.getAudioTracks()) {
    t.addEventListener('ended', () => {
      if (sessions.get(tabId) === session) {
        stop({ tabId });
        chrome.runtime.sendMessage({ type: 'captureEnded', tabId }).catch(() => {});
      }
    });
  }
  if (ctx.state === 'suspended') await ctx.resume().catch(() => {});
  return { ok: true };
}

async function setDevice({ tabId, label }) {
  const s = sessions.get(tabId);
  if (!s) throw Object.assign(new Error('Tab is not captured'), { code: 'not-captured' });
  await s.ctx.setSinkId(await sinkIdFor(label));
  s.label = label || '';
  return { ok: true };
}

function setVolume({ tabId, percent }) {
  const s = sessions.get(tabId);
  if (!s) throw Object.assign(new Error('Tab is not captured'), { code: 'not-captured' });
  s.percent = percent;
  s.gain.gain.setTargetAtTime(percentToGain(percent), s.ctx.currentTime, 0.02);
  return { ok: true };
}

async function stop({ tabId }) {
  const s = sessions.get(tabId);
  if (!s) return { ok: true };
  sessions.delete(tabId);
  if (s.stream) s.stream.getTracks().forEach((t) => t.stop());
  await s.ctx.close().catch(() => {});
  return { ok: true };
}

function list() {
  return {
    ok: true,
    sessions: [...sessions.entries()].map(([tabId, s]) => ({
      tabId,
      label: s.label,
      percent: s.percent,
      sinkId: typeof s.ctx.sinkId === 'string' ? s.ctx.sinkId : '',
      gain: s.gain.gain.value,
      state: s.ctx.state,
    })),
  };
}

// Current RMS and peak (0..1, after the volume gain) of every session, for the popup's meters.
const buf = new Float32Array(1024);
function levels() {
  const out = {};
  for (const [tabId, s] of sessions) {
    s.analyser.getFloatTimeDomainData(buf);
    let peak = 0;
    for (let i = 0; i < buf.length; i++) peak = Math.max(peak, Math.abs(buf[i]));
    out[tabId] = { rms: rms(buf), peak };
  }
  return { ok: true, levels: out };
}

// Test-only: a session fed by an oscillator instead of a captured tab, through the
// same gain -> analyser path. Registered only when this document was created as
// offscreen.html?selftest=1, which only the smoke harness does (see stage9.md 9.2 Notes).
async function selfTest({ tabId, amplitude = 0.5, percent = 100 }) {
  await stop({ tabId });
  const ctx = new AudioContext();
  const osc = ctx.createOscillator();
  const amp = ctx.createGain();
  amp.gain.value = amplitude;
  const gain = ctx.createGain();
  gain.gain.value = percentToGain(percent);
  osc.connect(amp).connect(gain).connect(ctx.destination);
  osc.start();
  if (sessions.has(tabId)) await stop({ tabId }); // an overlapping call got here first
  sessions.set(tabId, { stream: null, ctx, gain, analyser: addAnalyser(ctx, gain), label: '', percent });
  if (ctx.state === 'suspended') await ctx.resume().catch(() => {});
  return { ok: true, state: ctx.state };
}

const handlers = { start, setDevice, setVolume, stop, list, levels, enumerate: async () => ({ ok: true, devices: listChoices(await enumerate()) }) };
if (new URLSearchParams(location.search).get('selftest') === '1') handlers.selfTest = selfTest;

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (!msg || msg.target !== 'offscreen') return;
  const fn = handlers[msg.type];
  if (!fn) return;
  Promise.resolve()
    .then(() => fn(msg))
    .then(sendResponse, (e) => sendResponse({ ok: false, code: e.code || e.name || 'error', error: String(e.message || e) }));
  return true;
});
