#!/bin/sh
# Starts the built app for tests and waits until it answers `oarctl ping`.
# It's launched straight from this shell (not `open`), so it inherits the shell's
# responsible app and that app's audio-recording permission.
cd "$(dirname "$0")/.." || exit 1
build/oarctl quit >/dev/null 2>&1 && sleep 1
mkdir -p "$HOME/Library/Logs/OpenAudioRouter"
nohup "build/Open Audio Router.app/Contents/MacOS/OpenAudioRouter" >>"$HOME/Library/Logs/OpenAudioRouter/app.log" 2>&1 &
i=0
until build/oarctl ping 2>/dev/null; do
  i=$((i + 1)); [ $i -gt 50 ] && { echo "app did not start" >&2; exit 1; }
  sleep 0.1
done
