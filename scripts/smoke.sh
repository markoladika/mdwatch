#!/bin/bash
# Builds the app and drives it through the smoke scenarios. Pass scenario ids to run some.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${SKIP_BUILD:-0}" = 1 ] || ./build.sh >/dev/null
exec python3 scripts/smoke/run.py "$@"
