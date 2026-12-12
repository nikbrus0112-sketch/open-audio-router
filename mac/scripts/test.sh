#!/bin/sh
# `swift test` for mac/. With only the Command Line Tools (no Xcode), SwiftPM
# needs swift-testing's framework and runtime paths passed explicitly.
cd "$(dirname "$0")/.." || exit 1
D="$(xcode-select -p)/Library/Developer"
if [ -d "$D/Frameworks/Testing.framework" ]; then
  exec swift test -Xswiftc -F"$D/Frameworks" -Xlinker -rpath -Xlinker "$D/Frameworks" \
    -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
fi
exec swift test "$@"
