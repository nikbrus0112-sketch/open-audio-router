// Per-tab volume for capture mode. 100% = unchanged, up to 300% boost.
export const MIN_PERCENT = 0;
export const MAX_PERCENT = 300;
export const DEFAULT_PERCENT = 100;

export function clampPercent(p) {
  const n = Number(p);
  if (!Number.isFinite(n)) return DEFAULT_PERCENT;
  return Math.round(Math.min(MAX_PERCENT, Math.max(MIN_PERCENT, n)));
}

export function percentToGain(p) {
  return clampPercent(p) / 100;
}
