#!/bin/bash
# Builds build/MDViewer.app: universal (arm64 + x86_64), sandboxed, ad-hoc signed, with the Quick Look preview
# extension inside. Needs only Xcode or the Command Line Tools.
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" ./build.sh   signs for distribution instead
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
IDENTITY="${SIGN_IDENTITY:--}"                       # "-" = ad-hoc
SIGN_OPTS=()
if [ "$IDENTITY" != "-" ]; then SIGN_OPTS=(--options runtime --timestamp); fi   # notarization needs hardened runtime

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MDViewer"
APP=build/MDViewer.app
APPEX="$APP/Contents/PlugIns/MDViewerQL.appex"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MDViewer"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/web "$APP/Contents/Resources/web"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Quick Look preview extension: no Xcode project needed, but it must be an extension binary
# (entry point NSExtensionMain) living in Contents/PlugIns. Built per architecture, then joined.
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -application-extension -module-name MDViewerQL \
    -target "$arch-apple-macos14.0" \
    Sources/MDViewerQL/PreviewViewController.swift Sources/MDViewer/BundleSchemeHandler.swift \
    -framework AppKit -framework QuickLookUI -framework WebKit \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "build/MDViewerQL.$arch"
done
lipo -create build/MDViewerQL.arm64 build/MDViewerQL.x86_64 -output "$APPEX/Contents/MacOS/MDViewerQL"
rm -f build/MDViewerQL.arm64 build/MDViewerQL.x86_64
cp MDViewerQL-Info.plist "$APPEX/Contents/Info.plist"
cp -R Resources/web "$APPEX/Contents/Resources/web"

# One version number (the VERSION file) for the app and its extension.
for plist in "$APP/Contents/Info.plist" "$APPEX/Contents/Info.plist"; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$plist"
done

# Sign inside-out: extension first, then the app that contains it.
codesign --force --sign "$IDENTITY" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} --entitlements MDViewerQL.entitlements "$APPEX"
codesign --force --sign "$IDENTITY" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} --entitlements MDViewer.entitlements "$APP"
echo "Built $APP  v$VERSION ($BUILD)  [$(lipo -archs "$APP/Contents/MacOS/MDViewer")]  signed: $([ "$IDENTITY" = "-" ] && echo ad-hoc || echo "$IDENTITY")"
