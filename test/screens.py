"""UI screenshot runner. Serves the repo root over HTTP, opens each harness page
in light and dark, saves PNGs to test/screens/ and fails on console errors,
horizontal overflow (body or any [data-clip-check]) or elements outside the
viewport. No pixel baselines (fonts differ by OS): review the PNGs by eye.

Usage: python3 test/screens.py      Env: CHROME=/path/to/chromium (optional)
"""
import os, shutil, sys, threading
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "test" / "screens"
CHROME = os.environ.get("CHROME") or None

failures = []
def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + (f" — {detail}" if detail else ""))
    if not cond:
        failures.append(name)

AGG = {"motion": [], "names": []}  # per-render results behind the summary lines

def unnamed_controls(page):
    """Controls (buttons, sliders, comboboxes, switches) with no accessible name, from Chromium's AX tree."""
    cdp = page.context.new_cdp_session(page)
    nodes = cdp.send("Accessibility.getFullAXTree")["nodes"]
    cdp.detach()
    roles = {"button", "slider", "combobox", "switch", "checkbox", "PopUpButton", "searchbox", "textbox", "link"}
    bad = []
    for n in nodes:
        role = (n.get("role") or {}).get("value")
        if n.get("ignored") or role not in roles: continue
        if not ((n.get("name") or {}).get("value") or "").strip(): bad.append(role)
    return bad

def motion_checks(page, name, check):
    """Screens run under reduced motion: transitions must be 0s there and > 0 with motion allowed."""
    js = """() => [...document.querySelectorAll('.row, .switch')].map(e => getComputedStyle(e).transitionDuration)"""
    reduced = page.evaluate(js)
    page.emulate_media(reduced_motion="no-preference")
    normal = page.evaluate(js)
    page.emulate_media(reduced_motion="reduce")
    zero = lambda d: all(float(x.strip().rstrip("s")) == 0 for x in d.split(","))
    ok = bool(reduced) and all(zero(d) for d in reduced) and all(not zero(d) for d in normal)
    AGG["motion"].append(ok)
    check(f"{name}: reduced motion honoured", ok, f"reduce={sorted(set(reduced))} normal={sorted(set(normal))}")
    bad = unnamed_controls(page)
    AGG["names"].append(not bad)
    check(f"{name}: every control has a name", not bad, ", ".join(bad))

POPUP_STATES = ["empty", "one-remembered", "captured-boosted", "six-tabs", "needs-permission", "device-missing", "unroutable", "mac-routes-all"]

def popup_checks(page, name, check):
    motion_checks(page, name, check)
    state = page.evaluate("window.__harness.name")
    bad = page.evaluate("""() => [...document.querySelectorAll('.tab-text, .mix-title, .mix-host')].filter(e => {
        const s = getComputedStyle(e);
        return s.textOverflow !== 'ellipsis' || s.whiteSpace !== 'nowrap' || s.overflowX !== 'hidden';
    }).map(e => e.className)""")
    check(f"{name}: titles truncate with an ellipsis", not bad, ", ".join(bad))
    if state == "six-tabs":
        dims = page.evaluate("""() => { const s = document.querySelector('.scroll');
            return { doc: document.documentElement.scrollHeight, sh: s.scrollHeight, ch: s.clientHeight }; }""")
        check(f"{name}: popup <= 600 px tall with a scrolling list", dims["doc"] <= 600 and dims["sh"] > dims["ch"], str(dims))
    if state == "unroutable":
        live = page.evaluate("""() => [...document.querySelectorAll('.this-tab select, .this-tab input, .this-tab button')]
            .filter(e => !e.disabled).map(e => e.id || e.className)""")
        check(f"{name}: every control in This tab disabled", not live, ", ".join(live))
    if state in ("captured-boosted", "six-tabs"):
        sel = "#volume" if state == "captured-boosted" else '.mix-row[data-tab-id="2"] .slider'
        res = page.evaluate("""(sel) => {
            const el = document.querySelector(sel); el.focus();
            const h = window.__harness, orig = structuredClone(h.state), next = structuredClone(h.state);
            const id = Number(el.closest('[data-tab-id]')?.dataset.tabId || next.rows[0].tabId);
            next.rows.find(r => r.tabId === id).percent = 120;
            next.rows.reverse(); next.rows.sort((a, b) => b.isActive - a.isActive); // reorder the others too
            h.render(next);
            const now = document.querySelector(sel);
            const ok = document.activeElement === el && now === el && el.value === '120';
            h.render(orig); return { ok, value: el.value, same: now === el };
        }""", sel)
        check(f"{name}: re-render keeps focus and the slider element", res["ok"], str(res))
    if state == "six-tabs":
        res = page.evaluate("""async () => {
            const h = window.__harness, orig = structuredClone(h.state), list = document.querySelector('.mix-list');
            const next = structuredClone(orig); next.rows = next.rows.filter(r => r.tabId !== 4);
            h.render(next);
            const leaving = list.querySelector('[data-tab-id="4"]')?.classList.contains('is-leaving');
            await new Promise(r => setTimeout(r, 250));
            const gone = !list.querySelector('[data-tab-id="4"]');
            h.render(structuredClone(orig));
            const entering = list.querySelector('[data-tab-id="4"]')?.classList.contains('is-entering');
            await new Promise(r => setTimeout(r, 120));
            const settled = !list.querySelector('.is-entering, .is-leaving');
            const order = [...list.children].map(e => Number(e.dataset.tabId)).join(',');
            return { leaving, gone, entering, settled, order };
        }""")
        check(f"{name}: rows fade in and out, order kept", all([res["leaving"], res["gone"], res["entering"], res["settled"]]) and res["order"] == "2,3,4,5,6", str(res))

