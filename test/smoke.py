"""Headless Chrome smoke test: loads the unpacked extension and checks that
  1. the service worker starts and the popup/options/setup pages load with no errors,
  2. page-hook runs in the page's MAIN world (AudioContext patched),
  3. a saved site rule flows storage -> bridge -> page-hook -> background status.
Real audio output can't be checked headless; see plan stage 3/4 human checks.

Usage: python3 test/smoke.py   (needs Chrome/Chromium that honours --load-extension)
Env: CHROME=/path/to/chrome to override the browser.
"""
import json, os, shutil, sys, tempfile, threading, time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "test" / "fixtures"
CHROME = os.environ.get("CHROME") or shutil.which("google-chrome") or shutil.which("chromium")

failures = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + (f" — {detail}" if detail else ""))
    if not cond:
        failures.append(name)

class Quiet(SimpleHTTPRequestHandler):
    def log_message(self, *a): pass

server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Quiet, directory=str(FIXTURES)))
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_address[1]}"

EXT_ID = "dfjogmehimmddiedhjdmpeapcabippbg"  # fixed by manifest.json's "key"
profile = tempfile.mkdtemp(prefix="oar-smoke-")
# Fake Mac-app host (stage 17.1). Chromium looks for per-user hosts in <user-data-dir>/NativeMessagingHosts.
host_log = os.path.join(profile, "fake-host.log")
os.makedirs(os.path.join(profile, "NativeMessagingHosts"))
with open(os.path.join(profile, "NativeMessagingHosts", "com.openaudiorouter.bridge.json"), "w") as f:
    json.dump({"name": "com.openaudiorouter.bridge", "description": "smoke fake host", "type": "stdio",
               "path": str(FIXTURES / "fake_host.py"), "allowed_origins": [f"chrome-extension://{EXT_ID}/"]}, f)
def host_messages():
    try:
        return [json.loads(l) for l in open(host_log)]
    except FileNotFoundError:
        return []
