"""Routing tests against the running app (start it with mac/scripts/run-app.sh).
Silent: the sound source is oar-tone playing into BlackHole, and routes target
BlackHole too. With the original muted by the tap, BlackHole carries only the
routed copy, so its level must match the route's gain (a leak would add the original).
Usage: route_test.py basic|rules"""
import json, os, subprocess, sys, time
MAC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OARCTL, TONE = f"{MAC}/build/oarctl", f"{MAC}/build/oar-tone"
APP = "oar-tone"
TONE_RMS = 0.1 / 2 ** 0.5  # oar-tone's sine at amplitude 0.1
failures = []

def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f" — {detail}" if detail else ""), flush=True)
    if not ok: failures.append(name)

def oar(*args, check_ok=True):
    r = subprocess.run([OARCTL, *map(str, args)], capture_output=True, text=True)
    if check_ok and r.returncode != 0: raise RuntimeError(f"oarctl {' '.join(map(str, args))}: {r.stderr.strip()}")
    out = r.stdout.strip()
    try: return json.loads(out)
    except ValueError: return out

def wait_for(pred, timeout):
    end = time.time() + timeout
    while time.time() < end:
        v = pred()
        if v: return v
        time.sleep(0.05)
    return None

def tone(seconds):
    p = subprocess.Popen([TONE, str(seconds)], stdout=subprocess.DEVNULL)
    if not wait_for(lambda: any(a["bundleID"] == APP and a["playing"] for a in oar("apps")), 3):
        raise RuntimeError("oar-tone never showed as playing")
    return p

def meter(n=10):
    vals = []
    for _ in range(n):
        lv = oar("levels").get(APP)
        if lv: vals.append(lv["rms"])
        time.sleep(0.05)
    return sum(vals) / len(vals) if vals else 0.0

def record(seconds=1.5):
    out = subprocess.run(["swift", f"{MAC}/scripts/record_blackhole.swift", str(seconds)], capture_output=True, text=True).stdout
    line = [l for l in out.splitlines() if l.startswith("BLACKHOLE RMS")]
    return float(line[-1].split()[2]) if line else None

def blackhole_uid():
    return next(d["uid"] for d in oar("devices") if d["name"].startswith("BlackHole"))

def basic():
    bh = blackhole_uid()
    p = tone(14)
    try:
        oar("route", APP, bh, 100)
        time.sleep(0.6)
        m100 = meter()
        check("route meter", m100 > 0.05, f"rms {m100:.4f} at 100%")
        rec100 = record()
        oar("route", APP, bh, 200)
        time.sleep(0.4)
        m200 = meter()
        ratio = m200 / m100 if m100 else 0
        check("route gain", 1.6 <= ratio <= 2.4, f"rms {m200:.4f} at 200% = {ratio:.2f}x")
        rec200 = record()
        ok = (rec100 is not None and rec200 is not None and abs(rec100 / TONE_RMS - 1) < 0.2 and abs(rec200 / (2 * TONE_RMS) - 1) < 0.2)
        check("route destination (BlackHole)", ok,
              f"recorded rms {rec100} at 100% / {rec200} at 200%, expected {TONE_RMS:.4f} / {2 * TONE_RMS:.4f} (original muted)")
        oar("unroute", APP)
        time.sleep(0.2)
        check("route cleanup", APP not in oar("levels") and oar("aggregates") == [], f"levels {oar('levels')}, aggregates {oar('aggregates')}")
    finally:
        oar("unroute", APP, check_ok=False)
        p.terminate(); p.wait()

if __name__ == "__main__":
    {"basic": basic}[sys.argv[1] if len(sys.argv) > 1 else "basic"]()
    print("ROUTE TEST " + ("FAIL" if failures else "PASS"))
    sys.exit(1 if failures else 0)
