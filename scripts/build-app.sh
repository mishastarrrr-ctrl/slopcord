#!/bin/bash
# Builds build/Slopcord.app. Needs macOS 26+ and Apple's command line tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Slopcord
app=build/Slopcord.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Slopcord" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.slopcord.app</string>
    <key>CFBundleName</key><string>Slopcord</string>
    <key>CFBundleExecutable</key><string>Slopcord</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $PWD/$app"
