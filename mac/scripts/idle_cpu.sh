#!/bin/sh
# idle_cpu.sh [seconds=30]: samples the running app's %cpu once a second and prints the average.
# PASS when it's under 1%.
N="${1:-30}"
PID=$(pgrep -f "Open Audio Router.app/Contents/MacOS/OpenAudioRouter" | head -1)
[ -n "$PID" ] || { echo "FAIL idle cpu: app not running"; exit 1; }
i=0; samples=""
while [ "$i" -lt "$N" ]; do
  samples="$samples $(ps -o %cpu= -p "$PID" | tr -d ' ')"
  i=$((i + 1)); sleep 1
done
echo "$samples" | awk -v n="$N" '{ s = 0; m = 0; for (i = 1; i <= NF; i++) { s += $i; if ($i > m) m = $i }
  a = s / NF; printf "%s idle cpu <1%% — average %.2f%% over %d samples (max %.1f%%)\n", (a < 1 ? "PASS" : "FAIL"), a, NF, m; exit (a < 1 ? 0 : 1) }'