OPTIONS_PANES = ["devices", "sites", "shortcuts", "about"]

def options_checks(page, name, check):
    pane = page.evaluate("window.__harness.name")
    visible = page.evaluate("[...document.querySelectorAll('.pane')].filter(p => !p.hidden).map(p => p.id)")
    current = page.evaluate("document.querySelector('.nav-item[aria-current=page]')?.getAttribute('href')")
    check(f"{name}: only the {pane} pane shows, sidebar marks it", visible == [f"pane-{pane}"] and current == f"#{pane}", f"{visible} {current}")
    bad = unnamed_controls(page)
    AGG["names"].append(not bad)
    check(f"{name}: every control has a name", not bad, ", ".join(bad))

# (file prefix, url path, widths, viewport height, extra check or None)
TARGETS = [
    ("gallery", "test/ui/gallery.html", [360, 900], 800, None),
    *[(f"popup-{s}", f"test/ui/popup.html?state={s}", [360], 100, popup_checks) for s in POPUP_STATES],
    *[(f"options-{s}", f"test/ui/options.html?state={s}", [900], 640, options_checks) for s in OPTIONS_PANES],
]

LAYOUT_JS = """() => {
  const bad = [];
  const W = document.documentElement.clientWidth;
  const who = (el) => el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + (el.className && typeof el.className === 'string' ? '.' + el.className.trim().split(/\\s+/).join('.') : '');
  if (document.documentElement.scrollWidth > W + 1) bad.push(`page scrollWidth ${document.documentElement.scrollWidth} > ${W}`);
  if (document.body.scrollWidth > document.body.clientWidth + 1) bad.push(`body scrollWidth ${document.body.scrollWidth} > ${document.body.clientWidth}`);
  for (const el of document.querySelectorAll('[data-clip-check]')) {
    if (el.scrollWidth > el.clientWidth + 1) bad.push(`${who(el)} clips: ${el.scrollWidth} > ${el.clientWidth}`);
  }
  // Nearest ancestor that clips horizontally: content past its edges is hidden, and
  // doesn't show up in any scrollWidth above it.
  const clipper = (el) => {
    for (let a = el.parentElement; a && a !== document.body; a = a.parentElement) {
      if (getComputedStyle(a).overflowX !== 'visible') return a;
    }
    return null;
  };
  for (const el of document.body.querySelectorAll('*')) {
    const r = el.getBoundingClientRect();
    if (!r.width || !r.height) continue;
    const c = clipper(el);
    if (c && getComputedStyle(c).textOverflow === 'ellipsis') continue; // inside an ellipsis box: truncation is intended (the box itself is checked)
    if (r.right > W + 0.5 || r.left < -0.5) { bad.push(`${who(el)} outside viewport (${Math.round(r.left)}..${Math.round(r.right)} of ${W})`); continue; }
    if (!c) continue;
    const cr = c.getBoundingClientRect();
    if (r.right > cr.right + 0.5 || r.left < cr.left - 0.5) bad.push(`${who(el)} clipped by ${who(c)} (${Math.round(r.left)}..${Math.round(r.right)} vs ${Math.round(cr.left)}..${Math.round(cr.right)})`);
  }
  return bad.slice(0, 8);
}"""

class Quiet(SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

def main():
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Quiet, directory=str(ROOT)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_address[1]}"
    count = 0
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=CHROME)
        for prefix, path, widths, height, extra in TARGETS:
            for theme in ("light", "dark"):
                for w in widths:
                    name = f"{prefix}-{theme}" + (f"-{w}" if len(widths) > 1 else "")
                    page = browser.new_page(viewport={"width": w, "height": height}, device_scale_factor=2)
                    errors = []
                    page.on("pageerror", lambda e: errors.append(str(e)))
                    page.on("console", lambda m: m.type == "error" and errors.append(m.text))
                    page.emulate_media(color_scheme=theme, reduced_motion="reduce")  # still frames for screenshots
                    page.goto(f"{base}/{path}")
                    try:
                        page.wait_for_function("document.documentElement.dataset.ready", timeout=10000)
                        ready = page.evaluate("document.documentElement.dataset.ready") == "1"
                    except Exception as e:
                        ready = False
                        errors.append(f"never became ready ({type(e).__name__})")
                    if not ready:
                        check(f"{name}: page rendered", False, "; ".join(errors[:3]) or "harness reported an error")
                        page.close()
                        continue
                    page.evaluate("document.fonts.ready")
                    bad = page.evaluate(LAYOUT_JS)
                    page.screenshot(path=str(OUT / f"{name}.png"), full_page=True)
                    count += 1
                    check(f"{name}: no console errors", not errors, "; ".join(errors[:3]))
                    check(f"{name}: layout fits", not bad, "; ".join(bad))
                    if extra:
                        extra(page, name, check)
                    page.close()
        browser.close()
    server.shutdown()
    if AGG["motion"]:
        check("reduced motion honoured", all(AGG["motion"]), f"{len(AGG['motion'])} renders")
    if AGG["names"]:
        check("every control has a name", all(AGG["names"]), f"{len(AGG['names'])} renders")
    print(f"{count} screenshots in {OUT.relative_to(ROOT)}/")
    print(f"\n{'SCREENS PASS' if not failures else f'{len(failures)} FAILED'}")
    sys.exit(1 if failures else 0)

if __name__ == "__main__":
    main()
