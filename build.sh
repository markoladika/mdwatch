#!/bin/bash
# REQ-706 — SPM build, then bundle assembly. Replaces the direct `swiftc` call.
# REQ-401/402 — a double-clickable, ad-hoc signed .app.
# D3 — Apple Silicon only for v0.1.0.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MDWatch"
VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"   # REQ-406
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"

echo "==> Checking module boundaries…"
./scripts/check-boundaries.sh                        # REQ-707

echo "==> Checking contrast…"
python3 scripts/check-contrast.py >/dev/null && echo "   ✓ WCAG AA, both themes (DM6)" \
  || { python3 scripts/check-contrast.py; exit 1; }  # REQ-1403

echo "==> Building (release)…"
swift build -c release

echo "==> Assembling bundle…"
rm -rf "$APP"
mkdir -p "$MACOS" "$RES"
cp ".build/release/MDWatchApp" "$MACOS/$APP_NAME"

cp Resources/index.html \
   Resources/toastui-editor-all.min.js \
   Resources/toastui-editor.min.css \
   Resources/cm-markdown.min.js \
   "$RES/"
[ -f "Resources/AppIcon.icns" ] && cp Resources/AppIcon.icns "$RES/"   # REQ-403

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>app.mdwatch.MDWatch</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing…"
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "   (codesign skipped)"

echo "==> Done: $APP  (v$VERSION)"
