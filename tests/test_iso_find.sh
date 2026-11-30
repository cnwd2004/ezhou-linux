#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

# Mock xorriso: 输出内容由 XORRISO_OUT 决定，默认 RockRidge 小写路径。
cat > "$TMP/bin/xorriso" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$XORRISO_ARGS"
case "$*" in
  *"-find / -type f -exec echo --")
    printf '%b' "${XORRISO_OUT:-/live/filesystem.squashfs\n}"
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

# 场景 1: xorriso -exec echo 输出带单引号（run #40 的真实输出，必须去掉引号）
unset XORRISO_OUT || true
XORRISO_OUT="'/live/filesystem.squashfs'\n"
export XORRISO_OUT
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# 场景 2: ISO9660 大写 + ;1 版本后缀 + 单引号
XORRISO_OUT="'/LIVE/FILESYSTEM.SQUASHFS;1'\n"
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# 场景 3: 不带引号（旧版 xorriso）
XORRISO_OUT='/live/filesystem.squashfs\n'
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# 场景 4: 行首带空格 + 单引号
XORRISO_OUT="  '/live/filesystem.squashfs'\n"
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

unset XORRISO_OUT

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
