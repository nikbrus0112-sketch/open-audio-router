#!/bin/sh
# Checks the one-time Mac setup. Prints OK / MISSING (with the fix) / OPTIONAL-MISSING
# per item, then READY (exit 0) when every required item is OK, else NOT READY (exit 1).
cd "$(dirname "$0")/.." || exit 1
ID="Open Audio Router Local"
missing=0
ok()  { printf 'OK                %s\n' "$1"; }
bad() { printf 'MISSING           %s\n                  fix: %s\n' "$1" "$2"; missing=1; }
opt() { printf 'OPTIONAL-MISSING  %s\n                  %s\n' "$1" "$2"; }

ver=$(sw_vers -productVersion)
if [ "$(printf '%s\n14.2\n' "$ver" | sort -V | head -1)" = "14.2" ]; then ok "macOS $ver (14.2+ needed for process taps)"
else bad "macOS $ver (14.2+ needed for process taps)" "update macOS"; fi

if sv=$(swift --version 2>/dev/null | grep -o 'Swift version [0-9.]*' | head -1) && [ -n "$sv" ]; then ok "$sv"
else bad "Swift toolchain" "run: xcode-select --install"; fi

tmp=$(mktemp -d)
cp /bin/echo "$tmp/t"
n=$(security find-identity -p codesigning 2>/dev/null | grep -c "\"$ID\"")
if [ "$n" -gt 1 ] && ! codesign --force --sign "$ID" "$tmp/t" 2>/dev/null; then
  bad "signing identity \"$ID\" ($n certificates with that name)" "delete the extra ones in Keychain Access (My Certificates) so one remains"
elif [ "$n" -ge 1 ] && codesign --force --sign "$ID" "$tmp/t" 2>/dev/null; then ok "signing identity \"$ID\""
else bad "signing identity \"$ID\"" "Keychain Access → Certificate Assistant → Create a Certificate…, name \"$ID\", Self-Signed Root, Code Signing"; fi
rm -rf "$tmp"

if swift build -q --product oar-capture-probe >/dev/null 2>&1; then
  probe_out=$("$(swift build --show-bin-path)/oar-capture-probe" 2>&1); code=$?
  case $code in
    0) ok "system audio recording permission ($probe_out)" ;;
    2) bad "system audio recording permission (denied)" "System Settings → Privacy & Security → Screen & System Audio Recording → turn on the app that runs this script (usually your terminal)" ;;
    3) bad "system audio recording permission (not granted yet)" "click Allow on the prompt, or turn on the app that runs this script under System Settings → Privacy & Security → Screen & System Audio Recording, then run this again" ;;
    *) bad "system audio recording permission (probe failed: $probe_out)" "see the probe message in parentheses" ;;
  esac
else bad "system audio recording permission (probe did not build)" "cd mac && swift build --product oar-capture-probe"; fi

if system_profiler SPAudioDataType 2>/dev/null | grep -q "BlackHole 2ch"; then ok "BlackHole virtual device (routing is verified by recording it)"
else opt "BlackHole virtual device" "without it routing is verified by meters only; to add: brew install --cask blackhole-2ch"; fi

found=""
for c in "/Applications/Google Chrome.app" "$HOME/Applications/Google Chrome.app"; do [ -d "$c" ] && found="Google Chrome"; done
pw=$(ls -d "$HOME"/Library/Caches/ms-playwright/chromium-*/chrome-mac*/"Google Chrome for Testing.app" 2>/dev/null | tail -1)
if [ -n "$pw" ] || { [ -n "${CHROME:-}" ] && [ -x "$CHROME" ]; }; then found="${found:+$found, }Chrome for Testing for tests"; fi
if [ -n "$found" ]; then ok "Chrome ($found)"
else bad "Chrome" "install Google Chrome, or: python3 -m playwright install chromium"; fi

if [ $missing = 0 ]; then echo READY; exit 0; fi
echo "NOT READY"; exit 1
