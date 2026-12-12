#!/bin/sh
# Builds dist/OpenAudioRouter-mac-v<version>.zip: the signed app, install.sh and README.md
# in one folder, zipped with ditto so signatures and bundle metadata survive.
set -eu
MAC="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(dirname "$MAC")"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$MAC/Resources/Info.plist")
NAME="OpenAudioRouter-mac-v$VERSION"
"$MAC/scripts/build-app.sh" >/dev/null
STAGE="$(mktemp -d)/$NAME"
mkdir -p "$STAGE" "$ROOT/dist"
ditto "$MAC/build/Open Audio Router.app" "$STAGE/Open Audio Router.app"
cp "$MAC/scripts/install.sh" "$STAGE/install.sh"
cp "$MAC/README.md" "$STAGE/README.md"
chmod +x "$STAGE/install.sh"
OUT="$ROOT/dist/$NAME.zip"
rm -f "$OUT"
ditto -c -k --keepParent "$STAGE" "$OUT"
rm -rf "$(dirname "$STAGE")"
# Check what a user gets: unzip and verify the signature.
CHECK="$(mktemp -d)"
ditto -x -k "$OUT" "$CHECK"
codesign --verify --deep --strict "$CHECK/$NAME/Open Audio Router.app"
echo "dist/$NAME.zip ($(stat -f %z "$OUT") bytes): $(ls "$CHECK/$NAME" | tr '\n' ' ')— codesign --verify --deep --strict OK"
rm -rf "$CHECK"
