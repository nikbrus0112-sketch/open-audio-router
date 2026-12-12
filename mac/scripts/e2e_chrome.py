"""End to end on the Mac: Chrome for Testing (Playwright) with the extension and fake
devices → native host from the installed app → running app → oarctl.
Needs: mac/scripts/install.sh done, app built. Chrome runs muted.
  python3 mac/scripts/e2e_chrome.py"""
import json, os, shutil, subprocess, sys, tempfile, threading, time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from playwright.sync_api import sync_playwright

MAC = Path(__file__).resolve().parent.parent
ROOT = MAC.parent
OARCTL = str(MAC / "build" / "oarctl")
EXT_ID = "dfjogmehimmddiedhjdmpeapcabippbg"
CHROME = os.environ.get("CHROME") or next(Path.home().glob("Library/Caches/ms-playwright/chromium-*/chrome-mac*/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"))
fails = []

def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f" — {detail}" if detail else ""), flush=True)
    if not ok: fails.append(name)

def oar(*args):
    r = subprocess.run([OARCTL, *map(str, args)], capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stderr.strip())
    try: return json.loads(r.stdout)
    except ValueError: return r.stdout.strip()

def wait_for(pred, timeout, step=0.1):
    end = time.time() + timeout
    while time.time() < end:
        try:
            v = pred()
            if v: return v
        except Exception:
            pass
        time.sleep(step)
    return None

class Quiet(SimpleHTTPRequestHandler):
    def log_message(self, *a): pass

server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Quiet, directory=str(ROOT / "test" / "fixtures")))
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_address[1]}"

subprocess.run([str(MAC / "scripts" / "run-app.sh")], check=True, capture_output=True)
profile = tempfile.mkdtemp(prefix="oar-e2e-")
os.makedirs(f"{profile}/NativeMessagingHosts")
manifest = subprocess.run([str(MAC / "scripts" / "install.sh"), "--print-manifest"], capture_output=True, text=True, check=True).stdout
host_path = json.loads(manifest)["path"]
check("installed host exists", os.access(host_path, os.X_OK), host_path)
Path(f"{profile}/NativeMessagingHosts/com.openaudiorouter.bridge.json").write_text(manifest)

