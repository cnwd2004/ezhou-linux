#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/bin/xorriso" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$XORRISO_ARGS"
case "$*" in
  *"-find / -type f -exec echo --")
    printf '%s\n' "/live/filesystem.squashfs"
    ;;
  *)
    echo "unexpected xorriso arguments: $*" >&2
    exit 64
    ;;
esac
EOF
chmod +x "$TMP/bin/xorriso"

printf 'iso' > "$TMP/image.iso"
PATH="$TMP/bin:$PATH"
XORRISO_ARGS="$TMP/xorriso.args"
export PATH XORRISO_ARGS

actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

mkdir "$TMP/empty-bin"
SH_BIN=$(command -v sh)
set +e
PATH="$TMP/empty-bin" "$SH_BIN" "$ROOT/scripts/iso-find.sh" \
  "$TMP/image.iso" filesystem.squashfs > "$TMP/missing.log" 2>&1
status=$?
set -e
test "$status" -ne 0
grep -q '缺少 ISO 校验工具: xorriso' "$TMP/missing.log"

echo "ISO file lookup tests passed"
