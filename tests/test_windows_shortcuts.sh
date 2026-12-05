#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

BOT="$TMP/bottle"
DESK="$TMP/desktop"
START="$BOT/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs"
mkdir -p "$START/Firefox" \
  "$BOT/drive_c/Program Files/Internet Explorer" \
  "$BOT/drive_c/Program Files/Windows NT/Accessories" \
  "$BOT/drive_c/Program Files/Windows Media Player" \
  "$DESK"
printf 'MZ' > "$START/Firefox/Firefox.lnk"
printf 'MZ' > "$START/Firefox/Uninstall Firefox.exe"
printf 'MZ' > "$BOT/drive_c/Program Files/Internet Explorer/iexplore.exe"
printf 'MZ' > "$BOT/drive_c/Program Files/Windows NT/Accessories/wordpad.exe"
printf 'MZ' > "$BOT/drive_c/Program Files/Windows Media Player/wrunplayer.exe"
printf '%s\n' \
  '[Desktop Entry]' \
  'Name=user-file' \
  > "$DESK/keep-me.desktop"
printf '%s\n' \
  '[Desktop Entry]' \
  'Name=iexplore' \
  'Exec=/usr/local/bin/ezhou-windows-run "Windows Apps" "/old/iexplore.exe"' \
  'X-Ezhou-Bottle=Windows Apps' \
  > "$DESK/iexplore.desktop"

BOTTLE_PATH="$BOT" DESKTOP_DIR="$DESK" BOTTLE_NAME="Windows Apps" \
  sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts"

test -f "$DESK/keep-me.desktop"
test ! -e "$DESK/iexplore.desktop"
test ! -e "$DESK/wrunplayer.desktop"
test ! -e "$DESK/wordpad.desktop"
grep -q '^Name=Firefox$' "$DESK/Firefox.desktop"
grep -q '^X-Ezhou-WindowsShortcut=true$' "$DESK/Firefox.desktop"
grep -q '^Exec=/usr/local/bin/ezhou-windows-run "' "$DESK/Firefox.desktop"
grep -q 'Firefox.lnk' "$DESK/Firefox.desktop"

echo "windows shortcut tests passed"