with sync_playwright() as p:
    ctx = p.chromium.launch_persistent_context(profile, executable_path=str(CHROME), headless=False, args=[
        "--headless=new", f"--disable-extensions-except={ROOT}", f"--load-extension={ROOT}",
        "--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream",
        "--autoplay-policy=no-user-gesture-required", "--mute-audio"])
    errors = []
    def watch(page, name):
        page.on("pageerror", lambda e: errors.append(f"{name}: {e}"))
        page.on("console", lambda m: m.type == "error" and errors.append(f"{name}: {m.text}"))
    sw = ctx.service_workers[0] if ctx.service_workers else ctx.wait_for_event("serviceworker", timeout=15000)
    check("extension loaded with the stable ID", sw.url.split("/")[2] == EXT_ID, sw.url)

    setup = ctx.new_page(); watch(setup, "setup")
    setup.goto(f"chrome-extension://{EXT_ID}/src/setup/setup.html"); setup.click("#grant"); time.sleep(1.0); setup.close()
    devices = sw.evaluate("() => chrome.storage.local.get('devices').then(r => r.devices || [])")
    labels = [d["label"] for d in devices]
    first, last = labels[0], labels[-1]
    sw.evaluate("(l) => chrome.storage.local.set({ siteRules: { '127.0.0.1': { label: l, updatedAt: 1 } } })", first)

    t0 = time.time()
    page = ctx.new_page(); watch(page, "fixture")
    page.goto(f"{base}/page.html"); page.wait_for_load_state("load")
    page.evaluate("navigator.mediaDevices.getUserMedia({audio:true}).then(s => s.getTracks().forEach(t => t.stop()))")
    row = wait_for(lambda: next((r for r in oar("tabs")["tabs"] if r.get("host") == "127.0.0.1" and r["mode"] == "remembered"), None), 5)
    check("e2e: tab visible", row is not None and time.time() - t0 <= 2.5, f"{json.dumps(row)} after {time.time() - t0:.2f} s")

    if row:
        before = page.evaluate("document.getElementById('a').sinkId")
        res = oar("tab", "set-device", row["tabId"], last)
        sink = wait_for(lambda: (lambda s: s if s not in ("", "default", before) else None)(page.evaluate("document.getElementById('a').sinkId")), 3)
        rule = sw.evaluate("() => chrome.storage.local.get('siteRules').then(r => r.siteRules['127.0.0.1'])")
        check("e2e: device set from Mac app", bool(sink) and rule["label"] == last,
              f"reply {json.dumps(res)}; sinkId {before!r} → {sink!r}; rule {rule['label']!r}")

    # Quit the app and start it again: the host keeps retrying and replays the latest mixer.
    oar("quit")
    wait_for(lambda: subprocess.run(["pgrep", "-f", "Open Audio Router.app/Contents/MacOS/OpenAudioRouter"], capture_output=True).returncode != 0, 5)
    t1 = time.time()
    subprocess.run([str(MAC / "scripts" / "run-app.sh")], check=True, capture_output=True)
    back = wait_for(lambda: any(r.get("host") == "127.0.0.1" for r in oar("tabs")["tabs"]), 6)
    status = sw.evaluate("() => self.__oarBridge.status")
    check("e2e: reconnect", bool(back) and time.time() - t1 <= 5 and status == "connected" and not errors,
          f"tab back after {time.time() - t1:.2f} s, bridge {status}, errors {errors[:3]}")
    # Stage 18: with the panel open, ui-state shows a captured tab's level (from the extension's
    # levels stream) and a routed app's level. Like smoke.py, the capture is a self-test oscillator
    # in the offscreen engine (Chrome is muted); the app sound is oar-tone into BlackHole.
    tab = wait_for(lambda: next((r for r in oar("tabs")["tabs"] if r.get("host") == "127.0.0.1"), None), 5)
    # The self-test oscillator needs the offscreen engine's test-only flag (as in smoke.py).
    sw.evaluate("""async () => { for (const c of await chrome.runtime.getContexts({ contextTypes: ['OFFSCREEN_DOCUMENT'] })) await chrome.offscreen.closeDocument();
        await chrome.offscreen.createDocument({ url: 'src/offscreen/offscreen.html?selftest=1', reasons: ['USER_MEDIA'], justification: 'e2e' }); }""")
    sw.evaluate("(id) => chrome.storage.session.set({ forced: { [id]: { label: 'Fake Audio Output 1', percent: 100 } } })", tab["tabId"])
    sw.evaluate("(id) => chrome.runtime.sendMessage({ target: 'offscreen', type: 'selfTest', tabId: id, amplitude: 0.5, percent: 100 })", tab["tabId"])
    oar("route", "oar-tone", "BlackHole 2ch", 100)
    tone = subprocess.Popen([str(MAC / "build" / "oar-tone"), "8", "0.2"], stdout=subprocess.DEVNULL)
    try:
        oar("panel", "open")
        def both():
            ui = oar("ui-state")
            t = next((r for r in ui["chromeTabs"] if r["tabId"] == tab["tabId"] and r["mode"] == "captured" and (r.get("level") or 0) > 0), None)
            a = next((r for r in ui["apps"] if r["bundleID"] == "oar-tone" and (r.get("level") or 0) > 0), None)
            return (t, a) if t and a else None
        got = wait_for(both, 6)
        check("e2e: panel shows a Chrome tab and an app with live meters", bool(got),
              json.dumps({"tab": {k: got[0][k] for k in ("title", "mode", "level")}, "app": {k: got[1][k] for k in ("name", "route", "level")}}) if got else "no levels")
    finally:
        oar("panel", "close")
        tone.terminate(); tone.wait()
        oar("unroute", "oar-tone")
        sw.evaluate("(id) => chrome.runtime.sendMessage({ target: 'offscreen', type: 'stop', tabId: id })", tab["tabId"])
        sw.evaluate("() => chrome.storage.session.set({ forced: {} }).then(() => chrome.offscreen.closeDocument())")

    # The host says which browser it serves; the app tells that browser when it routes all of it.
    CFT = "com.google.chrome.for.testing"
    br = oar("tabs", "--debug")["browsers"]
    check("e2e: host identifies the browser", [b["bundleID"] for b in br] == [CFT], json.dumps(br))
    routed = lambda: sw.evaluate("() => chrome.storage.session.get('allRouted').then(r => !!r.allRouted)")
    try:
        oar("browsers", "route-all", CFT, "on")
        on1 = wait_for(routed, 3)
        oar("quit")
        off_on_quit = wait_for(lambda: not routed(), 3)
        wait_for(lambda: subprocess.run(["pgrep", "-f", "Open Audio Router.app/Contents/MacOS/OpenAudioRouter"], capture_output=True).returncode != 0, 5)
        subprocess.run([str(MAC / "scripts" / "run-app.sh")], check=True, capture_output=True)
        on2 = wait_for(routed, 6)
    finally:
        oar("browsers", "route-all", CFT, "off")
    off = wait_for(lambda: not routed(), 3)
    check("e2e: allRouted follows route-all, cleared on quit, re-sent on start", bool(on1 and off_on_quit and on2 and off),
          f"on {bool(on1)}, cleared on quit {bool(off_on_quit)}, re-sent {bool(on2)}, off {bool(off)}")
    sw.evaluate("() => chrome.storage.local.set({ siteRules: {} })")
    ctx.close()

server.shutdown()
shutil.rmtree(profile, ignore_errors=True)
print("E2E PASS" if not fails else "E2E FAIL")
sys.exit(1 if fails else 0)
