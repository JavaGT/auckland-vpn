#!/usr/bin/env bash
#
# Build + package "Auckland VPN.app" (menu bar UI for auckland-vpn).
#
#   ./package.sh            build a universal (arm64 + x86_64) release binary
#                           and assemble build/"Auckland VPN.app"
#   ./package.sh --native   build for the host architecture only (faster local dev)
#   ./package.sh --zip      also produce build/AucklandVPN.zip (+ .sha256)
#
# Signing: set DEVELOPER_ID_APP="Developer ID Application: ..." for a
# hardened-runtime Developer ID signature; otherwise the app is ad-hoc
# signed (fine locally, Gatekeeper warns on other Macs).
#
# Bump the version in Info.plist (CFBundleShortVersionString) and tag the
# release as menubar-v<version> — the in-app updater looks for exactly that,
# and CI fails the release if tag and Info.plist disagree.
#
set -euo pipefail
cd "$(dirname "$0")"

ZIP=0
NATIVE=0
for arg in "$@"; do
  case "$arg" in
    --zip) ZIP=1 ;;
    --native) NATIVE=1 ;;
    *)
      echo "Unknown option: $arg (expected --zip and/or --native)" >&2
      exit 2
      ;;
  esac
done

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
APP_NAME="Auckland VPN"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

echo "Building AucklandVPN $VERSION (release)..."
if [ "$NATIVE" -eq 1 ]; then
  swift build --product AucklandVPN --configuration release
  BINARY=".build/release/AucklandVPN"
else
  swift build --product AucklandVPN --configuration release --arch arm64 --arch x86_64
  # With multiple --arch flags SwiftPM writes products under
  # .build/apple/Products/Release/; fall back to the classic path.
  if [ -f ".build/apple/Products/Release/AucklandVPN" ]; then
    BINARY=".build/apple/Products/Release/AucklandVPN"
  else
    BINARY=".build/release/AucklandVPN"
  fi
fi

echo "Assembling $APP..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/AucklandVPN"
cp "../auckland-vpn" "$APP/Contents/Resources/auckland-vpn"
chmod +x "$APP/Contents/Resources/auckland-vpn"
cp "Info.plist" "$APP/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
  cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
  echo "Warning: Resources/AppIcon.icns not found — app will use a generic icon." >&2
fi
echo "Binary architectures: $(lipo -info "$APP/Contents/MacOS/AucklandVPN")"

if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  echo "Signing with Developer ID: $DEVELOPER_ID_APP..."
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$APP"
else
  echo "No DEVELOPER_ID_APP set — ad-hoc signing. This build is ad-hoc signed;"
  echo "on other Macs Gatekeeper will warn (right-click the app → Open to allow it)."
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP" && echo "Signature OK."

if [ "$ZIP" -eq 1 ]; then
  (cd "$BUILD_DIR" && ditto -c -k --keepParent "$APP_NAME.app" AucklandVPN.zip)
  (cd "$BUILD_DIR" && shasum -a 256 AucklandVPN.zip > AucklandVPN.zip.sha256)
  echo "Wrote $BUILD_DIR/AucklandVPN.zip"
  echo "Wrote $BUILD_DIR/AucklandVPN.zip.sha256"
fi

echo "Done: $APP"
echo "Run it with: open \"$APP\""
