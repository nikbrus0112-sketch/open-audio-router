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

# (file prefix, url path, widths, viewport height, extra check or None)
TARGETS = [
    ("gallery", "test/ui/gallery.html", [360, 900], 800, None),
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
    if (r.right > W + 0.5 || r.left < -0.5) { bad.push(`${who(el)} outside viewport (${Math.round(r.left)}..${Math.round(r.right)} of ${W})`); continue; }
    const c = clipper(el);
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
    print(f"{count} screenshots in {OUT.relative_to(ROOT)}/")
    print(f"\n{'SCREENS PASS' if not failures else f'{len(failures)} FAILED'}")
    sys.exit(1 if failures else 0)

if __name__ == "__main__":
    main()
