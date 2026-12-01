#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME"
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
mkdir -p "$TMP/bin" "$TMP/work"

cat > "$TMP/bin/zenity" <<'EOF'
#!/bin/sh
printf 'fake.exe\n'
EOF
cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$FAKE_FLATPAK_CALL"
case "$*" in
  *" new "*)
    mkdir -p "$BOTTLES_ROOT/Windows 应用"
    : > "$BOTTLES_ROOT/Windows 应用/bottle.yml"
    ;;
esac
EOF
chmod +x "$TMP/bin/zenity" "$TMP/bin/flatpak"
printf 'MZ' > "$TMP/work/fake.exe"
mkdir -p "$TMP/data/bottles/runners/soda-11.0-10/bin"
printf 'wine' > "$TMP/data/bottles/runners/soda-11.0-10/bin/wine"

PATH="$TMP/bin:$PATH"
HOME="$TMP/home"
FAKE_FLATPAK_CALL="$TMP/call"
BOTTLES_DATA="$TMP/data"
BOTTLES_ROOT="$TMP/data/bottles/bottles"
export PATH HOME FAKE_FLATPAK_CALL BOTTLES_DATA BOTTLES_ROOT
cd "$TMP/work"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-menu"
grep -Fq "$BOTTLES_DATA/ezhou-launches/fake.exe" "$FAKE_FLATPAK_CALL"
if grep -q -- '--file-forwarding' "$FAKE_FLATPAK_CALL"; then
  echo "menu launch must not depend on the Flatpak document portal" >&2
  exit 1
fi
grep -q -- '--command=bottles-cli' "$FAKE_FLATPAK_CALL"
grep -q -- 'run -b Windows 应用' "$FAKE_FLATPAK_CALL"

echo "windows menu tests passed"
