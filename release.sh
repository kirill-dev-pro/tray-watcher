#!/bin/sh
# Makes build/release/Tray-Watcher.zip: signed with the Developer ID, notarized, with the ticket stapled.
# The name has no version, so that the page's link to releases/latest/download stays the same.
#
#   VERSION=1.0.0 ./release.sh
#   gh release create v1.0.0 build/release/* --title "Tray Watcher 1.0.0" --notes "…"
set -eu
cd "$(dirname "$0")"
: "${VERSION:?set the version: VERSION=1.0.0 ./release.sh}"
SIGN_ID=${SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}
export VERSION SIGN_ID BUILD="${BUILD:-$(date +%Y%m%d%H%M)}"
./build.sh --no-install
app="build/Tray Watcher.app" out=build/release
rm -rf "$out"; mkdir -p "$out"
ditto -c -k --keepParent "$app" "$out/notarize.zip"
xcrun notarytool submit "$out/notarize.zip" --keychain-profile "${NOTARY_PROFILE:-agentic-context}" --wait
rm "$out/notarize.zip"
xcrun stapler staple "$app"
spctl --assess --type execute "$app"
ditto -c -k --keepParent "$app" "$out/Tray-Watcher.zip"
(cd "$out" && shasum -a 256 Tray-Watcher.zip > SHA256SUMS)
