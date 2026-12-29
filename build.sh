#!/bin/bash
# Baut Doppelfinder.app in den Ordner "build". Braucht nur die Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift fehlt. Bitte ausführen: xcode-select --install"
  exit 1
fi

# Version zählt automatisch: CI-Nummer, sonst Anzahl der Commits.
NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 0)}"
ARCH="${ARCH:-arm64}"
APP="build/Doppelfinder.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

xcrun swiftc -O -swift-version 5 -target "${ARCH}-apple-macos12.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/Doppelfinder"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Doppelfinder</string>
  <key>CFBundleExecutable</key><string>Doppelfinder</string>
  <key>CFBundleIdentifier</key><string>de.krichel.doppelfinder</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.${NUMBER}</string>
  <key>CFBundleVersion</key><string>${NUMBER}</string>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>CFBundleLocalizations</key><array><string>de</string></array>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSLocalNetworkUsageDescription</key><string>Doppelfinder sucht im lokalen Netz nach Servern und Freigaben.</string>
  <key>NSBonjourServices</key>
  <array>
    <string>_smb._tcp</string><string>_afpovertcp._tcp</string><string>_nfs._tcp</string>
    <string>_webdav._tcp</string><string>_webdavs._tcp</string><string>_ftp._tcp</string>
  </array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Icon in allen Größen, die macOS erwartet.
SET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$SET" "$APP/Contents/Resources"
for S in 16 32 128 256 512; do
  sips -z $S $S Icon/AppIcon.png --out "$SET/icon_${S}x${S}.png" >/dev/null
  sips -z $((S * 2)) $((S * 2)) Icon/AppIcon.png --out "$SET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
test -s "$APP/Contents/Resources/AppIcon.icns"
echo "Fertig: $(pwd)/$APP (Version 0.1.${NUMBER})"
