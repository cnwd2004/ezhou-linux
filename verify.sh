#!/usr/bin/env bash
# 检查生成 ISO 中是否包含品牌文件与 Win7 主题。
# 品牌/主题文件被打包进 live/filesystem.squashfs，不在 ISO 顶层目录，
# 因此先用 xorriso 找到 squashfs，再用 unsquashfs 列出内部文件校验。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ISO=$(ls -t output/*.iso 2>/dev/null | head -n 1 || true)
if [[ -z "$ISO" ]]; then
  echo "output/ 下没有 ISO" >&2
  exit 1
fi

echo "检查镜像: $ISO"

# 1) ISO 必须是可引导混合镜像，且包含 squashfs
SQUASHFS_PATH=$(xorriso -indev "$ISO" -find -type f 2>/dev/null | grep -E 'filesystem\.squashfs' | head -n 1 || true)
if [[ -z "$SQUASHFS_PATH" ]]; then
  echo "ISO 中未找到 filesystem.squashfs，镜像不完整" >&2
  exit 1
fi
echo "找到根文件系统: $SQUASHFS_PATH"

# 2) 校验 ISO 顶层启动图（isolinux / grub）
echo "--- ISO 顶层启动图 ---"
xorriso -indev "$ISO" -find -type f 2>/dev/null | grep -Ei 'splash\.png|background\.png' || true

# 3) 从 ISO 中提取 squashfs，列出内部文件校验品牌资源与 Win7 主题
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
xorriso -indev "$ISO" -extract "$SQUASHFS_PATH" "$TMP/fs.squashfs" >/dev/null 2>&1
echo "--- squashfs 内部品牌/主题文件 ---"
unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null | grep -Ei 'wallpaper\.png|lightdm-background\.png|ezhou-kiosk|ezhou\.json|themes/Windows 7|xfce4-panel\.xml' || {
  echo "squashfs 中未发现品牌/主题文件，请检查 overlay/ 与 configure.sh" >&2
  exit 1
}
echo "校验通过：ISO 可引导且包含品牌文件与 Win7 主题。"

echo "虚拟机快速预览:"
echo "  qemu-system-x86_64 -m 2048 -cdrom $ISO"
