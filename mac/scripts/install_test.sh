#!/bin/sh
# Runs install.sh and install.sh --uninstall in a throwaway HOME with two fake browser
# folders, and checks uninstall leaves exactly the files that were there before.
set -eu
cd "$(dirname "$0")"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home/Library/Application Support/Google/Chrome" "$T/home/Library/Application Support/Microsoft Edge" \
         "$T/home/Library/Application Support/OpenAudioRouter"
echo '[]' > "$T/home/Library/Application Support/OpenAudioRouter/rules.json"
snap() { (cd "$T/home" && find . | sort); }
snap > "$T/before"
OAR_NO_QUIT=1 HOME="$T/home" ./install.sh > "$T/install.log"
listed=$(wc -l < "$T/home/Library/Application Support/OpenAudioRouter/installed-files.txt" | tr -d ' ')
for b in "Google/Chrome" "Microsoft Edge"; do
  python3 -c "import json,sys; m=json.load(open(sys.argv[1])); assert m['allowed_origins']==['chrome-extension://dfjogmehimmddiedhjdmpeapcabippbg/'] and m['path'].endswith('/oar-native-host')" \
    "$T/home/Library/Application Support/$b/NativeMessagingHosts/com.openaudiorouter.bridge.json"
done
OAR_NO_QUIT=1 HOME="$T/home" ./install.sh --uninstall > "$T/uninstall.log"
snap | grep -v '^./Applications$' > "$T/after" # ~/Applications itself is a standard folder and stays
removed=$(grep -c '^removed ' "$T/uninstall.log")
if diff "$T/before" "$T/after" >/dev/null && [ "$removed" = "$listed" ]; then
  echo "INSTALL/UNINSTALL CLEAN ($listed files listed, $removed removed, nothing else left)"
else
  diff "$T/before" "$T/after" || true; echo "INSTALL/UNINSTALL DIRTY"; exit 1
fi
