#!/bin/bash
# Ad-hoc signs an MDWatch.app the one right way. Used by build.sh and install.sh.
#
# Order matters: `--deep` re-signs the Finder extension WITHOUT its sandbox entitlement,
# and macOS will not load a Finder extension that is not sandboxed. So: everything deep
# first, then the extension with its entitlement, then the outer app once more (not deep)
# so its seal covers the extension as finally signed.
set -euo pipefail
APP="$1"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
EXT="$APP/Contents/PlugIns/MDWatchFinderSync.appex"

codesign --force --deep --sign - "$APP" 2>/dev/null
if [ -d "$EXT" ]; then
  codesign --force --sign - --entitlements "$HERE/FinderExtension/FinderSync.entitlements" "$EXT" 2>/dev/null
  codesign --force --sign - "$APP" 2>/dev/null
fi
