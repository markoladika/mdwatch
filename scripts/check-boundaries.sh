#!/bin/bash
# REQ-707 — the dependency rule, enforced mechanically.
#
# SPM's target graph already stops MDCore importing MDUI/MDBridge/MDPlatform.
# What it cannot catch is MDCore reaching for a platform framework directly,
# which is exactly what defect A2 was. This does.
#
# Exit criterion 2 of Phase 1.
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0

# Code only — comments naming a forbidden API are documentation, not a violation.
scan() {  # scan <dir> <extended-regex>
  find "$1" -name '*.swift' -print0 \
    | xargs -0 grep -nE "$2" /dev/null 2>/dev/null \
    | grep -vE ':[0-9]+: *//'
}

# --- MDCore must import nothing platform-specific (REQ-702) ---
if scan Sources/MDCore '^import (AppKit|WebKit|Cocoa|SwiftUI|UIKit)$'; then
  echo "✗ MDCore imports a platform framework — REQ-702 violated."
  fail=1
fi

# --- and must not reach around the ports (REQ-704) ---
if scan Sources/MDCore 'UserDefaults|DispatchSource|NSOpenPanel|NSAlert|FileManager\.default'; then
  echo "✗ MDCore uses a host API directly — inject it through a port instead (REQ-704)."
  fail=1
fi

# --- MDPlatform stays Foundation-only so it ports cleanly ---
if scan Sources/MDPlatform '^import (AppKit|WebKit|Cocoa|SwiftUI)$'; then
  echo "✗ MDPlatform imports AppKit — UI belongs in MDUI."
  fail=1
fi

# --- nothing above the platform layer touches the disk itself ---
# The window froze because files were opened, stat'ed and read on the main thread. All of
# it now goes through FileSystemPort.run, which cannot run on the main thread.
if scan Sources/MDUI 'FileManager|fileExists|(Data|String)\(contentsOf:|\.write\(to:' \
   || scan Sources/MDWatchApp 'FileManager|fileExists|(Data|String)\(contentsOf:|\.write\(to:'; then
  echo "✗ UI code touches the disk directly — go through FileSystemPort.run."
  fail=1
fi

# --- a file URL is never built by asking the disk ---
if scan Sources 'URL\(fileURLWithPath: [^)]*\)' | grep -v 'isDirectory'; then
  echo "✗ URL(fileURLWithPath:) without isDirectory stats the path — use URL.file(_:)."
  fail=1
fi

# --- a file only shrinks; a new file stays small (the Size rule) ---
big=$(find Sources -name '*.swift' -exec wc -l {} + | awk '$2 != "total" && $1 > 500 { print "    " $1 " lines  " $2 }')
if [ -n "$big" ]; then
  echo "✗ Source files over 500 lines — split by job:"
  echo "$big"
  fail=1
fi

if [ "$fail" -eq 0 ]; then
  echo "✓ Module boundaries clean, no disk access above the platform layer, no file over 500 lines."
fi
exit "$fail"
