#!/bin/sh
# Renders SwiftUI views from mac/Fixtures into mac/build/screens (light + dark).
cd "$(dirname "$0")/.." || exit 1
exec swift run -q oar-snapshots "$@"
