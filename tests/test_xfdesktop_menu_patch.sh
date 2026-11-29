#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATCH="$ROOT/branding/windows-compat/xfdesktop-4.18.1-menu.patch"

test -s "$PATCH"
grep -q 'ezhou-windows-menu' "$PATCH"
grep -q 'ezhou-desktop-new-folder' "$PATCH"
grep -q 'ezhou-desktop-show' "$PATCH"
grep -q 'xfdesktop-settings' "$PATCH"

echo "xfdesktop menu patch tests passed"
