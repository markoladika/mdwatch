#!/bin/bash
# Everything, with one command. Green here is the definition of done for a change.
#
#   ./scripts/check.sh            all of it (several minutes; needs s20 for the remote parts)
#   ./scripts/check.sh --fast     no corpus, no smoke scenarios
#
# Layers: boundaries -> unit (swift) -> unit (web) -> the real page in WebKit ->
#         the corpus of real files -> the built app, driven without a mouse.
set -uo pipefail
cd "$(dirname "$0")/.."
failed=()
step() {  # step <name> <command...>
  local name="$1"; shift
  printf '\n==> %s\n' "$name"
  if "$@"; then echo "    ok: $name"; else echo "    FAILED: $name"; failed+=("$name"); fi
}

step "boundaries" ./scripts/check-boundaries.sh
step "swift tests" bash -c 'out=$(swift test 2>&1); echo "$out" | grep -E "error:|Executed [0-9]+ tests" | tail -6; echo "$out" | grep -q "with 0 failures" && ! echo "$out" | grep -q "error:"'
step "web unit tests" bash -c 'cd web && npm test --silent 2>&1 | grep -E "^ℹ (tests|pass|fail)|^✖"; test "${PIPESTATUS[0]}" -eq 0'
step "web bundle is current" bash -c 'cd web && cp ../Resources/cm-markdown.min.js /tmp/mdw-bundle-before.js && npm run build --silent >/dev/null 2>&1 && cmp -s ../Resources/cm-markdown.min.js /tmp/mdw-bundle-before.js'
step "page tests (WebKit)" bash -c 'cd web && npm run test:page --silent 2>&1 | grep -E "^ℹ (tests|pass|fail)|^✖"; test "${PIPESTATUS[0]}" -eq 0'

if [ "${1:-}" != "--fast" ]; then
  step "corpus of real files" bash -c 'cd web && node tests/corpus.mjs --extra "$HOME/dev/producting.ai/orchestration" --limit 150 2>&1 | grep -E "^files|^T3|^PASS|^FAIL"; test "${PIPESTATUS[0]}" -eq 0'
  step "build" bash -c './build.sh >/dev/null'
  step "app scenarios" python3 scripts/smoke/run.py
fi

echo
if [ ${#failed[@]} -eq 0 ]; then echo "ALL GREEN"; else printf 'FAILED: %s\n' "${failed[@]}"; exit 1; fi
