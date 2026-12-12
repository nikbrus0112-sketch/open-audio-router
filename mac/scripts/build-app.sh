#!/bin/sh
# Builds mac/build/Open Audio Router.app (+ mac/build/oarctl). Signs with
# $OAR_SIGN_ID if set, else the "Open Audio Router Local" identity if it exists
# (a stable signature keeps macOS's audio permission across rebuilds), else ad-hoc.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product OpenAudioRouter
swift build -c release --product oarctl
BIN="$(swift build -c release --show-bin-path)"
APP="build/Open Audio Router.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/OpenAudioRouter" "$APP/Contents/MacOS/"
[ -f "$BIN/oar-native-host" ] && cp "$BIN/oar-native-host" "$APP/Contents/MacOS/"
cp "$BIN/oarctl" build/oarctl
if [ -z "${OAR_SIGN_ID:-}" ] && security find-identity -p codesigning 2>/dev/null | grep -q '"Open Audio Router Local"'; then
  OAR_SIGN_ID="Open Audio Router Local"
fi
SIGN="${OAR_SIGN_ID:--}"
codesign --force --sign "$SIGN" --identifier com.openaudiorouter.mac.oarctl build/oarctl
[ -f "$APP/Contents/MacOS/oar-native-host" ] && codesign --force --sign "$SIGN" "$APP/Contents/MacOS/oar-native-host"
codesign --force --sign "$SIGN" "$APP"
echo "built $APP (signed: $SIGN)"
