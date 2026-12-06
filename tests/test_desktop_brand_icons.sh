#!/bin/sh
# 桌面品牌入口：鄂州品牌网和应用中心必须出现在新用户的桌面上。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

HOOK="$ROOT/overlay/hooks/normal/0100-ezhou-brand.hook.chroot"
PORTAL="$ROOT/overlay/includes.chroot/usr/share/applications/ezhou-portal.desktop"
CENTER="$ROOT/overlay/includes.chroot/usr/share/applications/ezhou-app-center.desktop"
PORTAL_BIN="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-portal"
CENTER_BIN="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-app-center"

test -f "$PORTAL" || { echo "缺少鄂州品牌网桌面入口" >&2; exit 1; }
test -f "$CENTER" || { echo "缺少应用中心桌面入口" >&2; exit 1; }
grep -q '^Name=鄂州品牌网$' "$PORTAL"
grep -q '^Exec=/usr/local/bin/ezhou-portal$' "$PORTAL"
grep -q '__EZHOU_DOMAIN__' "$PORTAL_BIN"
grep -q 'chromium' "$PORTAL_BIN"

grep -q '/etc/skel/Desktop' "$HOOK"
grep -q 'ezhou-app-center.desktop' "$HOOK"
grep -q 'chmod 0755 "\$f"' "$HOOK"

# 品牌网站入口在应用菜单，并由右键菜单底部打开；桌面不再放品牌图标。
grep -q 'install -m 0755 /usr/share/applications/ezhou-app-center.desktop' "$HOOK"
grep -q 'ezhou-portal.desktop' "$HOOK"
if grep -q 'install -m 0755 /usr/share/applications/ezhou-portal.desktop' "$HOOK"; then
  echo "品牌网站不应再安装为桌面图标" >&2
  exit 1
fi
grep -q 'rm -f /etc/skel/Desktop/ezhou-browser.desktop /etc/skel/Desktop/ezhou-portal.desktop' "$HOOK"

# 图标资源必须存在。
for size in 48 64 128 256; do
  test -f "$ROOT/overlay/includes.chroot/usr/share/icons/hicolor/${size}x${size}/apps/ezhou-app-center.png" || {
    echo "缺少 ${size}x${size} 应用中心图标" >&2
    exit 1
  }
done
test -f "$ROOT/overlay/includes.chroot/usr/share/pixmaps/ezhou-app-center.png"

# 开始按钮：Whisker 的兜底图标名必须被替换成开始图片，否则任务栏始终显示打蛋器图标。
grep -q 'org.xfce.panel.whiskermenu.png' "$HOOK"
grep -q 'org.xfce.panel.whiskermenu.svg' "$HOOK"
for size in 48 64 128 256; do
  test -f "$ROOT/overlay/includes.chroot/usr/share/icons/hicolor/${size}x${size}/apps/ezhou-start-orb.png" || {
    echo "缺少 ${size}x${size} 开始按钮图标" >&2
    exit 1
  }
done

# 开始按钮：宽版亮面设计图作为按钮背景，内部小图标/文字隐藏。
BUTTON_IMG="$ROOT/overlay/includes.chroot/usr/share/pixmaps/ezhou-start-button.png"
test -f "$BUTTON_IMG" || { echo "缺少宽版开始按钮设计图" >&2; exit 1; }
GTK_CSS="$ROOT/overlay/includes.chroot/etc/skel/.config/gtk-3.0/gtk.css"
grep -q '#whiskermenu-button' "$GTK_CSS"
grep -q 'ezhou-start-button.png' "$GTK_CSS"
grep -q 'min-width: 96px' "$GTK_CSS"

echo "desktop brand icons tests passed"
