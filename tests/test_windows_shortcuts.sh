#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

BOT="$TMP/bottle"
DESK="$TMP/desktop"
mkdir -p "$BOT/drive_c/Program Files/Demo" "$DESK"
printf 'MZ' > "$BOT/drive_c/Program Files/Demo/Demo.exe"
printf 'MZ' > "$BOT/drive_c/Program Files/Demo/uninstall.exe"

BOTTLE_PATH="$BOT" DESKTOP_DIR="$DESK" BOTTLE_NAME="Windows Apps" \
  sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts"

test "$(find "$DESK" -name '*.desktop' | wc -l)" -eq 1
grep -q '^Name=Demo$' "$DESK/Demo.desktop"
grep -q 'X-Ezhou-Bottle=Windows Apps' "$DESK/Demo.desktop"
grep -q '^Exec=/usr/local/bin/ezhou-windows-run' "$DESK/Demo.desktop"

echo "windows shortcut tests passed"
