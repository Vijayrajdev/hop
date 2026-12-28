#!/bin/bash
# Builds Hop.app next to this script. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/Hop.app/Contents/MacOS" "$T/Hop.app/Contents/Resources" "$T/i.iconset"
swiftc -swift-version 5 -target $(uname -m)-apple-macosx14.0 Sources/{Core,Extras,Probe}.swift Tests/main.swift -o "$T/tests" & a=$!
swiftc -swift-version 5 -O -parse-as-library -target $(uname -m)-apple-macosx14.0 Sources/*.swift -o "$T/Hop.app/Contents/MacOS/Hop" & b=$!
(swiftc Tools/icon.swift -o "$T/icon" && "$T/icon" "$T/i.iconset" && iconutil -c icns "$T/i.iconset" -o "$T/Hop.app/Contents/Resources/Hop.icns") & c=$!
wait $a; wait $b; wait $c
"$T/tests"
cat > "$T/Hop.app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.hop.wifimonitor</string>
<key>CFBundleName</key><string>Hop</string>
<key>CFBundleExecutable</key><string>Hop</string>
<key>CFBundleIconFile</key><string>Hop</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Hop checks how quickly your router responds.</string>
</dict></plist>
P
cp LICENSE "$T/Hop.app/Contents/Resources/LICENSE"
codesign --force -s - "$T/Hop.app"
rm -rf Hop.app; mv "$T/Hop.app" Hop.app
echo "Built $(pwd)/Hop.app"
