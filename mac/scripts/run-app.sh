#!/bin/sh
# Starts the built app for tests and waits until it answers `oarctl ping`.
# It's launched straight from this shell (not `open`), so it inherits the shell's
# responsible app and that app's audio-recording permission.
cd "$(dirname "$0")/.." || exit 1
# Stop any running copy and wait for it to exit (it holds the single-instance lock until then).
build/oarctl quit >/dev/null 2>&1
i=0
while pgrep -f "Open Audio Router.app/Contents/MacOS/OpenAudioRouter" >/dev/null; do
  i=$((i + 1)); [ $i -gt 50 ] && { echo "previous app instance did not exit" >&2; exit 1; }
  sleep 0.1
done
mkdir -p "$HOME/Library/Logs/OpenAudioRouter"
nohup "build/Open Audio Router.app/Contents/MacOS/OpenAudioRouter" >>"$HOME/Library/Logs/OpenAudioRouter/app.log" 2>&1 &
i=0
until build/oarctl ping 2>/dev/null; do
  i=$((i + 1)); [ $i -gt 50 ] && { echo "app did not start" >&2; exit 1; }
  sleep 0.1
done
