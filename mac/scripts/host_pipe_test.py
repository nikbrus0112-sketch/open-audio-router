"""Spawns oar-native-host with a fake app socket and checks it relays both ways:
Chrome-framed stdin → one JSON line on the socket, a socket line → a framed stdout
message whose first 4 bytes are a valid length. Also: only the latest mixer is
replayed after the app appears, and the host exits when stdin closes."""
import json, os, socket, struct, subprocess, sys, tempfile, time, select

MAC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
host_bin = subprocess.run(["swift", "build", "--package-path", MAC, "--product", "oar-native-host", "--show-bin-path"],
                          capture_output=True, text=True, check=True).stdout.strip() + "/oar-native-host"
subprocess.run(["swift", "build", "--package-path", MAC, "--product", "oar-native-host"], capture_output=True, check=True)
fails = []
def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f" — {detail}" if detail else ""), flush=True)
    if not ok: fails.append(name)

def frame(obj):
    d = json.dumps(obj).encode()
    return struct.pack("<I", len(d)) + d

def read_frame(f, timeout=5):
    r, _, _ = select.select([f], [], [], timeout)
    if not r: return None, None
    head = os.read(f.fileno(), 4)
    n = struct.unpack("<I", head)[0] if len(head) == 4 else -1
    body = b""
    while 0 <= n and len(body) < n:
        body += os.read(f.fileno(), n - len(body))
    return n, body

tmp = tempfile.mkdtemp(prefix="oarh-", dir="/tmp")
path = os.path.join(tmp, "bridge.sock")
env = {**os.environ, "OAR_BRIDGE_SOCKET": path, "OAR_HOST_LOG": os.path.join(os.path.dirname(path), "host.log")}
host = subprocess.Popen([host_bin, "chrome-extension://dfjogmehimmddiedhjdmpeapcabippbg/"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)

# App not running yet: two mixers, only the latest should be replayed (after hello).
host.stdin.write(frame({"type": "hello", "version": "0.3.0", "extensionId": "x"})); host.stdin.flush()
host.stdin.write(frame({"type": "mixer", "rows": [], "devices": [], "seq": 1})); host.stdin.flush()
host.stdin.write(frame({"type": "levels", "levels": {}})); host.stdin.flush()
host.stdin.write(frame({"type": "mixer", "rows": [], "devices": [], "seq": 2})); host.stdin.flush()
time.sleep(0.3)
srv = socket.socket(socket.AF_UNIX); srv.bind(path); srv.listen(1); srv.settimeout(5)
conn, _ = srv.accept()  # host retries every 2 s
conn.settimeout(3)
f = conn.makefile("rb")
lines = [json.loads(f.readline()) for _ in range(3)]
check("says which browser started it first", lines[0].get("type") == "host" and "browser" in lines[0], json.dumps(lines[0]))
check("replays hello, then only the latest mixer", lines[1].get("type") == "hello" and lines[2].get("seq") == 2, json.dumps(lines[1:]))

# Chrome → app
host.stdin.write(frame({"type": "mixer", "rows": [{"tabId": 5}], "devices": [], "seq": 3})); host.stdin.flush()
got = json.loads(f.readline())
check("relays Chrome → app", got.get("seq") == 3, json.dumps(got))

# App → Chrome (incl. a 512 KB message)
conn.sendall(json.dumps({"id": 1, "type": "activateTab", "tabId": 5}).encode() + b"\n")
n, body = read_frame(host.stdout)
check("relays app → Chrome with a valid length prefix", n is not None and n == len(body) and json.loads(body)["id"] == 1, f"length {n}")
big = {"type": "x", "pad": "y" * (512 * 1024)}
conn.sendall(json.dumps(big).encode() + b"\n")
n, body = read_frame(host.stdout)
check("large message framed intact", n == len(body) and json.loads(body) == big, f"length {n}")

# App quits and comes back: host reconnects and replays the latest mixer.
f.close(); conn.close(); srv.close(); os.unlink(path)  # makefile() holds the fd too
time.sleep(0.5)
srv = socket.socket(socket.AF_UNIX); srv.bind(path); srv.listen(1); srv.settimeout(5)
conn, _ = srv.accept()
g = conn.makefile("rb")
again = [json.loads(g.readline()) for _ in range(3)]
check("reconnects after the app restarts", [m.get("type") for m in again] == ["host", "hello", "mixer"] and again[2].get("seq") == 3, json.dumps(again))
g.close()

host.stdin.close()
try:
    code = host.wait(timeout=3)
except subprocess.TimeoutExpired:
    code = None; host.kill()
rest = host.stdout.read()
check("exits when stdin closes, nothing else on stdout", code == 0 and rest == b"", f"exit {code}, {len(rest)} stray bytes")
check("logs to OAR_HOST_LOG, not ~/Library/Logs", os.path.getsize(os.path.join(tmp, "host.log")) > 0)
conn.close(); srv.close()
print("HOST RELAY PASS" if not fails else "HOST RELAY FAIL")
sys.exit(1 if fails else 0)
