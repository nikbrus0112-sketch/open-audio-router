"""compare_devices.py <oarctl-devices.json> <system_profiler -json>: every output
device system_profiler lists must appear in oarctl's list by name."""
import json, sys
oar = {d["name"] for d in json.load(open(sys.argv[1]))}
sp = json.load(open(sys.argv[2]))["SPAudioDataType"]
outs = [i["_name"] for g in sp for i in g.get("_items", []) if "coreaudio_device_output" in i]
missing = [n for n in outs if n not in oar]
print(f"DEVICES MATCH {len(outs) - len(missing)}/{len(outs)}" if not missing else f"DEVICES MISMATCH missing {missing}")
sys.exit(1 if missing else 0)
