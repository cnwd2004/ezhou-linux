#!/bin/sh
# Guards scripts/iso-find.sh, which must return a path that
# "xorriso -extract" actually accepts.
#
# The two xorriso listings use different namespaces:
#   -find -type f              -> ISO9660  /LIVE/FILESYSTEM.SQUASHFS;1
#   -find / -type f -exec echo -> RockRidge /live/filesystem.squashfs
# Only the ISO9660 form can be extracted, so it must be preferred.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

# Mock xorriso. ISO9660_LIST is what "-find -type f" prints,
# ROCKRIDGE_LIST is what "-find / -type f -exec echo --" prints.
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

# --- 1. ISO9660 listing (the form -extract accepts) ---------------------
ISO9660_LIST='/LIVE/FILESYSTEM.SQUASHFS;1\n'
ROCKRIDGE_LIST="'/live/filesystem.squashfs'\n"
export ISO9660_LIST ROCKRIDGE_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# --- 2. ISO9660 wins even when the RockRidge listing is present -------
# This is the real-world case: both listings exist, and the RockRidge
# path must not be returned because -extract fails on it with exit 5.
ROCKRIDGE_LIST="'/live/filesystem.squashfs'\n'/boot/grub/splash.png'\n"
export ROCKRIDGE_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# --- 3. RockRidge only: still return something usable ------------------
ISO9660_LIST=''
export ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/live/filesystem.squashfs"

# --- 4. ISO9660 without the ;1 suffix ---------------------------------
ISO9660_LIST='/LIVE/FILESYSTEM.SQUASHFS\n'
export ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS"

# --- 5. Quoted ISO9660 output -----------------------------------------
ISO9660_LIST="'/LIVE/FILESYSTEM.SQUASHFS;1'\n"
export ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# --- 6. Leading whitespace -------------------------------------------
ISO9660_LIST="  '/LIVE/FILESYSTEM.SQUASHFS;1'\n"
export ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# --- 7. CRLF line endings ---------------------------------------------
printf '/LIVE/FILESYSTEM.SQUASHFS;1\r\n' > "$TMP/crlf.list"
ISO9660_LIST=$(cat "$TMP/crlf.list")
export ISO9660_LIST
actual=$(sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs)
test "$actual" = "/LIVE/FILESYSTEM.SQUASHFS;1"

# --- 8. The plain listing must be tried first -------------------------
# run #43 showed that the RockRidge path is not extractable, so the
# script must ask for "-find -type f" before falling back.
ISO9660_LIST='/LIVE/FILESYSTEM.SQUASHFS;1\n'
ROCKRIDGE_LIST="'/live/filesystem.squashfs'\n"
export ISO9660_LIST ROCKRIDGE_LIST
sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs >/dev/null
grep -q -- '-find -type f' "$XORRISO_ARGS"
! grep -q -- '-find / -type f' "$XORRISO_ARGS"

# --- 9. Missing xorriso ------------------------------------------------
unset ISO9660_LIST ROCKRIDGE_LIST || true
mkdir "$TMP/empty-bin"
SH_BIN=$(command -v sh)
set +e
PATH="$TMP/empty-bin" "$SH_BIN" "$ROOT/scripts/iso-find.sh" \
  "$TMP/image.iso" filesystem.squashfs > "$TMP/missing.log" 2>&1
status=$?
set -e
test "$status" -ne 0
grep -q '缺少 ISO 校验工具: xorriso' "$TMP/missing.log"

# --- 10. File not in the image ----------------------------------------
ISO9660_LIST='/LIVE/OTHER.SQUASHFS;1\n'
export ISO9660_LIST
set +e
sh "$ROOT/scripts/iso-find.sh" "$TMP/image.iso" filesystem.squashfs \
  > "$TMP/absent.log" 2>&1
status=$?
set -e
test "$status" -ne 0

echo "ISO file lookup tests passed"
