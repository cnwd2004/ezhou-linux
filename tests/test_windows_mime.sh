#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
mkdir -p "$TMP/bin"

cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$FAKE_FLATPAK_CALL"
EOF
chmod +x "$TMP/bin/flatpak"
printf 'MZ' > "$TMP/setup.exe"
mkdir -p "$TMP/bottles/Windows Apps/drive_c/Program Files/Demo"
printf 'MZ' > "$TMP/bottles/Windows Apps/drive_c/Program Files/Demo/Demo.exe"
mkdir -p "$TMP/desktop"

PATH="$TMP/bin:$PATH"
FAKE_FLATPAK_CALL="$TMP/call"
BOTTLES_ROOT="$TMP/bottles"
DESKTOP_DIR="$TMP/desktop"
export PATH FAKE_FLATPAK_CALL BOTTLES_ROOT DESKTOP_DIR

cd "$TMP"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-open" setup.exe

grep -q 'com.usebottles.bottles' "$FAKE_FLATPAK_CALL"
grep -q -- "--file-forwarding" "$FAKE_FLATPAK_CALL"
grep -q "$TMP/setup.exe" "$FAKE_FLATPAK_CALL"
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
