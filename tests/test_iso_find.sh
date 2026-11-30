#!/bin/sh
# Guards scripts/iso-find.sh, which must return a path that
# "xorriso -extract" actually accepts.
#
# xorriso exposes two path namespaces:
#   -find / -type f -exec echo -> RockRidge  '/live/filesystem.squashfs'
#   -find -type f              -> ISO9660   /LIVE/FILESYSTEM.SQUASHFS;1
#
# live-build's iso-hybrid images carry RockRidge names, so that listing
# must be consulted first. The plain listing is the fallback for images
# that only have ISO9660 names.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

# Mock xorriso. ROCKRIDGE_LIST is what "-find / -type f -exec echo --"
# prints, ISO9660_LIST is what "-find -type f" prints.
cat > "$TMP/bin/xorriso" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$XORRISO_ARGS"
case "$*" in
  *"-find / -type f -exec echo --")
    printf '%b' "${ROCKRIDGE_LIST:-}"
    ;;
  *"-find -type f")
    printf '%b' "${ISO9660_LIST:-}"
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

# --- 1. RockRidge path, the form live-build images use ------------------
ROCKRIDGE_LIST="'/live/filesystem.squashfs'\n"
ISO9660_LIST='/LIVE/FILESYSTEM.SQUASHFS;1\n'
export ROCKRIDGE_LIST ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# --- 2. RockRidge listing is consulted first ---------------------------
# run #44 showed the ISO9660 listing can be empty for these images, so
# the RockRidge one has to be tried first.
sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs >/dev/null
grep -q -- '-find / -type f -exec echo --' "$XORRISO_ARGS"

# --- 3. ISO9660 only: fall back to the plain listing -------------------
ROCKRIDGE_LIST=''
ISO9660_LIST='/LIVE/FILESYSTEM.SQUASHFS;1\n'
export ROCKRIDGE_LIST ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# --- 4. ISO9660 without the ;1 suffix ---------------------------------
ISO9660_LIST='/LIVE/FILESYSTEM.SQUASHFS\n'
export ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS"

# --- 5. Quoted output ---------------------------------------------------
ROCKRIDGE_LIST="'/live/filesystem.squashfs'\n"
export ROCKRIDGE_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# --- 6. Leading whitespace ---------------------------------------------
ROCKRIDGE_LIST="  '/live/filesystem.squashfs'\n"
export ROCKRIDGE_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# --- 7. CRLF line endings ----------------------------------------------
printf "'/live/filesystem.squashfs'\r\n" > "$TMP/crlf.list"
ROCKRIDGE_LIST=$(cat "$TMP/crlf.list")
export ROCKRIDGE_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# --- 8. Missing xorriso ------------------------------------------------
unset ROCKRIDGE_LIST ISO9660_LIST || true
mkdir "$TMP/empty-bin"
SH_BIN=$(command -v sh)
set +e
PATH="$TMP/empty-bin" "$SH_BIN" "$ROOT/scripts/iso-find.sh" \
  "$TMP/image.iso" filesystem.squashfs > "$TMP/missing.log" 2>&1
status=$?
set -e
test "$status" -ne 0
grep -q '缺少 ISO 校验工具: xorriso' "$TMP/missing.log"

# --- 9. File not in the image -----------------------------------------
ROCKRIDGE_LIST="'/live/other.squashfs'\n"
export ROCKRIDGE_LIST
set +e
sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs \
  > "$TMP/absent.log" 2>&1
status=$?
set -e
test "$status" -ne 0

# --- 10. verify.sh must extract with -osirrox on ------------------------
# Without it xorriso refuses to take files out of the image, and the
# verification dies with exit 5.
grep -q -- '-osirrox on' "$ROOT/verify.sh"

echo "ISO file lookup tests passed"
