#!/usr/bin/env bash
# 检查生成 ISO 中是否包含品牌文件
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ISO=$(ls -t output/*.iso 2>/dev/null | head -n 1 || true)
if [[ -z "$ISO" ]]; then
  echo "output/ 下没有 ISO" >&2
  exit 1
fi

echo "检查镜像: $ISO"
xorriso -indev "$ISO" -find -type f 2>/dev/null | grep -E 'wallpaper\.png|ezhou-kiosk|ezhou\.json' || {
  echo "未发现品牌文件，请检查 overlay/ 与 configure.sh" >&2
  exit 1
}
echo "校验通过。"

echo "虚拟机快速预览:"
echo "  qemu-system-x86_64 -m 2048 -cdrom $ISO"
