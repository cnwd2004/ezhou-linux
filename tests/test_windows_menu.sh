#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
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
EOF
chmod +x "$TMP/bin/zenity" "$TMP/bin/flatpak"
printf 'MZ' > "$TMP/work/fake.exe"

PATH="$TMP/bin:$PATH"
FAKE_FLATPAK_CALL="$TMP/call"
export PATH FAKE_FLATPAK_CALL
cd "$TMP/work"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-menu"
grep -q "$TMP/work/fake.exe" "$FAKE_FLATPAK_CALL"

echo "windows menu tests passed"
