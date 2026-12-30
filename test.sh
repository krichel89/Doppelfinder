#!/bin/bash
# Prüft die Dateioperationen in einem Wegwerfordner und auf einem Wegwerf-Laufwerk.
set -euo pipefail
cd "$(dirname "$0")"
WORK="$(mktemp -d)"
trap 'hdiutil detach "$WORK/vol" >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT
mkdir "$WORK/vol" "$WORK/files"
hdiutil create -size 50m -fs APFS -volname Test "$WORK/test.dmg" >/dev/null
hdiutil attach "$WORK/test.dmg" -mountpoint "$WORK/vol" -nobrowse >/dev/null
xcrun swiftc -swift-version 5 Sources/Model.swift Sources/Transfer.swift Sources/Servers.swift Sources/Updates.swift Tests/main.swift -o "$WORK/test"
"$WORK/test" "$WORK/files" "$WORK/vol"
