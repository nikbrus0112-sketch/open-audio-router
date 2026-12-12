#!/bin/sh
# Installs Open Audio Router.app into ~/Applications and connects it to every Chromium
# browser found (native messaging host manifest in each browser's NativeMessagingHosts).
#   install.sh               install / repair
#   install.sh --uninstall   remove everything install.sh created (your saved rules stay)
#   install.sh --print-manifest [host path]   print the host manifest JSON only
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
NAME="com.openaudiorouter.bridge"
EXT_ID="dfjogmehimmddiedhjdmpeapcabippbg"
DEST="$HOME/Applications/Open Audio Router.app"
HOST="$DEST/Contents/MacOS/oar-native-host"
LIST="$HOME/Library/Application Support/OpenAudioRouter/installed-files.txt"
# Browser folders under ~/Library/Application Support (Settings → Chrome uses the same list).
BROWSERS="Google/Chrome
Google/Chrome Beta
Google/Chrome Dev
Google/Chrome Canary
Google/Chrome for Testing
Chromium
BraveSoftware/Brave-Browser
BraveSoftware/Brave-Browser-Beta
BraveSoftware/Brave-Browser-Nightly
Microsoft Edge
Microsoft Edge Beta
Microsoft Edge Dev
Microsoft Edge Canary
Vivaldi"

manifest() { # $1 = host path; byte-for-byte what the app's Install/Repair button writes
  p=$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf '{\n  "name": "%s",\n  "description": "Open Audio Router Mac app bridge",\n  "path": "%s",\n  "type": "stdio",\n  "allowed_origins": ["chrome-extension://%s/"]\n}\n' "$NAME" "$p" "$EXT_ID"
}

if [ "${1:-}" = "--print-manifest" ]; then manifest "${2:-$HOST}"; exit 0; fi

# The running app is found system-wide, not under $HOME; tests set OAR_NO_QUIT.
quit_app() {
  [ -z "${OAR_NO_QUIT:-}" ] || return 0
  osascript -e 'if application id "com.openaudiorouter.mac" is running then tell application id "com.openaudiorouter.mac" to quit' >/dev/null 2>&1 || true
}

if [ "${1:-}" = "--uninstall" ]; then
  quit_app
  if [ -f "$LIST" ]; then
    while IFS= read -r f; do
      # Only what install.sh writes: the app bundle and our host manifests.
      case "$f" in
        "$DEST") ;;
        */NativeMessagingHosts/"$NAME".json) ;;
        *) continue ;;
      esac
      if [ -e "$f" ]; then rm -rf "$f"; echo "removed $f"; fi
      case "$f" in */NativeMessagingHosts/*) rmdir "$(dirname "$f")" 2>/dev/null || true ;; esac
    done < "$LIST"
    rm -f "$LIST"
  else
    echo "nothing to uninstall (no $LIST)"
  fi
  echo "Saved rules and settings are kept in ~/Library/Application Support/OpenAudioRouter."
  exit 0
fi

# The app comes from the release zip (next to this script) or a local build.
SRC="$HERE/Open Audio Router.app"
[ -d "$SRC" ] || SRC="$HERE/../build/Open Audio Router.app"
[ -d "$SRC" ] || { echo "No Open Audio Router.app next to this script or in mac/build (run mac/scripts/build-app.sh)." >&2; exit 1; }

mkdir -p "$HOME/Applications" "$(dirname "$LIST")"
quit_app
# Keep earlier entries (a browser folder may be gone now but its manifest still listed).
{ [ -f "$LIST" ] && cat "$LIST"; echo "$DEST"; } > "$LIST.new"
mv "$LIST.new" "$LIST"
rm -rf "$DEST"
ditto "$SRC" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
echo "installed $DEST"

n=0
IFS_OLD=$IFS; IFS='
'
for b in $BROWSERS; do
  dir="$HOME/Library/Application Support/$b"
  [ -d "$dir" ] || continue
  f="$dir/NativeMessagingHosts/$NAME.json"
  if mkdir -p "$dir/NativeMessagingHosts" 2>/dev/null && manifest "$HOST" > "$f" 2>/dev/null; then
    echo "$f" >> "$LIST"
    echo "connected $b"; n=$((n + 1))
  else
    echo "could not write $f (skipped)" >&2
  fi
done
IFS=$IFS_OLD
sort -u "$LIST" > "$LIST.new" && mv "$LIST.new" "$LIST"
[ "$n" -gt 0 ] || echo "No Chromium browser folders found; open Chrome once, then run this again."
echo "Done. Open the app from ~/Applications (first time: right-click → Open), then reload the extension in Chrome."
