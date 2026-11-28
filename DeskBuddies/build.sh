#!/bin/zsh
# Builds Desk Buddies.app next to this script (no Xcode project needed).
set -euo pipefail
cd "$(dirname "$0")"

APP="Desk Buddies.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp web/DeskBuddies.html "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Desk Buddies</string>
  <key>CFBundleDisplayName</key><string>Desk Buddies</string>
  <key>CFBundleIdentifier</key><string>dev.deskbuddies.app</string>
  <key>CFBundleExecutable</key><string>DeskBuddies</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>15.4</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Desk Buddies shows you as "In a meeting" during calendar events. Only that status is shared, never event details.</string>
  <key>NSCalendarsUsageDescription</key><string>Desk Buddies shows you as "In a meeting" during calendar events. Only that status is shared, never event details.</string>
</dict>
</plist>
PLIST

swiftc -O -swift-version 5 -target arm64-apple-macos15.4 \
  Sources/*.swift -o "$APP/Contents/MacOS/DeskBuddies"
codesign --force --sign - "$APP" >/dev/null
echo "Built $PWD/$APP"
