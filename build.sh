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
[ -f "Resources/MarkdownDoc.icns" ] && cp Resources/MarkdownDoc.icns "$RES/"   # REQ-1723

# The `mdw` command, and the Finder toolbar button that makes a new file in the folder of
# the front Finder window. Both only build a mdwatch:// link and hand it to the system.
install -m 755 scripts/mdw "$RES/mdw"
osacompile -o "$RES/New Markdown File.app" scripts/new-file-here.applescript 2>/dev/null \
  && cp Resources/AppIcon.icns "$RES/New Markdown File.app/Contents/Resources/applet.icns" \
  || echo "   (Finder toolbar button skipped: osacompile failed)"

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

  <!-- mdwatch://open?path=…&line=…  ·  mdwatch://new?dir=…
       What a clicked link, the mdw command and the Finder button all send. -->
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>app.mdwatch.MDWatch.link</string>
      <key>CFBundleURLSchemes</key><array><string>mdwatch</string></array>
    </dict>
  </array>

  <!-- Services menu: a path selected in any app, and a folder selected in Finder. -->
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Open in MDWatch</string></dict>
      <key>NSMessage</key><string>openTextService</string>
      <key>NSPortName</key><string>$APP_NAME</string>
      <key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>New Markdown File in MDWatch</string></dict>
      <key>NSMessage</key><string>newFileService</string>
      <key>NSPortName</key><string>$APP_NAME</string>
      <key>NSSendFileTypes</key><array><string>public.folder</string></array>
      <key>NSRequiredContext</key><dict><key>NSApplicationIdentifier</key><string>com.apple.finder</string></dict>
    </dict>
  </array>
  <key>NSAppleEventsUsageDescription</key><string>The MDWatch Finder button asks Finder which folder its front window shows.</string>

  <!-- REQ-404 — double-clicking a Markdown file opens it here.
       Viewer, not Editor: MDWatch does not own these files, it reads them, and
       claiming ownership makes macOS offer it as the default for plain .txt too.
       LSHandlerRank Alternate for the same reason — Markdown files usually
       already have a handler, and hijacking it silently would be rude. -->
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Markdown Document</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>CFBundleTypeIconFile</key><string>MarkdownDoc</string>
      <!-- Markdown UTIs only. public.plain-text is a supertype covering .txt,
           .log, source files and most config — claiming it attaches MarkdownDoc
           to nearly every text file on the disk, and every one of those becomes
           an icon lookup. Same reason .txt is not in the extension list. -->
      <key>LSItemContentTypes</key>
      <array>
        <string>net.daringfireball.markdown</string>
      </array>
      <key>CFBundleTypeExtensions</key>
      <array>
        <string>md</string><string>markdown</string><string>mdown</string>
        <string>mkd</string>
      </array>
    </dict>
  </array>

  <!-- Markdown has no system-declared UTI on macOS, so import the de-facto one
       rather than mint our own. Declaring it exported would claim authorship of
       a type we did not define. -->
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>net.daringfireball.markdown</string>
      <key>UTTypeDescription</key><string>Markdown Document</string>
      <!-- REQ-1723 — a drawn document icon. UTTypeIconSystemGenerated was tried
           first and yields the plain system text page, not a badged one; pointing
           UTTypeIconFile at AppIcon yields the bare app icon, which reads as an app
           rather than a file. Drawing it is the only way to get a page + mark. -->
      <key>UTTypeIconFile</key><string>MarkdownDoc</string>
      <key>UTTypeConformsTo</key>
      <array><string>public.plain-text</string></array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>md</string><string>markdown</string><string>mdown</string><string>mkd</string>
        </array>
      </dict>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Finder's right-click menu: "New Markdown File in MDWatch", on a folder or on empty space.
# A Finder Sync extension — the only thing that can put an item there.
echo "==> Building the Finder extension…"
EXT="$APP/Contents/PlugIns/MDWatchFinderSync.appex"
mkdir -p "$EXT/Contents/MacOS"
sed "s/__VERSION__/$VERSION/g" FinderExtension/Info.plist > "$EXT/Contents/Info.plist"
swiftc -O -module-name MDWatchFinderSync -parse-as-library -application-extension \
  -target arm64-apple-macos13.0 -framework Cocoa -framework FinderSync \
  -Xlinker -e -Xlinker _NSExtensionMain \
  FinderExtension/FinderSync.swift -o "$EXT/Contents/MacOS/MDWatchFinderSync" 2>/dev/null \
  || { echo "   (Finder extension skipped: it did not compile)"; rm -rf "$APP/Contents/PlugIns"; }

echo "==> Ad-hoc signing…"
./scripts/sign.sh "$APP" || echo "   (codesign skipped)"

# macOS registers any .app it finds, so every build adds a second MDWatch to
# Open With and to the Markdown handler list — and LaunchServices does not prefer
# /Applications, so the build directory can silently win. Withdraw it immediately;
# scripts/install.sh is the only thing that should register a copy.
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[ -x "$LSREG" ] && "$LSREG" -u "$APP" 2>/dev/null || true

echo "==> Done: $APP  (v$VERSION)"
