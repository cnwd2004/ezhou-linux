#!/bin/sh
# .lnk 快捷方式解析与「prefix 不被误删」的回归测试。
#
# 背景（v1.8.10 用户反馈：双击桌面的 Windows 图标提示“发现无效的 wine 文件”）。
#   * 桌面图标执行 ezhou-windows-run -> runtime run -> wine start /unix <lnk>，
#     .lnk 的目标一旦不存在（prefix 被重建、程序被卸载），Wine 只会说
#     "Bad EXE format"，用户完全看不懂。
#   * do_init 在 wineboot 失败时 rm -rf 整个 prefix，装着微信/QQ 的环境
#     会被一次失败的初始化清空，桌面图标随后全部变成死链接。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
HELPER="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-lnk-target"
RUNTIME="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-runtime"
SHORTCUTS="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts"
RUN="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-run"
FIXTURE="$ROOT/tests/fixtures/notepad.lnk"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

[ -f "$HELPER" ] || fail "缺少 ezhou-windows-lnk-target"
[ -f "$FIXTURE" ] || fail "缺少 tests/fixtures/notepad.lnk"
[ -x "$HELPER" ] || fail "ezhou-windows-lnk-target 没有可执行位"
command -v python3 >/dev/null 2>&1 || fail "测试环境缺少 python3"

target=$(EZ_WINEPREFIX=/tmp/prefix python3 "$HELPER" "$FIXTURE")
[ "$target" = 'C:\Windows\System32\notepad.exe' ] \
  || fail "解析结果不对：$target"

unix_path=$(EZ_WINEPREFIX=/tmp/prefix python3 "$HELPER" --unix "$FIXTURE" 2>/dev/null | tr '\\' '/')
case "$unix_path" in
  */drive_c/windows/system32/notepad.exe) ;;
  *) fail "Linux 路径映射不对：$unix_path" ;;
esac

as_json=$(EZ_WINEPREFIX=/tmp/prefix python3 "$HELPER" --json "$FIXTURE")
printf '%s' "$as_json" | grep -q '"target": "C:\\\\Windows\\\\System32\\\\notepad.exe"' \
  || fail "--json 输出里没有正确目标：$as_json"
printf '%s' "$as_json" | grep -q '"/A"' || fail "--json 输出里没有命令行参数"

# runtime 必须先解析 .lnk，解析失败时要能明确报错，而不是直接丢给 wine。
grep -q 'resolve_lnk()' "$RUNTIME" || fail "runtime 没有 resolve_lnk 函数"
grep -q 'shortcut target missing' "$RUNTIME" || fail "runtime 没有处理目标缺失"
grep -q 'lnk target:' "$RUNTIME" || fail "runtime 没有记录解析到的目标"
# 解析成功后直接运行目标程序，而不是再交给 wine start 二次解析。
grep -q 'exec "\$runner/bin/wine" "\$_target"' "$RUNTIME" \
  || fail "runtime 没有直接运行解析出的目标"

# do_init 不能再 rm -rf 整个 prefix；必须改名保留。
if grep -q 'rm -rf "\$WINEPREFIX" 2>/dev/null || true' "$RUNTIME"; then
  fail "runtime 仍会直接删除整个 Wine prefix"
fi
grep -q '.broken.' "$RUNTIME" || fail "runtime 没有保留旧 prefix 的备份名"

# 桌面快捷方式不应为失效的 .lnk 生成图标。
grep -q 'ezhou-windows-lnk-target' "$SHORTCUTS" || fail "快捷方式生成器没有校验 .lnk 目标"
# 失败弹窗要能解释「快捷方式指向的程序不在了」。
grep -q '快捷方式' "$RUN" || fail "运行失败提示没有解释 .lnk 失效"

echo "windows lnk shortcuts OK"
