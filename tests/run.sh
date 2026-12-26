#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

command -v node >/dev/null 2>&1 || {
    echo "Node.js 18+ is required for fast tests (apt install nodejs)." >&2
    exit 1
}

node --test tests/test_desktop_config.mjs tests/test_software_center.mjs \
    tests/test_local_ai.mjs tests/test_ai_desktop.mjs tests/test_ai_advanced.mjs \
    tests/test_r38_fixes.mjs tests/test_r39_harness.mjs tests/test_r40_desktop_usability.mjs
