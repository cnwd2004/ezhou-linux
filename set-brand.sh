#!/usr/bin/env bash
# 修改品牌色/域名后重新生成占位图并刷新配置
# 用法: EZHOU_DOMAIN=https://www.ezppw.com EZHOU_BRAND_COLOR=123456 ./set-brand.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

: "${EZHOU_DOMAIN:=https://www.ezppw.com}"
: "${EZHOU_BRAND_COLOR:=0C1F33}"
: "${EZHOU_ACCENT_COLOR:=1D9E75}"

WALL_DIR="overlay/includes.chroot/usr/share/backgrounds/ezhou"
SPLASH_DIR="overlay/includes.binary/isolinux"
mkdir -p "$WALL_DIR" "$SPLASH_DIR"

python3 branding/generate-placeholders.py --out "$WALL_DIR" --name wallpaper.png \
  --width 1920 --height 1080 --color "$EZHOU_BRAND_COLOR" --accent "$EZHOU_ACCENT_COLOR"
python3 branding/generate-placeholders.py --out "$SPLASH_DIR" --name splash.png \
  --width 800 --height 600 --color "$EZHOU_BRAND_COLOR" --accent "$EZHOU_ACCENT_COLOR"

"$ROOT/configure.sh"
echo "品牌资源已更新。可替换 branding/wallpaper.svg 与 branding/logo.svg 后重新设计视觉。"
