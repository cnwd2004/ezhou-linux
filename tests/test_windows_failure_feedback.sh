#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

export HOME="$TMP/home"
export BOTTLES_DATA="$TMP/data"
export EZHOU_SKEL_RUNNERS="$TMP/skel/runners"
export EZHOU_SKEL_BOTTLES="$TMP/skel/bottles"
export DIALOG_LOG="$TMP/dialog"
mkdir -p "$HOME" "$EZHOU_SKEL_RUNNERS/soda-11.0-10/bin" \
  "$EZHOU_SKEL_BOTTLES/Windows-应用" "$TMP/bin"
printf 'wine' > "$EZHOU_SKEL_RUNNERS/soda-11.0-10/bin/wine"
printf 'Name: Windows 应用\nRunner: soda-11.0-10\n' \
  > "$EZHOU_SKEL_BOTTLES/Windows-应用/bottle.yml"
printf 'MZ' > "$TMP/Firefox Installer.exe"

cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
echo 'fake flatpak exploded' >&2
exit 23
EOF
cat > "$TMP/bin/zenity" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DIALOG_LOG"
EOF
chmod +x "$TMP/bin/flatpak" "$TMP/bin/zenity"
PATH="$TMP/bin:$PATH"
export PATH

status=0
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-open" \
  "$TMP/Firefox Installer.exe" || status=$?

test "$status" -eq 23
grep -q 'ezhou-windows-run.log' "$DIALOG_LOG"
grep -q 'fake flatpak exploded' "$DIALOG_LOG"

echo "windows failure feedback tests passed"
