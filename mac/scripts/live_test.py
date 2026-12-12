"""Phase 18.3: idle cost, live meters while the panel is open, meters off on close.
Silent: the sound source is oar-tone into BlackHole, routed to BlackHole.
  python3 mac/scripts/live_test.py [idle seconds=30]"""
import json, os, subprocess, sys, time
from pathlib import Path

MAC = Path(__file__).resolve().parent.parent
OARCTL, TONE = str(MAC / "build" / "oarctl"), str(MAC / "build" / "oar-tone")
fails = []

def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f" — {detail}" if detail else ""), flush=True)
    if not ok: fails.append(name)

def oar(*args):
    r = subprocess.run([OARCTL, *map(str, args)], capture_output=True, text=True, check=True)
    try: return json.loads(r.stdout)
    except ValueError: return r.stdout.strip()

subprocess.run([str(MAC / "scripts" / "run-app.sh")], check=True, capture_output=True)
oar("panel", "close")
time.sleep(2)
idle = subprocess.run([str(MAC / "scripts" / "idle_cpu.sh"), sys.argv[1] if len(sys.argv) > 1 else "30"], capture_output=True, text=True)
print(idle.stdout.strip(), flush=True)
if idle.returncode: fails.append("idle cpu")

oar("route", "oar-tone", "BlackHole 2ch", 100)
tone = subprocess.Popen([TONE, "8", "0.2"], env={**os.environ, "OAR_TONE_TREMOLO": "0.7"}, stdout=subprocess.DEVNULL)
try:
    opened = oar("panel", "open")
    level = lambda: next((a.get("level") for a in oar("ui-state")["apps"] if a["bundleID"] == "oar-tone"), None)
    end = time.time() + 5  # the route starts on the first sound; wait for its first buffers
    while not (level() or 0) > 0 and time.time() < end: time.sleep(0.1)
    a = level(); time.sleep(0.5); b = level()
    check("live meters", opened["visible"] and opened["metersOn"] and a is not None and b is not None and a > 0 and abs(a - b) > 0.01,
          f"panel {opened}; oar-tone meter {a} → {b} 0.5 s apart")
finally:
    tone.terminate(); tone.wait()
    closed = oar("panel", "close")
    sent = oar("tabs", "--debug")["sent"]
    oar("unroute", "oar-tone")
check("meters off on close", not closed["visible"] and not closed["metersOn"] and bool(sent) and sent[-1].endswith("meters off"),
      f"panel {closed}; last sent {sent[-2:]}")
print("LIVE TEST PASS" if not fails else "LIVE TEST FAIL")
sys.exit(1 if fails else 0)