with sync_playwright() as p:
    ctx = p.chromium.launch_persistent_context(
        profile,
        executable_path=CHROME,
        env={**os.environ, "OAR_FAKE_HOST_LOG": host_log, "OAR_FAKE_HOST_LABEL": "Fake Audio Output 2"},
        headless=False,
        args=[
            "--headless=new",
            f"--disable-extensions-except={ROOT}",
            f"--load-extension={ROOT}",
            "--use-fake-ui-for-media-stream",
            "--use-fake-device-for-media-stream",
            "--autoplay-policy=no-user-gesture-required",
            "--mute-audio",  # self-test oscillator and test tones must not reach real speakers
        ],
    )
    errors = []
    def watch(page, name):
        page.on("pageerror", lambda e: errors.append(f"{name}: {e}"))
        page.on("console", lambda m: m.type == "error" and errors.append(f"{name}: {m.text}"))

    sw = ctx.service_workers[0] if ctx.service_workers else ctx.wait_for_event("serviceworker", timeout=15000)
    ext_id = sw.url.split("/")[2]
    check("service worker started", sw.url.endswith("/src/background.js"), sw.url)
    # The offscreen engine is created here, first, with the test-only flag (stage 9.2).
    # The extension itself always creates it without the flag.
    sw.evaluate("""() => chrome.offscreen.createDocument({ url: 'src/offscreen/offscreen.html?selftest=1', reasons: ['USER_MEDIA'], justification: 'smoke' })""")

    for name, path in [("popup", "src/popup/popup.html"), ("options", "src/options/options.html"), ("setup", "src/setup/setup.html")]:
        pg = ctx.new_page(); watch(pg, name)
        pg.goto(f"chrome-extension://{ext_id}/{path}")
        pg.wait_for_load_state("load"); time.sleep(0.8)
        check(f"{name} page renders", pg.locator("h1").count() > 0)
        if name == "popup":
            # Opened as a tab, the popup's "active tab" is itself: a chrome-extension:// page
            pg.wait_for_function("document.querySelector('.this-tab .pill')?.textContent === 'Unavailable'", timeout=5000)
            live = pg.evaluate("[...document.querySelectorAll('.this-tab select, .this-tab input, .this-tab button')].filter(e => !e.disabled).length")
            check("popup marks chrome-extension page as unroutable", live == 0 and "change where this page plays" in pg.locator(".this-tab .status").inner_text(),
                  f"enabled controls={live}")
        if name == "setup":
            pg.click("#grant"); time.sleep(1.0)
            check("setup grant flow completes", pg.locator("#result").inner_text() != "", pg.locator("#result").inner_text())
        pg.close()

    # Saved rule for the fixture host, pointing at a device that doesn't exist
    sw.evaluate("""() => chrome.storage.local.set({ siteRules: { '127.0.0.1': { label: 'No Such Device 9000', updatedAt: 1 } } })""")
    page = ctx.new_page(); watch(page, "fixture")
    page.goto(f"{base}/page.html"); page.wait_for_load_state("load")
    check("page-hook ran in MAIN world", page.evaluate("window.__oarHooked === true"))
    check("AudioContext patched (instanceof preserved)",
          page.evaluate("window.fixture.ctx instanceof AudioContext && AudioContext.name === 'AudioContext' && AudioContext.toString().includes('class')"))

    status = None
    for _ in range(40):
        st = sw.evaluate("() => chrome.storage.session.get('siteStatus').then(r => r.siteStatus || {})")
        if st:
            status = next(iter(st.values()))
            break
        time.sleep(0.25)
    check("bridge -> page-hook -> background status round trip",
          status is not None and status.get("host") == "127.0.0.1" and status.get("status") in ("not-found", "needs-permission"),
          json.dumps(status))

    # Removing the rule resets the page to the default output
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")
    time.sleep(1.0)
    st = sw.evaluate("() => chrome.storage.session.get('siteStatus').then(r => r.siteStatus || {})")
    check("forgetting the rule resets page to default", any(v.get("status") == "default" for v in st.values()), json.dumps(st))

    # Real routing to one of Chrome's fake output devices (mic auto-granted by flag)
    devices = sw.evaluate("() => chrome.storage.local.get('devices').then(r => r.devices || [])")
    if devices:
        target = devices[-1]["label"]
        sw.evaluate("(l) => chrome.storage.local.set({ siteRules: { '127.0.0.1': { label: l, updatedAt: 2 } } })", target)
        page.evaluate("navigator.mediaDevices.getUserMedia({audio:true}).then(s => s.getTracks().forEach(t => t.stop()))")
        tab_id = sw.evaluate("() => chrome.tabs.query({}).then(ts => ts.find(t => t.url.includes('/page.html')).id)")
        r = sw.evaluate("(id) => chrome.tabs.sendMessage(id, { target: 'content', type: 'apply' }, { frameId: 0 })", tab_id)
        sinks = page.evaluate("[document.getElementById('a').sinkId, window.fixture.ctx.sinkId]")
        check(f"site mode routes <audio> and AudioContext to '{target}'",
              r.get("status") == "ok" and all(isinstance(x, str) and x not in ("", "default") for x in sinks),
              f"status={r.get('status')} sinks={sinks}")
        badge = sw.evaluate("(id) => chrome.action.getBadgeText({ tabId: id })", tab_id)
        colour = sw.evaluate("(id) => chrome.action.getBadgeBackgroundColor({ tabId: id })", tab_id)
        check("badge shows ON for a routed site", badge == "ON", repr(badge))
        check("badge colour matches the Remembered pill (green)", colour[:3] == [0x1a, 0x75, 0x30], repr(colour))
        sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")
    else:
        check("fake output devices available", False, "setup cached no devices")

    # Settings (stage 11.2): search, inline device change, forget + undo
    sw.evaluate("""() => chrome.storage.local.set({ siteRules: {
        'a.example': { label: 'Fake Audio Output 1', updatedAt: 1 },
        'b.example': { label: 'Fake Audio Output 2', updatedAt: 1 },
        'music.example': { label: 'Fake Audio Output 1', updatedAt: 1 } } })""")
    ss = ctx.new_page(); watch(ss, "settings-sites")
    ss.goto(f"chrome-extension://{ext_id}/src/options/options.html#sites")
    ss.wait_for_function("document.querySelectorAll('#rules > li').length === 3", timeout=5000)
    visible_rows = lambda: ss.evaluate("[...document.querySelectorAll('#rules > li')].filter(li => li.offsetParent).map(li => li.dataset.host)")
    ss.fill("#site-search", "mus")
    found = visible_rows()
    ss.fill("#site-search", "zzz")
    none_kind = ss.evaluate("(() => { const e = document.getElementById('rules-empty'); return e.hidden ? null : e.dataset.kind; })()")
    ss.fill("#site-search", "mus")
    check("settings sites: search", found == ["music.example"] and none_kind == "no-matches", f"'mus' -> {found}, 'zzz' -> {none_kind}")
    ss.select_option('#rules > li[data-host="music.example"] select', "Fake Audio Output 2")
    rules = None
    for _ in range(20):
        rules = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => r.siteRules || {})")
        if rules.get("music.example", {}).get("label") == "Fake Audio Output 2": break
        time.sleep(0.25)
    check("settings sites: inline device change", rules.get("music.example", {}).get("label") == "Fake Audio Output 2", json.dumps(rules.get("music.example")))
    ss.fill("#site-search", "")
    ss.click('#rules button[data-host="a.example"]')
    after_forget = None
    for _ in range(20):
        after_forget = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => Object.keys(r.siteRules || {}).sort())")
        if len(after_forget) == 2: break
        time.sleep(0.25)
    toast = ss.locator(".toast").inner_text() if ss.locator(".toast").is_visible() else None
    focus_after_forget = ss.evaluate("document.activeElement && document.activeElement.id")
    ss.click("#undo")
    restored = None
    for _ in range(20):
        restored = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => r.siteRules || {})")
        if len(restored) == 3: break
        time.sleep(0.25)
    ss.wait_for_timeout(300)
    focus_after_undo = ss.evaluate("document.activeElement && document.activeElement.dataset.host")
    check("settings sites: focus follows forget and undo", focus_after_forget == "undo" and focus_after_undo == "a.example",
          f"after forget: #{focus_after_forget}, after undo: {focus_after_undo}")
    # Two forgets inside one toast: Undo brings both back
    ss.click('#rules button[data-host="a.example"]'); ss.wait_for_timeout(300)
    ss.click('#rules button[data-host="b.example"]'); ss.wait_for_timeout(300)
    toast2 = ss.locator(".toast-text").inner_text()
    ss.click("#undo")
    both = None
    for _ in range(20):
        both = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => r.siteRules || {})")
        if len(both) == 3: break
        time.sleep(0.25)
    check("settings sites: undo after two forgets restores both", toast2 == "Forgot 2 sites" and both.get("a.example", {}).get("label") == "Fake Audio Output 1" and both.get("b.example", {}).get("label") == "Fake Audio Output 2",
          f"toast={toast2!r} rules={json.dumps(both)}")
    bad = ss.evaluate("() => chrome.runtime.sendMessage({ type: 'setRule', host: 'https://x.example/path', label: 'X' })")
    check("setRule rejects a URL as host", bad and bad.get("ok") is False, json.dumps(bad))
    check("settings sites: forget + undo",
          after_forget == ["b.example", "music.example"] and toast and "a.example" in toast and len(restored) == 3 and restored.get("a.example", {}).get("label") == "Fake Audio Output 1",
          f"after forget={after_forget} toast={toast!r} after undo={sorted(restored)} a.example={json.dumps(restored.get('a.example'))}")
    ss.close()
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")

    # Popup mixer (stage 10.2) pointed at a fixture tab via ?tab=
    fx = ctx.new_page(); watch(fx, "popup-fixture"); fx.goto(f"{base}/page.html?popup")
    fx.evaluate("navigator.mediaDevices.getUserMedia({audio:true}).then(s => s.getTracks().forEach(t => t.stop()))")
    fx_id = sw.evaluate("() => chrome.tabs.query({}).then(ts => ts.find(t => t.url.endsWith('page.html?popup')).id)")
    pop = ctx.new_page(); watch(pop, "popup-mixer")
    pop.goto(f"chrome-extension://{ext_id}/src/popup/popup.html?tab={fx_id}")
    try:
        pop.wait_for_function("document.querySelector('.tab-host')?.textContent === '127.0.0.1' && document.querySelectorAll('#device option').length > 2", timeout=5000)
        shown = True
    except Exception:
        shown = False
    check("popup mixer: shows this tab", shown, pop.locator(".tab-line").inner_text() if pop.locator(".tab-line").count() else "no card")
    # Record the menu's value every frame: it must not snap back to the old device while the push is in flight
    pop.evaluate("""() => { window.__vals = []; const t0 = performance.now();
        const tick = () => { window.__vals.push(document.getElementById('device').value); if (performance.now() - t0 < 900) requestAnimationFrame(tick); };
        requestAnimationFrame(tick); }""")
    pop.select_option("#device", "Fake Audio Output 2")
    time.sleep(1.0)
    vals = pop.evaluate("window.__vals")
    after = vals[vals.index("Fake Audio Output 2"):] if "Fake Audio Output 2" in vals else []
    check("popup mixer: device menu doesn't snap back", bool(after) and set(after) == {"Fake Audio Output 2"},
          f"{len(vals)} frames, values after change: {sorted(set(after))}")
    rule = sink = pill = None
    for _ in range(40):
        rule = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => (r.siteRules || {})['127.0.0.1'] || null)")
        sink = fx.evaluate("document.getElementById('a').sinkId")
        pill = pop.locator(".this-tab .pill").inner_text()
        if rule and rule.get("label") == "Fake Audio Output 2" and sink not in ("", "default") and pill == "Remembered": break
        time.sleep(0.25)
    check("popup mixer: device change saves rule", bool(rule) and rule.get("label") == "Fake Audio Output 2" and sink not in ("", "default"),
          f"rule={json.dumps(rule)} sinkId={sink!r}")
    check("popup mixer: pill shows Remembered", pill == "Remembered", repr(pill))
    # Pretend the tab is captured and feed the engine a self-test oscillator under its id,
    # so the popup's meter loop polls real levels for 2 s.
    sw.evaluate("(id) => chrome.storage.session.set({ forced: { [id]: { label: 'Fake Audio Output 2', percent: 100 } } })", fx_id)
    sw.evaluate("(id) => chrome.runtime.sendMessage({ target: 'offscreen', type: 'selfTest', tabId: id, amplitude: 0.5, percent: 100 })", fx_id)
    pop_errs_before = len([e for e in errors if e.startswith("popup-mixer:")])
    time.sleep(2.0)
    level = pop.evaluate("parseFloat(getComputedStyle(document.querySelector('.this-tab .meter')).getPropertyValue('--level')) || 0")
    pop_errs = [e for e in errors if e.startswith("popup-mixer:")][pop_errs_before:]
    check("popup mixer: no errors while metering", not pop_errs and level > 0.5, f"meter level={level:.2f}; " + "; ".join(pop_errs[:3]))
    # Volume on a captured tab answers fast (before the worker's push): the slider must not jump back
    pop.evaluate("""() => { window.__vals = []; const t0 = performance.now();
        const tick = () => { window.__vals.push(document.getElementById('volume').value); if (performance.now() - t0 < 900) requestAnimationFrame(tick); };
        requestAnimationFrame(tick); }""")
    pop.fill("#volume", "200")
    time.sleep(1.0)
    vals = pop.evaluate("window.__vals")
    after = vals[vals.index("200"):] if "200" in vals else []
    stored = sw.evaluate("(id) => chrome.storage.session.get('forced').then(r => (r.forced || {})[id] || null)", fx_id)
    check("popup mixer: volume slider doesn't snap back", bool(after) and set(after) == {"200"} and stored and stored.get("percent") == 200,
          f"{len(vals)} frames, values after change: {sorted(set(after))}, stored={json.dumps(stored)}")
    sw.evaluate("(id) => chrome.runtime.sendMessage({ target: 'offscreen', type: 'stop', tabId: id })", fx_id)
    sw.evaluate("() => Promise.all([chrome.storage.session.set({ forced: {} }), chrome.storage.local.set({ siteRules: {} })])")
    pop.close(); fx.close()

    # Settings (stage 11.1): devices pane with test tones, hash routing
    st = ctx.new_page(); watch(st, "settings")
    st.goto(f"chrome-extension://{ext_id}/src/options/options.html#devices")
    st.wait_for_function("document.documentElement.dataset.ready === '1'", timeout=5000)
    names = st.locator("#device-list .row-main").all_inner_texts()
    st.evaluate("""() => { window.__states = []; const t0 = performance.now();
        const btn = [...document.querySelectorAll('#device-list .row')].find(r => r.textContent.includes('Fake Audio Output 2')).querySelector('.test-btn');
        new MutationObserver(() => window.__states.push([Math.round(performance.now() - t0), btn.dataset.state])).observe(btn, { attributes: true, attributeFilter: ['data-state'] });
        window.__t0 = t0; }""")
    st.locator("#device-list .row", has_text="Fake Audio Output 2").locator(".test-btn").click()
    time.sleep(2.0)
    states = st.evaluate("window.__states")
    seq = [x[1] for x in states]
    idle_at = next((t for t, v in states if v == "idle"), None)
    playing_at = next((t for t, v in states if v == "playing"), None)
    tone_ms = (idle_at - playing_at) if idle_at is not None and playing_at is not None else 0
    st_errs = [e for e in errors if e.startswith("settings:")]
    check("settings devices: list + test tone",
          "Fake Audio Output 1" in names and "Fake Audio Output 2" in names and seq[:1] == ["playing"] and "idle" in seq and idle_at is not None and idle_at < 2000 and tone_ms >= 700 and not st_errs,
          f"devices={names} states={states} tone {tone_ms} ms errors={st_errs[:2]}")
    st.evaluate("location.hash = '#about'")
    st.wait_for_timeout(200)
    about = st.evaluate("[...document.querySelectorAll('.pane')].filter(p => !p.hidden).map(p => p.id)")
    st.go_back(); st.wait_for_timeout(200)
    back = st.evaluate("[...document.querySelectorAll('.pane')].filter(p => !p.hidden).map(p => p.id)")
    check("settings routing", about == ["pane-about"] and back == ["pane-devices"], f"#about -> {about}, back -> {back}")
    # Shortcuts and About (stage 11.3)
    st.evaluate("location.hash = '#shortcuts'"); st.wait_for_timeout(200)
    cmds = st.evaluate("""[...document.querySelectorAll('#shortcut-list > li')].filter(li => li.offsetParent).map(li => ({
        name: li.dataset.command, keys: [...li.querySelectorAll('kbd')].map(k => k.textContent).join(''),
        text: li.textContent }))""")
    # Chrome may leave suggested keys unassigned (it does on Linux CI), so compare with what Chrome reports.
    actual = st.evaluate("chrome.commands.getAll().then(cs => Object.fromEntries(cs.filter(c => c.name.indexOf('_') !== 0).map(c => [c.name, (c.shortcut || '').split('+').join('')])))")
    byname = {c["name"]: c["keys"] for c in cmds}
    unset_ok = all(c["keys"] or "Not set" in c["text"] for c in cmds)
    check("settings shortcuts", set(byname) == {"force-route", "cycle-device"} and byname == actual and unset_ok
          and all(not actual[n] or actual[n].endswith(k) for n, k in (("force-route", "R"), ("cycle-device", "D"))),
          f"shown {json.dumps(byname)}, chrome {json.dumps(actual)}")
    st.evaluate("location.hash = '#about'"); st.wait_for_timeout(200)
    version = st.locator("#version").inner_text()
    manifest_version = json.loads((ROOT / "manifest.json").read_text())["version"]
    check("settings about version", version == manifest_version and st.locator("#pane-about").is_visible(), f"shown {version!r}, manifest {manifest_version!r}")
    st.close()

    # Settings page lists saved sites and "Forget" removes one
    sw.evaluate("""() => chrome.storage.local.set({ siteRules: {
        'a.example': { label: 'Fake Audio Output 1', updatedAt: 3 },
        'b.example': { label: 'Fake Audio Output 2', updatedAt: 3 } } })""")
    opt = ctx.new_page(); watch(opt, "options-forget")
    opt.goto(f"chrome-extension://{ext_id}/src/options/options.html#sites")
    rows = opt.locator("#rules > li")
    rows.nth(1).wait_for(timeout=5000)
    before = rows.count()
    opt.locator("#rules button", has_text="Forget").first.click()
    for _ in range(20):
        if rows.count() == 1: break
        time.sleep(0.25)
    left = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => Object.keys(r.siteRules || {}))")
    check("settings page forgets a saved site", before == 2 and rows.count() == 1 and left == ["b.example"],
          f"rows {before} -> {rows.count()}, siteRules={left}")
    opt.close()
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")

    # Mixer port (stage 8): two fixture tabs, a rule, then one tab closed
    tab_a = ctx.new_page(); watch(tab_a, "mixer-a"); tab_a.goto(f"{base}/page.html?a")
    tab_b = ctx.new_page(); watch(tab_b, "mixer-b"); tab_b.goto(f"{base}/page.html?b")
    ids = sw.evaluate("""() => chrome.tabs.query({}).then(ts => [
        ts.find(t => t.url.endsWith('page.html?a')).id, ts.find(t => t.url.endsWith('page.html?b')).id])""")
    a_id, b_id = ids
    # B was "heard" a moment ago (headless has no audio hardware, so audible never flips here)
    sw.evaluate("(id) => chrome.storage.session.set({ recent: { [id]: Date.now() } })", b_id)
    mix = ctx.new_page(); watch(mix, "mixer-port")
    mix.goto(f"chrome-extension://{ext_id}/src/setup/setup.html")
    mix.evaluate("""(tabId) => {
        window.__msgs = [];
        window.__port = chrome.runtime.connect({ name: 'mixer' });
        window.__port.onMessage.addListener((m) => window.__msgs.push({ at: Date.now(), m }));
        window.__port.postMessage({ type: 'hello', tabId });
    }""", a_id)
    def wait_msg(pred, since, timeout=1.0):
        end = time.time() + timeout
        while time.time() < end:
            hit = mix.evaluate("([since]) => window.__msgs.filter(x => x.at >= since).map(x => ({ at: x.at, m: x.m }))", [since])
            for x in hit:
                if pred(x["m"]): return x
            time.sleep(0.05)
        return None
    now_ms = lambda: mix.evaluate("Date.now()")
    t0 = now_ms()
    first = wait_msg(lambda m: m.get("type") == "mixer", 0, timeout=2.0)
    rows = (first or {}).get("m", {}).get("rows", [])
    check("mixer port: initial state",
          [r["tabId"] for r in rows] == [a_id, b_id] and rows[0]["isActive"] and rows[0]["mode"] == "default",
          json.dumps([(r["tabId"], r["mode"]) for r in rows]))
    t0 = now_ms()
    sw.evaluate("() => chrome.storage.local.set({ siteRules: { '127.0.0.1': { label: 'Fake Audio Output 2', updatedAt: 5 } } })")
    hit = wait_msg(lambda m: any(r["tabId"] == a_id and r["mode"] == "remembered" and r["label"] == "Fake Audio Output 2" for r in m["rows"]), t0)
    check("mixer port: rule change pushed", hit is not None, f"after {hit['at'] - t0} ms" if hit else "no message within 1 s")
    t0 = now_ms()
    tab_b.close()
    hit = wait_msg(lambda m: b_id not in [r["tabId"] for r in m["rows"]] and a_id in [r["tabId"] for r in m["rows"]], t0)
    check("mixer port: closed tab removed", hit is not None, f"after {hit['at'] - t0} ms" if hit else "no message within 1 s")
    time.sleep(0.3)
    t0 = now_ms()
    sw.evaluate("""async () => { for (let i = 0; i < 10; i++) await chrome.storage.local.set({ siteRules: { '127.0.0.1': { label: 'Fake Audio Output 2', updatedAt: 100 + i } } }); }""")
    time.sleep(1.0)
    n = mix.evaluate("(since) => window.__msgs.filter(x => x.at >= since).length", t0)
    check("mixer port: no push storm (10 rapid writes)", 1 <= n <= 3, f"{n} messages")
    # A tab heard 59.5 s ago is listed, then drops off when its minute is up with no other change
    tab_c = ctx.new_page(); watch(tab_c, "mixer-c"); tab_c.goto(f"{base}/page.html?c")
    c_id = sw.evaluate("() => chrome.tabs.query({}).then(ts => ts.find(t => t.url.endsWith('page.html?c')).id)")
    t0 = now_ms()
    sw.evaluate("(id) => chrome.storage.session.set({ recent: { [id]: Date.now() - 59500 } })", c_id)
    listed = wait_msg(lambda m: c_id in [r["tabId"] for r in m["rows"]], t0)
    gone = wait_msg(lambda m: c_id not in [r["tabId"] for r in m["rows"]], (listed or {}).get("at", t0) + 1, timeout=2.0)
    check("mixer port: quiet tab drops off after 60 s", listed is not None and gone is not None,
          f"listed={listed is not None} dropped after {gone['at'] - listed['at']} ms" if listed and gone else f"listed={listed is not None} gone={gone is not None}")
    mix.close(); tab_a.close(); tab_c.close()
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")

    # Offscreen engine (created at the start of this run) answers
    res = sw.evaluate("() => chrome.runtime.sendMessage({ target: 'offscreen', type: 'list' })")
    check("offscreen engine responds", bool(res and res.get("ok")) and res.get("sessions") == [], json.dumps(res))
    # Offscreen documents only get chrome.runtime; any other chrome.* call makes this reply ok:false
    res = sw.evaluate("() => chrome.runtime.sendMessage({ target: 'offscreen', type: 'enumerate' })")
    check("offscreen engine can list devices (no unavailable APIs)",
          bool(res and res.get("ok")) and len(res.get("devices") or []) >= 1, json.dumps(res))

    # Level meters (stage 9): oscillator session through the capture gain -> analyser path
    off = lambda msg: sw.evaluate("(m) => chrome.runtime.sendMessage(Object.assign({ target: 'offscreen' }, m))", msg)
    res = off({"type": "levels"})
    check("levels: empty", bool(res and res.get("ok")) and res.get("levels") == {}, json.dumps(res))
    TID = 999001
    res = off({"type": "selfTest", "tabId": TID, "amplitude": 0.5, "percent": 100})
    time.sleep(0.4)
    lv = (off({"type": "levels"}) or {}).get("levels", {}).get(str(TID))
    r1 = lv and lv["rms"]
    check("levels: oscillator rms", bool(r1) and abs(r1 - 0.3536) <= 0.0354, f"selfTest={json.dumps(res)} levels={json.dumps(lv)}")
    off({"type": "setVolume", "tabId": TID, "percent": 200})
    time.sleep(0.4)
    lv2 = (off({"type": "levels"}) or {}).get("levels", {}).get(str(TID))
    r2 = lv2 and lv2["rms"]
    check("levels: gain applied", bool(r1 and r2) and 1.8 <= r2 / r1 <= 2.2, f"rms {r1} -> {r2}")
    off({"type": "stop", "tabId": TID})
    res = off({"type": "levels"})
    check("levels: cleared on stop", bool(res and res.get("ok")) and str(TID) not in res.get("levels", {}), json.dumps(res))

    # Mac app bridge (stage 17.1) against the fake native host
    check("extension ID is the stable one from the manifest key", ext_id == EXT_ID, ext_id)
    msgs = host_messages()
    start = next((m["at"] for m in msgs if m.get("event") == "start"), None)
    first_mixer = next((m["at"] for m in msgs if m.get("msg", {}).get("type") == "mixer"), None)
    check("bridge: mixer pushed", start is not None and first_mixer is not None and first_mixer - start <= 1.0,
          f"first mixer {first_mixer - start:.3f} s after the host started" if start and first_mixer else f"{len(msgs)} host log lines")
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")
    bt = ctx.new_page(); watch(bt, "bridge-test")
    bt.goto(f"{base}/page.html?bridge"); bt.wait_for_load_state("load")
    bt.evaluate("document.title = 'bridge-test'")
    reply, rule = None, None
    for _ in range(40):
        reply = next((m["msg"] for m in host_messages() if m.get("msg", {}).get("id") == 1), None)
        rule = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => (r.siteRules || {})['127.0.0.1'] || null)")
        if reply and rule:
            break
        time.sleep(0.25)
    check("bridge: command handled", bool(reply and reply.get("ok")) and bool(rule) and rule.get("label") == "Fake Audio Output 2",
          f"reply={json.dumps(reply)} rule={json.dumps(rule)}")
    bt.close()
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")

    real_errors = [e for e in errors if "favicon" not in e]
    check("no console/page errors", not real_errors, "; ".join(real_errors[:5]))
    ctx.close()

    # Same extension loaded from another folder with no native host installed:
    # same ID (manifest key), and the bridge stays quiet.
    copy = tempfile.mkdtemp(prefix="oar-copy-")
    shutil.copytree(ROOT, os.path.join(copy, "ext"), ignore=shutil.ignore_patterns(".git", "mac", "dist", "node_modules", "test", "__pycache__"))
    profile2 = tempfile.mkdtemp(prefix="oar-smoke2-")
    ctx2 = p.chromium.launch_persistent_context(profile2, executable_path=CHROME, headless=False, args=[
        "--headless=new", f"--disable-extensions-except={copy}/ext", f"--load-extension={copy}/ext", "--mute-audio"])
    errors2 = []
    ctx2.on("weberror", lambda e: errors2.append(str(e.error)))
    sw2 = ctx2.service_workers[0] if ctx2.service_workers else ctx2.wait_for_event("serviceworker", timeout=15000)
    check("extension ID is stable across folders", sw2.url.split("/")[2] == EXT_ID, sw2.url)
    st = None
    for _ in range(20):
        st = sw2.evaluate("() => ({ status: self.__oarBridge.status, lastError: self.__oarBridge.lastError })")
        if st["status"] != "connected":
            break
        time.sleep(0.25)
    check("bridge: silent without host", st["status"] == "no-host" and not errors2, f"{json.dumps(st)} errors={errors2}")
    ctx2.close()
    shutil.rmtree(copy, ignore_errors=True); shutil.rmtree(profile2, ignore_errors=True)

server.shutdown()
shutil.rmtree(profile, ignore_errors=True)
print(f"\n{'ALL PASS' if not failures else f'{len(failures)} FAILED'}")
sys.exit(1 if failures else 0)
