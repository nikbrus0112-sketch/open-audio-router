// Output-device helpers. The empty-string label means "system default".
// Keep normalizeLabel/findDevice in sync with the copy in src/content/page-hook.js
// (test/page-hook.test.js exercises that copy).

export const DEFAULT_LABEL = '';
const PSEUDO_IDS = new Set(['default', 'communications']);

export function normalizeLabel(label) {
  return String(label || '')
    .trim()
    .toLowerCase()
    .replace(/^(default|communications)\s*-\s*/, '')
    .replace(/\s+/g, ' ');
}

// Real, selectable output devices: drops Chrome's "default"/"communications"
// pseudo entries and duplicate labels, keeps enumeration order.
export function listChoices(devices) {
  const seen = new Set();
  const out = [];
  for (const d of devices || []) {
    if (d.kind && d.kind !== 'audiooutput') continue;
    if (PSEUDO_IDS.has(d.deviceId)) continue;
    if (!d.label) continue;
    // ponytail: two devices with the same name collapse into one (devices are keyed by label); add " (2)" suffixes in both matchers if users hit it
    if (seen.has(d.label)) continue;
    seen.add(d.label);
    out.push({ deviceId: d.deviceId, label: d.label });
  }
  return out;
}

export function labelsHidden(devices) {
  const outs = (devices || []).filter((d) => !d.kind || d.kind === 'audiooutput');
  return outs.length > 0 && outs.every((d) => !d.label);
}

// Find a device by label: exact match first, then a normalized match
// (case, whitespace, "Default - " prefix).
export function findDevice(devices, label) {
  if (!label) return null;
  const outs = (devices || []).filter(
    (d) => (!d.kind || d.kind === 'audiooutput') && !PSEUDO_IDS.has(d.deviceId)
  );
  const exact = outs.find((d) => d.label === label);
  if (exact) return exact;
  const want = normalizeLabel(label);
  return outs.find((d) => normalizeLabel(d.label) === want) || null;
}

// Cycle order: Default, then each device. Unknown current → first real device.
export function nextLabel(choices, current) {
  const labels = [DEFAULT_LABEL, ...choices.map((c) => c.label)];
  if (labels.length === 1) return DEFAULT_LABEL;
  const i = labels.indexOf(current || DEFAULT_LABEL);
  if (i === -1) return labels[1];
  return labels[(i + 1) % labels.length];
}

export function displayName(label) {
  return label ? label : 'System default';
}
