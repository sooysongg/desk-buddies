#!/bin/zsh
# Builds Memoji Probe.app next to this script (no Xcode project needed).
set -euo pipefail
cd "$(dirname "$0")"

APP="Memoji Probe.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Memoji Probe</string>
  <key>CFBundleIdentifier</key><string>dev.deskbuddies.memojiprobe</string>
  <key>CFBundleExecutable</key><string>MemojiProbe</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

swiftc -O -swift-version 5 -target arm64-apple-macos15.0 \
  main.swift -o "$APP/Contents/MacOS/MemojiProbe"
codesign --force --sign - "$APP" >/dev/null
echo "Built $PWD/$APP"
