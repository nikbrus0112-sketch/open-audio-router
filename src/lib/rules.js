// Per-site routing rules. Rules are keyed by normalized hostname and store the
// device *label*, because Chrome hashes device IDs per origin: the same speaker
// has a different deviceId on every site, but the same label everywhere.

export function normalizeHost(host) {
  if (typeof host !== 'string') return '';
  return host.trim().toLowerCase().replace(/\.$/, '').replace(/^www\./, '');
}

// Returns the normalized host for a routable URL, or null for pages Chrome
// won't let extensions script (chrome://, the Web Store, extension pages...).
export function hostFromUrl(url) {
  if (!url) return null;
  let u;
  try {
    u = new URL(url);
  } catch {
    return null;
  }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
  if (u.hostname === 'chromewebstore.google.com' || u.hostname === 'chrome.google.com') return null;
  return normalizeHost(u.hostname) || null;
}

export function getRule(rules, host) {
  if (!rules || !host) return null;
  return rules[normalizeHost(host)] || null;
}

// Returns a new rules object. A null/empty label means "system default",
// which is stored as no rule at all.
export function setRule(rules, host, label, now = Date.now()) {
  const key = normalizeHost(host);
  const next = { ...(rules || {}) };
  if (!key) return next;
  if (label === null || label === undefined || label === '') {
    delete next[key];
  } else {
    next[key] = { label, updatedAt: now };
  }
  return next;
}

export function listRules(rules) {
  return Object.entries(rules || {})
    .map(([host, r]) => ({ host, label: r.label, updatedAt: r.updatedAt || 0 }))
    .sort((a, b) => a.host.localeCompare(b.host));
}
