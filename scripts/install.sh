#!/bin/bash
# Install MDWatch to /Applications and register it with macOS.
#
#   ./scripts/install.sh              # install and register
#   ./scripts/install.sh --default    # also make it the default for Markdown files
#
# Run ./build.sh first. The --default flag triggers a macOS confirmation dialog
# per file type; that prompt is the system asking you, and it cannot be skipped.
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="build/MDWatch.app"
DEST="/Applications/MDWatch.app"
BUNDLE_ID="app.mdwatch.MDWatch"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

[ -d "$SRC" ] || { echo "No $SRC. Run ./build.sh first."; exit 1; }

# Ask a running MDWatch to quit — never kill it. A quit lets it save, or ask about, unsaved
# work; a kill would throw that work away. If it is still running after the wait, it is
# asking the user something: stop here and let them answer.
if pgrep -f "$DEST/Contents/MacOS/MDWatch\$" >/dev/null 2>&1; then
  echo "==> Asking the running MDWatch to quit…"
  osascript -e 'tell application id "app.mdwatch.MDWatch" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    pgrep -f "$DEST/Contents/MacOS/MDWatch\$" >/dev/null 2>&1 || break
    sleep 0.5
  done
  if pgrep -f "$DEST/Contents/MacOS/MDWatch\$" >/dev/null 2>&1; then
    echo "MDWatch is still running — it is probably asking about unsaved changes."
    echo "Answer it, then run this script again. Nothing was installed."
    exit 1
  fi
fi

# Every copy sharing this bundle id competes to be the handler, and LaunchServices
# does not prefer /Applications. A stale build directory silently wins, and then the
# association breaks on the next rebuild. Unregister them before installing.
echo "==> Clearing other registrations…"
# `grep` exits 1 when it matches nothing, which under `set -e -o pipefail` aborts the
# script exactly when there is nothing to clean up. Collect first, then loop.
stale_list=$("$LSREG" -dump 2>/dev/null | grep -oE "/[^ ]*MDWatch\.app" | sort -u || true)
while read -r stale; do
  [ -n "$stale" ] || continue
  [ "$stale" = "$DEST" ] && continue
  "$LSREG" -u "$stale" 2>/dev/null && echo "    unregistered $stale"
done <<< "$stale_list"

echo "==> Installing to ${DEST}…"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
./scripts/sign.sh "$DEST" || echo "    (codesign skipped)"
# Ad-hoc signed builds are quarantined; without this the first launch is blocked.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
"$LSREG" -f "$DEST"

if [ "${1:-}" = "--default" ]; then
  echo "==> Setting MDWatch as the default for Markdown…"
  echo "    macOS will ask you to confirm. Answer yes to each prompt."
  TMP=$(mktemp -d)
  cat > "$TMP/h.swift" <<'SWIFT'
import Foundation
import CoreServices
import UniformTypeIdentifiers
let id = "app.mdwatch.MDWatch"
for ext in ["md", "markdown", "mdown", "mkd"] {
    guard let t = UTType(filenameExtension: ext) else { continue }
    _ = LSSetDefaultRoleHandlerForContentType(t.identifier as CFString, .all, id as CFString)
    usleep(400_000)
    let now = (LSCopyDefaultRoleHandlerForContentType(t.identifier as CFString, .all)?
                 .takeRetainedValue() as String?) ?? "none"
    print("    .\(ext) -> \(now)")
}
SWIFT
  swiftc -O "$TMP/h.swift" -o "$TMP/h" && "$TMP/h"
  rm -rf "$TMP"
fi

# The `mdw` command: a link to the copy inside the app, so it updates with the app.
mkdir -p "$HOME/.local/bin"
ln -sf "$DEST/Contents/Resources/mdw" "$HOME/.local/bin/mdw"
echo "==> mdw installed at ~/.local/bin/mdw"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "    Add ~/.local/bin to your PATH to use it.";; esac
# Services ("Open in MDWatch", "New Markdown File in MDWatch") are read from the app at login;
# this makes them appear now.
/System/Library/CoreServices/pbs -update 2>/dev/null || true

# Finder's right-click item. Registering and switching it on is all that can be done from
# here; whether Finder then shows it is Finder's decision (System Settings > General >
# Login Items & Extensions > Finder lists it).
EXT="$DEST/Contents/PlugIns/MDWatchFinderSync.appex"
if [ -d "$EXT" ]; then
  pluginkit -a "$EXT" 2>/dev/null || true
  pluginkit -e use -i app.mdwatch.MDWatch.FinderSync 2>/dev/null || true
  echo "==> Finder extension: $(pluginkit -m -i app.mdwatch.MDWatch.FinderSync 2>/dev/null | head -1 | sed 's/^ *//' || echo 'not registered')"
fi

# Unregistering the build copy does not stick: macOS re-scans the directory and adds
# it back, so a second MDWatch keeps appearing in Open With and can win the Markdown
# handler race. The only reliable fix is for the bundle not to be there. It is a build
# artefact — ./build.sh recreates it in seconds.
rm -rf "$SRC"
echo "    Removed $SRC — a second bundle on disk is a second app to macOS."

echo "==> Done. $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist") installed."
echo "    Run ./build.sh && ./scripts/install.sh to update it."
