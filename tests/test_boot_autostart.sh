#!/bin/sh
# 回归测试：ISO 必须自动从启动菜单进入，不能停在 “Press ENTER to boot”。
#
# 背景：第一次 QEMU 冒烟测试（run 48588151741）就卡在 isolinux 菜单上，真实用户
# 看到的是一块只有 Boot menu 的黑屏，会以为镜像坏了。bookworm 的 lb config 没有
# --bootloader-timeout 选项（用了会 unrecognized option 直接失败），所以只能
# 改 config/bootloaders/isolinux/isolinux.cfg 模板，并在 binary 钩子里对生成结果
# 再兜底改一次，最后 verify.sh 必须校验 ISO 里真正的 timeout 值。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
HOOK="$ROOT/overlay/hooks/normal/0200-ezhou-splash.hook.binary"
VERIFY="$ROOT/verify.sh"
CONFIG="$ROOT/configure.sh"

[ -f "$HOOK" ] || { echo "缺少 binary 钩子 0200-ezhou-splash.hook.binary" >&2; exit 1; }

# 模板层：configure.sh 必须把生成出来的 isolinux.cfg 模板改成 timeout 10
if ! grep -q 'config/bootloaders/isolinux/isolinux.cfg' "$CONFIG"; then
  echo "configure.sh 没有修 config/bootloaders/isolinux/isolinux.cfg（启动菜单会等回车）" >&2
  exit 1
fi
if ! grep -q 'timeout 10' "$CONFIG"; then
  echo "configure.sh 没有把 isolinux 模板的 timeout 改成 10" >&2
  exit 1
fi

# 钩子层：binary 钩子要对生成结果再兜底改一次，并打日志
if ! grep -q "s/^timeout .*/timeout 10/" "$HOOK"; then
  echo "binary 钩子没有兜底改 isolinux.cfg 的 timeout" >&2
  exit 1
fi
if ! grep -q 'prompt 0' "$HOOK"; then
  echo "binary 钩子没有设置 prompt 0：isolinux 仍然会等用户输入" >&2
  exit 1
fi
# 钩子必须在改之前/之后各打印一次 timeout：构建日志是唯一证据链，
# 之前两次失败都是因为钩子静默跳过，只能靠猜。
if ! grep -q '\[0200\] before' "$HOOK" || ! grep -q '\[0200\] after' "$HOOK"; then
  echo "binary 钩子缺少 timeout 修前/修后的诊断日志（下次再坏会查不出原因）" >&2
  exit 1
fi
# 钩子里写死 $BINDIR/isolinux/isolinux.cfg 在本版 live-build 下不成立，必须用 find
if ! grep -q 'find . -maxdepth 4' "$HOOK"; then
  echo "binary 钩子仍按固定路径找 isolinux.cfg（该路径在当前 live-build 下不存在）" >&2
  exit 1
fi

# 校验层：verify.sh 要真的读 ISO 里的 isolinux.cfg 判断 timeout
if ! grep -q 'isolinux.cfg' "$VERIFY" || ! grep -q '不会自动进入' "$VERIFY"; then
  echo "verify.sh 缺少 isolinux timeout 的硬性校验" >&2
  exit 1
fi

echo "boot autostart regression tests passed (template timeout=10s, prompt=0, verify gated)"
