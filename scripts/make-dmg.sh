#!/bin/bash
# Packages build/MDWatch.app into a drag-to-Applications disk image.
# Uses hdiutil, which ships with macOS. No extra tooling needed.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(cat VERSION)"
APP="build/MDWatch.app"
DMG="build/MDWatch-${VERSION}.dmg"
STAGE="build/_dmg"

[ -d "$APP" ] || { echo "No $APP. Run ./build.sh first."; exit 1; }

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "MDWatch $VERSION" \
  -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

echo "$DMG"
shasum -a 256 "$DMG" | awk '{print "sha256 " $1}'
