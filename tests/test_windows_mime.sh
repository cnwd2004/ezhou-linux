#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME"
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
mkdir -p "$TMP/bin"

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
chmod +x "$TMP/bin/flatpak"
printf 'MZ' > "$TMP/setup.exe"
mkdir -p "$TMP/bottles/Windows Apps/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Demo"
printf 'MZ' > "$TMP/bottles/Windows Apps/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Demo/Demo.lnk"
mkdir -p "$TMP/desktop"
# The image ships the runner and a ready Bottle; simulate that state here.
mkdir -p "$TMP/data/bottles/runners/soda-11.0-10/bin"
printf 'wine' > "$TMP/data/bottles/runners/soda-11.0-10/bin/wine"

PATH="$TMP/bin:$PATH"
HOME="$TMP/home"
FAKE_FLATPAK_CALL="$TMP/call"
BOTTLES_DATA="$TMP/data"
BOTTLES_ROOT="$TMP/bottles"
DESKTOP_DIR="$TMP/desktop"
export PATH HOME FAKE_FLATPAK_CALL BOTTLES_DATA BOTTLES_ROOT DESKTOP_DIR

cd "$TMP"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-open" setup.exe

grep -q 'com.usebottles.bottles' "$FAKE_FLATPAK_CALL"
grep -q -- '--command=bottles-cli' "$FAKE_FLATPAK_CALL"
grep -q -- 'run -b Windows 应用' "$FAKE_FLATPAK_CALL"
grep -Fq "$BOTTLES_DATA/ezhou-launches/setup.exe" "$FAKE_FLATPAK_CALL"
if grep -q -- '--file-forwarding' "$FAKE_FLATPAK_CALL"; then
  echo "EXE launch must not depend on the Flatpak document portal" >&2
  exit 1
fi
test -f "$BOTTLES_DATA/ezhou-launches/setup.exe"
test -f "$TMP/bottles/Windows 应用/bottle.yml"
test -f "$BOTTLES_DATA/bottles/runners/soda-11.0-10/bin/wine"
test -f "$TMP/desktop/Demo.desktop"

for mime in \
  application/x-ms-dos-executable \
  application/x-msi \
  application/x-ms-shortcut \
  application/x-wine-extension-msp; do
  grep -q "^$mime=ezhou-windows-app.desktop$" \
    "$ROOT/overlay/includes.chroot/usr/local/share/ezhou/mimeapps.list"
done

echo "windows MIME tests passed"
