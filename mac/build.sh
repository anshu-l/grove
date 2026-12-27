#!/bin/zsh
# Builds dist/Grove.app, dist/Grove.dmg and dist/Grove-mac.zip with Command Line Tools only. No Xcode needed.
# The app is signed ad hoc: macOS blocks the first opening of a downloaded copy until System Settings, Privacy & Security, Open Anyway.
set -euo pipefail
ROOT="${0:A:h}"
cd "$ROOT"
VERSION="${GROVE_VERSION:-1.1.0}"
source support/flags.sh

# One app for Apple silicon and Intel. GROVE_ARCHS=arm64 builds faster while developing.
BINS=()
for arch in ${=GROVE_ARCHS:-arm64 x86_64}; do
  opts=(-c release "${FLAGS[@]}" --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch" --product Grove)
  swift build "${opts[@]}"
  BINS+=("$(swift build "${opts[@]}" --show-bin-path)/Grove")
done

# Made aside and swapped in at the end, so a copy that is running or being started is never half there.
mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/.new"
APP="$OUT/Grove.app"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Grove"
strip -x "$APP/Contents/MacOS/Grove"

if [[ ! -f support/Grove.icns ]]; then
  set="$ROOT/.build/Grove.iconset"
  mkdir -p "$set"
  swiftc -o .build/icon "${PLAIN[@]}" support/icon.swift
  .build/icon "$set"
  iconutil -c icns "$set" -o support/Grove.icns
fi
cp support/Grove.icns "$APP/Contents/Resources/Grove.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.grove.mac</string>
<key>CFBundleName</key><string>Grove</string>
<key>CFBundleDisplayName</key><string>Grove</string>
<key>CFBundleExecutable</key><string>Grove</string>
<key>CFBundleIconFile</key><string>Grove</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Grove listens only while the Listening screen is open, to turn what you say into tasks. The sound is never saved.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Grove turns what you say into tasks. On most Macs this happens on the Mac itself.</string>
<key>NSLocalNetworkUsageDescription</key><string>Your phone finds this Mac on your Wi-Fi to keep your tasks the same on both. Nothing goes to a server.</string>
<key>NSBonjourServices</key><array><string>_grove._tcp</string></array>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>app.grove.mac</string><key>CFBundleURLSchemes</key><array><string>grove</string></array></dict></array>
</dict></plist>
PLIST
plutil -lint -s "$APP/Contents/Info.plist"

codesign --force --options runtime --entitlements support/Grove.entitlements --sign - "$APP"
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" "$OUT/Grove-mac.zip"
# The usual disk image: drag Grove onto Applications.
mkdir "$OUT/image"
ditto "$APP" "$OUT/image/Grove.app"
ln -s /Applications "$OUT/image/Applications"
hdiutil create -quiet -volname Grove -srcfolder "$OUT/image" -fs HFS+ -format UDZO "$OUT/Grove.dmg"
rm -rf "$OUT/image"
rm -rf "$ROOT/dist/Grove.app"
mv "$APP" "$ROOT/dist/Grove.app"
mv -f "$OUT/Grove-mac.zip" "$ROOT/dist/Grove-mac.zip"
mv -f "$OUT/Grove.dmg" "$ROOT/dist/Grove.dmg"
rmdir "$OUT"
APP="$ROOT/dist/Grove.app"
du -sh "$APP" | cut -f1
echo "Built $APP"
