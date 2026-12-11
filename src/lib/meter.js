// Level-meter maths: analyser samples -> smooth 0..1 bar value and a peak marker.
export const FLOOR_DB = -60;
export const ATTACK_MS = 30;
export const RELEASE_MS = 300;
export const PEAK_HOLD_MS = 1000;
export const PEAK_DECAY_PER_S = 1; // bar units per second once the hold ends

export function rms(samples) {
  if (!samples || !samples.length) return 0;
  let sum = 0;
  for (let i = 0; i < samples.length; i++) sum += samples[i] * samples[i];
  return Math.sqrt(sum / samples.length);
}

export function toDbfs(r) {
  return r > 0 ? 20 * Math.log10(r) : -Infinity;
}

// -60 dBFS -> 0, 0 dBFS -> 1, clamped.
export function toBar(db) {
  if (!(db > FLOOR_DB)) return 0;
  return Math.min(1, (db - FLOOR_DB) / -FLOOR_DB);
}

// One-pole smoothing: rises with a ~30 ms time constant, falls with ~300 ms.
export function smooth(prev, next, dtMs) {
  const tau = next > prev ? ATTACK_MS : RELEASE_MS;
  return prev + (next - prev) * (1 - Math.exp(-Math.max(0, dtMs) / tau));
}

// Peak marker state { value, heldMs }: jumps up instantly, holds 1 s, then falls.
export function peakHold(prev, next, dtMs) {
  if (!prev || next >= prev.value) return { value: next, heldMs: 0 };
  const heldMs = prev.heldMs + dtMs;
  if (heldMs <= PEAK_HOLD_MS) return { value: prev.value, heldMs };
  const decayMs = Math.min(dtMs, heldMs - PEAK_HOLD_MS);
  return { value: Math.max(next, prev.value - (decayMs / 1000) * PEAK_DECAY_PER_S), heldMs };
}
