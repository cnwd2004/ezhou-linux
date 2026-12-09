#!/bin/sh
# PE 位数识别回归测试。
#
# 32 位程序是国内 Windows 软件的主流（微信 3.x / QQ / 迅雷），失败提示必须能
# 准确分辨 32/64 位，否则用户只会看到一句「程序运行失败」。
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
BIN="$ROOT/overlay/includes.chroot/usr/local/bin"

fail() {
  echo "not ok - $1" >&2
  exit 1
}

pass() {
  echo "ok - $1"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

# 构造最小 PE：MZ 头、e_lfanew=0x80、"PE\0\0"、Machine 字段。
mkpe() {
  _f=$1
  _machine=$2
  dd if=/dev/zero of="$_f" bs=1 count=256 2>/dev/null
  printf 'MZ' | dd of="$_f" bs=1 seek=0 conv=notrunc 2>/dev/null
  printf '\200\000\000\000' | dd of="$_f" bs=1 seek=60 conv=notrunc 2>/dev/null
  printf 'PE\000\000' | dd of="$_f" bs=1 seek=128 conv=notrunc 2>/dev/null
  printf "$_machine" | dd of="$_f" bs=1 seek=132 conv=notrunc 2>/dev/null
}

bits() {
  HOME="$TMP/home" XDG_CACHE_HOME="$TMP/cache" \
    sh "$BIN/ezhou-windows-runtime" bits "$1"
}

mkdir -p "$TMP/home"
mkpe "$TMP/app32.exe" '\114\001'
mkpe "$TMP/app64.exe" '\144\206'
printf 'not a pe' > "$TMP/readme.txt"

[ "$(bits "$TMP/app32.exe")" = "32" ] || fail "32-bit PE not detected"
pass "detects 32-bit PE"

[ "$(bits "$TMP/app64.exe")" = "64" ] || fail "64-bit PE not detected"
pass "detects 64-bit PE"

[ "$(bits "$TMP/readme.txt")" = "0" ] || fail "non-PE should report 0"
pass "non-PE reports 0"

[ "$(bits "$TMP/missing.exe" 2>/dev/null)" = "0" ] \
  || fail "missing file should report 0"
pass "missing file reports 0"

echo "windows arch tests passed"
