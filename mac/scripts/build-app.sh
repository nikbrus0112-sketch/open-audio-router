#!/bin/sh
# Builds mac/build/Open Audio Router.app (+ mac/build/oarctl). Signs with
# $OAR_SIGN_ID if set, else the "Open Audio Router Local" identity if it exists
# (a stable signature keeps macOS's audio permission across rebuilds), else ad-hoc.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product OpenAudioRouter
swift build -c release --product oarctl
swift build -c release --product oar-tone
swift build -c release --product oar-native-host
BIN="$(swift build -c release --show-bin-path)"
APP="build/Open Audio Router.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/OpenAudioRouter" "$APP/Contents/MacOS/"
[ -f "$BIN/oar-native-host" ] && cp "$BIN/oar-native-host" "$APP/Contents/MacOS/"
cp "$BIN/oarctl" build/oarctl
cp "$BIN/oar-tone" build/oar-tone # silent test sound source (plays to BlackHole only)
if [ -z "${OAR_SIGN_ID:-}" ]; then
  # Use the local identity only if it actually signs (a duplicate or broken one falls back to ad-hoc).
  t="build/.signtest"; cp /bin/echo "$t"
  if codesign --force --sign "Open Audio Router Local" "$t" 2>/dev/null; then OAR_SIGN_ID="Open Audio Router Local"
  else echo "note: \"Open Audio Router Local\" can't sign (run mac/scripts/doctor.sh); signing ad-hoc"; fi
  rm -f "$t"
fi
SIGN="${OAR_SIGN_ID:--}"
codesign --force --sign "$SIGN" --identifier com.openaudiorouter.mac.oarctl build/oarctl
[ -f "$APP/Contents/MacOS/oar-native-host" ] && codesign --force --sign "$SIGN" "$APP/Contents/MacOS/oar-native-host"
codesign --force --sign "$SIGN" "$APP"
echo "built $APP (signed: $SIGN)"
