// Pure mixer model: turns raw browser state into the ordered list of popup rows.
// No chrome.* here; the service worker gathers the inputs.
import { hostFromUrl, getRule } from './rules.js';
import { findDevice } from './devices.js';
import { DEFAULT_PERCENT } from './volume.js';

export const RECENT_MS = 60_000; // a tab stays listed this long after it goes quiet

// tabs: chrome.tabs.Tab[]; forced: { [tabId]: { label, percent } } (capture sessions);
// rules: siteRules; siteStatus: { [tabId]: { status, label, host } }; recent: { [tabId]: last audible ms };
// devices: cached device choices (to flag labels that aren't connected), optional.
export function buildRows({ activeTabId, tabs = [], forced = {}, rules = {}, siteStatus = {}, recent = {}, devices = [], now = Date.now() }) {
  const lastHeard = (t) => (t.audible ? now : recent[t.id] || 0);
  const listed = (t) =>
    t.id === activeTabId || t.audible || !!forced[t.id] || (recent[t.id] && now - recent[t.id] < RECENT_MS);

  const rows = tabs.filter(listed).map((t) => {
    const host = hostFromUrl(t.url);
    const cap = forced[t.id];
    const rule = host ? getRule(rules, host) : null;
    const st = siteStatus[t.id];
    const status = st && host && st.host === host ? st.status : null; // stale reports from another site are ignored
    const isActive = t.id === activeTabId;
    const mode = cap ? 'captured' : !host ? 'unroutable' : rule ? 'remembered' : 'default';
    const label = cap ? cap.label || '' : rule ? rule.label : '';
    const capturable = !!host && (isActive || !!cap); // Chrome only grants capture for the clicked tab
    return {
      tabId: t.id,
      title: t.title || host || 'Untitled tab',
      host,
      isActive,
      audible: !!t.audible,
      mode,
      label,
      missing: !!label && devices.length > 0 && !findDevice(devices, label),
      percent: cap ? cap.percent ?? DEFAULT_PERCENT : DEFAULT_PERCENT,
      status,
      canCapture: capturable,
      canBoost: capturable,
    };
  });

  const heard = new Map(tabs.map((t) => [t.id, lastHeard(t)]));
  return rows.sort(
    (a, b) => b.isActive - a.isActive || heard.get(b.tabId) - heard.get(a.tabId) || a.tabId - b.tabId
  );
}
