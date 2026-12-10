#!/bin/sh
# 桌面品牌入口 + Cinnamon 会话默认值。
#
# 1.9.0 起桌面环境从 XFCE 换成 Cinnamon：默认会话、壁纸、终端、浏览器、
# 系统语言都必须开箱即中文，且桌面上直接能看到品牌入口与应用中心。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
INC="$ROOT/overlay/includes.chroot"
HOOK="$ROOT/overlay/hooks/normal/0100-ezhou-brand.hook.chroot"
PKGHOOK="$ROOT/overlay/hooks/normal/0001-ezhou-packages.hook.chroot"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

# --- 品牌桌面入口 ---------------------------------------------------------
PORTAL="$INC/usr/share/applications/ezhou-portal.desktop"
CENTER="$INC/usr/share/applications/ezhou-app-center.desktop"
test -f "$PORTAL" || fail "缺少鄂州品牌网桌面入口"
test -f "$CENTER" || fail "缺少应用中心桌面入口"
grep -q '^Name=鄂州品牌网$' "$PORTAL" || fail "品牌网入口名称不中文"
grep -q '^Exec=/usr/local/bin/ezhou-portal$' "$PORTAL" || fail "品牌网入口 Exec 不对"
grep -q '__EZHOU_DOMAIN__' "$INC/usr/local/bin/ezhou-portal" \
  || fail "品牌网脚本缺少域名占位符"
grep -q 'chromium' "$INC/usr/local/bin/ezhou-portal" \
  || fail "品牌网脚本没有用 chromium 打开"

grep -q '/etc/skel/Desktop' "$HOOK" || fail "钩子没有往桌面放置启动器"
grep -q 'ezhou-app-center.desktop' "$HOOK" || fail "钩子没有安装应用中心图标"
grep -q 'chmod 0755 "\$f"' "$HOOK" || fail "桌面启动器没有可执行位"
grep -q 'gio set' "$INC/usr/local/bin/ezhou-cinnamon-defaults" \
  || fail "没有把桌面启动器标记为 trusted（Nemo 会拒绝双击运行）"
if grep -q 'install -m 0755 /usr/share/applications/ezhou-portal.desktop' "$HOOK"; then
  fail "品牌网站不应再安装为桌面图标"
fi
for size in 48 64 128 256; do
  test -f "$INC/usr/share/icons/hicolor/${size}x${size}/apps/ezhou-app-center.png" \
    || fail "缺少 ${size}x${size} 应用中心图标"
done

# --- Cinnamon 会话 --------------------------------------------------------
SESSION="$INC/etc/lightdm/lightdm.conf.d/99-ezhou-session.conf"
[ -f "$SESSION" ] || fail "缺少 lightdm 会话配置"
grep -q '^user-session=cinnamon$' "$SESSION" || fail "默认会话不是 cinnamon"
grep -q '^autologin-session=cinnamon$' "$SESSION" || fail "自动登录会话不是 cinnamon"
grep -q '^session-setup-script=/usr/local/bin/ezhou-session-setup$' "$SESSION" \
  || fail "缺少 session-setup-script（家目录所有权会出错）"

[ -f "$INC/etc/dconf/profile/user" ] || fail "缺少 dconf profile"
grep -q '^system-db:local$' "$INC/etc/dconf/profile/user" \
  || fail "dconf profile 没有启用 system-db:local"

DCONF="$INC/etc/dconf/db/local.d/00-ezhou"
[ -f "$DCONF" ] || fail "缺少 dconf 系统默认值"
grep -q '^\[org/cinnamon/desktop/background\]$' "$DCONF" || fail "缺少壁纸默认值"
grep -q "picture-uri='file:///usr/share/backgrounds/ezhou/wallpaper.png'" "$DCONF" \
  || fail "默认壁纸没有指向鄂州壁纸"
grep -q "exec='xfce4-terminal'" "$DCONF" || fail "默认终端不是 xfce4-terminal"
grep -q "exec='chromium'" "$DCONF" || fail "默认浏览器不是 chromium"
grep -q "region='zh_CN.UTF-8'" "$DCONF" || fail "系统语言默认值不是中文"
grep -q 'dconf update' "$HOOK" || fail "钩子没有编译 dconf 默认值"

# --- 包列表 ---------------------------------------------------------------
grep -q '^  cinnamon-core \\$' "$PKGHOOK" || fail "包列表缺少 cinnamon-core"
grep -q '^  cinnamon-l10n \\$' "$PKGHOOK" \
  || fail "包列表缺少 cinnamon-l10n（界面会变英文）"
grep -q '^  xterm \\$' "$PKGHOOK" \
  || fail "包列表缺少 xterm（cinnamon-core 的 x-terminal-emulator 依赖）"
grep -q '^  dconf-cli \\$' "$PKGHOOK" || fail "包列表缺少 dconf-cli"
# 这三样以前由 task-xfce-desktop 间接带入，换成 cinnamon-core 后必须显式列出，
# 否则 ISO 起不来图形界面（或落到没有 greeter 的 tty）。
for pkg in xserver-xorg lightdm lightdm-gtk-greeter dbus-x11 xz-utils unzip; do
  grep -q "^  $pkg \\\\$" "$PKGHOOK" \
    || fail "包列表缺少 $pkg（Cinnamon 会话或 Windows 兼容层起不来）"
done
# 只看真正的包名行（两个空格开头 + 包名 + 空格/反斜杠），注释里提到旧桌面包不算。
if grep -qE '^  (task-xfce-desktop|xfce4-whiskermenu-plugin)( |\\$)' "$PKGHOOK"; then
  fail "包列表里还残留 XFCE 主体"
fi

# --- 自启动项必须对 Cinnamon 生效 ----------------------------------------
for f in "$INC"/etc/xdg/autostart/*.desktop; do
  [ -f "$f" ] || continue
  if grep -q 'OnlyShowIn=XFCE;' "$f"; then
    fail "自启动项 $(basename "$f") 仍只对 XFCE 生效，Cinnamon 下不会运行"
  fi
done

# --- 桌面右键动作（Nemo）-------------------------------------------------
for a in ezhou-windows-run ezhou-show-desktop; do
  test -f "$INC/usr/share/nemo/actions/$a.nemo_action" \
    || fail "缺少 Nemo 右键动作 $a"
done
grep -q '^Exec=/usr/local/bin/ezhou-windows-run$' \
  "$INC/usr/share/nemo/actions/ezhou-windows-run.nemo_action" \
  || fail "“运行 Windows 程序”动作的 Exec 不对"

echo "desktop brand + cinnamon defaults tests passed"
