#!/bin/bash
# Builds build/Skerry.app, and with --dmg also build/Skerry.dmg for releases.
# Needs only the Xcode command line tools.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Skerry"
APP=build/Skerry.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Skerry"
strip -Sx "$APP/Contents/MacOS/Skerry"      # drop debug info, which includes local paths
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>local.skerry.app</string>
    <key>CFBundleName</key><string>Skerry</string>
    <key>CFBundleExecutable</key><string>Skerry</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Skerry shows your next event and lets you join its call.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Skerry shows what is playing in Spotify and Music, and controls playback.</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--dmg" ]]; then
    STAGE="$(mktemp -d)"
    trap 'rm -rf "$STAGE"' EXIT
    ditto "$APP" "$STAGE/Skerry.app"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -quiet -ov -volname Skerry -srcfolder "$STAGE" -format UDZO build/Skerry.dmg
    echo "Built build/Skerry.dmg"
fi
