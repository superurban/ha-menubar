#!/bin/zsh
set -e
cd "$(dirname "$0")"
APP="HA MenuBar.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
swiftc -O -parse-as-library main.swift -o "$APP/Contents/MacOS/HAMenuBar"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>de</string><string>es</string><string>fr</string><string>zh-Hans</string></array>
<key>CFBundleExecutable</key><string>HAMenuBar</string>
<key>CFBundleIdentifier</key><string>io.github.superurban.hamenubar</string>
<key>CFBundleName</key><string>HA MenuBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force -s - "$APP"
echo "Done: $PWD/$APP"
