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
printf 'MZ' > "$TMP/game.exe"

PATH="$TMP/bin:$PATH"
FAKE_FLATPAK_CALL="$TMP/call"
export PATH FAKE_FLATPAK_CALL

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-run" \
  "Windows Apps" "$TMP/game.exe"

grep -q -- '--command=bottles-cli' "$FAKE_FLATPAK_CALL"
grep -q -- 'run -b Windows Apps' "$FAKE_FLATPAK_CALL"
grep -q "$TMP/game.exe" "$FAKE_FLATPAK_CALL"
if grep -q -- '--file-forwarding' "$FAKE_FLATPAK_CALL"; then
  echo "installed program launch must not depend on the document portal" >&2
  exit 1
fi

echo "windows direct run tests passed"
