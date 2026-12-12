#!/usr/bin/env python3
"""Fake native messaging host for the smoke test. Logs every message from the
extension to $OAR_FAKE_HOST_LOG (one JSON object per line, with a receive time) and,
once a tab titled "bridge-test" shows up in a mixer push, asks the extension to
set that tab's site device to $OAR_FAKE_HOST_LABEL."""
import json, os, struct, sys, time

log = open(os.environ.get("OAR_FAKE_HOST_LOG", os.devnull), "a", buffering=1)
label = os.environ.get("OAR_FAKE_HOST_LABEL", "Fake Audio Output 2")
log.write(json.dumps({"at": time.time(), "event": "start"}) + "\n")

def send(m):
    data = json.dumps(m).encode()
    sys.stdout.buffer.write(struct.pack("<I", len(data)) + data)
    sys.stdout.buffer.flush()

asked = False
while True:
    head = sys.stdin.buffer.read(4)
    if len(head) < 4:
        break
    msg = json.loads(sys.stdin.buffer.read(struct.unpack("<I", head)[0]))
    log.write(json.dumps({"at": time.time(), "msg": msg}) + "\n")
    if not asked and msg.get("type") == "mixer":
        row = next((r for r in msg.get("rows", []) if r.get("title") == "bridge-test"), None)
        if row:
            asked = True
            send({"id": 1, "type": "setSiteDevice", "tabId": row["tabId"], "label": label})
