#!/bin/bash
# Packages build/MDViewer.app into dist/ as a .zip and a .dmg. Run ./build.sh first.
# Ad-hoc builds trigger a Gatekeeper warning on other Macs; a Developer ID build + notarization avoids it.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/MDViewer.app
[ -d "$APP" ] || { echo "Run ./build.sh first"; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
mkdir -p dist
ditto -c -k --keepParent "$APP" "dist/MDViewer-$VERSION.zip"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "dist/MDViewer-$VERSION.dmg"
hdiutil create -quiet -volname "MDViewer $VERSION" -srcfolder "$STAGE" -ov -format UDZO "dist/MDViewer-$VERSION.dmg"
rm -rf "$STAGE"
ls -lh dist
