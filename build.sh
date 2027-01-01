#!/bin/sh
# Builds "Tray Watcher.app" and puts it in /Applications. ./build.sh --no-install only builds.
set -e
cd "$(dirname "$0")"
app="build/Tray Watcher.app"
rm -rf "$app"; mkdir -p "$app/Contents/MacOS"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o "$app/Contents/MacOS/Tray Watcher"
cat > "$app/Contents/Info.plist" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.kcrz.tray-watcher</string>
  <key>CFBundleName</key><string>Tray Watcher</string>
  <key>CFBundleExecutable</key><string>Tray Watcher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION:-0.0.0}</string>
  <key>CFBundleVersion</key><string>${BUILD:-1}</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHumanReadableCopyright</key><string>© 2027 Kirill Chuprov</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
XML
mkdir -p "$app/Contents/Resources"; cp AppIcon.icns "$app/Contents/Resources/"
# SIGN_ID: a Developer ID, for a release
if [ -n "${SIGN_ID:-}" ]; then codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$app"; else codesign --force --sign - "$app"; fi
"$app/Contents/MacOS/Tray Watcher" --self-test
[ "$1" = --no-install ] && exit 0
pkill -TERM -xf "/Applications/Tray Watcher.app/Contents/MacOS/Tray Watcher" || true   # and wait: a new copy leaves at once while the old one runs
while pgrep -xf "/Applications/Tray Watcher.app/Contents/MacOS/Tray Watcher" >/dev/null; do sleep 0.2; done
rm -rf "/Applications/Tray Watcher.app"
cp -R "$app" /Applications/
open "/Applications/Tray Watcher.app"
