// Isolated-world content script, every frame. Reads the saved per-site rule
// and hands it to page-hook.js (MAIN world). Iframes follow the *top* page's
// rule, so an embedded YouTube player on example.com uses example.com's device.
(() => {
  'use strict';
  if (window.__oarBridge) return;
  window.__oarBridge = true;

  const normalizeHost = (h) => String(h || '').trim().toLowerCase().replace(/\.$/, '').replace(/^www\./, '');

  function topHost() {
    try {
      const anc = location.ancestorOrigins;
      if (anc && anc.length) return normalizeHost(new URL(anc[anc.length - 1]).hostname);
    } catch (_) {}
    return normalizeHost(location.hostname);
  }

  const host = topHost();
  const isTop = window === window.top;
  let reqSeq = 0;
  const pending = new Map(); // reqId -> resolve
  let lastLabel; // undefined = never sent

  function toPage(msg) {
    const reqId = `${Date.now()}-${++reqSeq}`;
    window.postMessage(Object.assign({ __oar: 'to-page', reqId }, msg), '*');
    return reqId;
  }

  function request(msg, timeoutMs = 8000) {
    return new Promise((resolve) => {
      const reqId = toPage(msg);
      pending.set(reqId, resolve);
      setTimeout(() => {
        if (pending.delete(reqId)) resolve({ status: 'error', detail: 'timeout' });
      }, timeoutMs);
    });
  }

  window.addEventListener('message', (e) => {
    if (e.source !== window) return;
    const d = e.data;
    if (!d || d.__oar !== 'to-ext' || d.type !== 'status') return;
    const done = d.reqId && pending.get(d.reqId);
    if (done) {
      pending.delete(d.reqId);
      done(d);
    }
    if (isTop && d.status !== 'superseded') {
      try {
        chrome.runtime.sendMessage({ type: 'siteStatus', host, status: d.status, label: d.label, detail: d.detail });
      } catch (_) {
        /* extension reloaded; ignore */
      }
    }
  });

  async function readLabel() {
    const { siteRules } = await chrome.storage.local.get('siteRules');
    const rule = siteRules && siteRules[host];
    return rule ? rule.label : '';
  }

  async function sync(force) {
    const label = await readLabel();
    // Leave untouched sites alone: only act when a rule exists or was removed.
    if (!force && label === '' && lastLabel === undefined) return null;
    lastLabel = label;
    return request({ type: 'setSink', label });
  }

  sync(false);

  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === 'local' && changes.siteRules) sync(false);
  });

  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg || msg.target !== 'content') return;
    if (msg.type === 'apply') {
      sync(true).then((r) => sendResponse(r || { status: 'default' }));
      return true;
    }
    if (msg.type === 'requestPermission') {
      request({ type: 'requestPermission' }, 60000).then(sendResponse);
      return true;
    }
  });
})();
