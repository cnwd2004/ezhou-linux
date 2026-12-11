#!/bin/sh
# 桌面品牌入口 + Cinnamon 会话默认值。
#
# 1.9.0 起桌面环境从 XFCE 换成 Cinnamon：默认会话、壁纸、终端、浏览器、
# 系统语言都必须开箱即中文，且桌面上直接能看到品牌入口与应用中心。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
INC="$ROOT/overlay/includes.chroot"
HOOK="$ROOT/overlay/hooks/normal/0100-ezhou-brand.hook.chroot"
USERHOOK="$ROOT/overlay/hooks/normal/0060-ezhou-user.hook.chroot"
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
# 带 BOM 的 keyfile 会让 dconf update 整体失败，镜像构建随之失败。
# 2026-12-10 的 1.9.1 构建就栽在这里，所以专门加一条回归断言。
if head -c 3 "$DCONF" | od -An -tx1 | tr -d ' \n' | grep -qi '^efbbbf'; then
  fail "dconf 默认值文件带 UTF-8 BOM（dconf update 会失败）"
fi
if head -c 3 "$INC/usr/local/bin/ezhou-cinnamon-layout" | od -An -tx1 | tr -d ' \n' | grep -qi '^efbbbf'; then
  fail "ezhou-cinnamon-layout 带 UTF-8 BOM（脚本无法执行）"
fi
grep -q '^\[org/cinnamon/desktop/background\]$' "$DCONF" || fail "缺少壁纸默认值"
grep -q "picture-uri='file:///usr/share/backgrounds/ezhou/wallpaper.png'" "$DCONF" \
  || fail "默认壁纸没有指向鄂州壁纸"
# Cinnamon 5.6 读取的是 default-applications.terminal；旧的 applications.terminal
# 键根本不存在，写进去是静默失效（1.9.0 的遗留问题，1.9.1 修正）。
grep -q '^\[org/cinnamon/desktop/default-applications/terminal\]$' "$DCONF" \
  || fail "默认终端的 schema 路径不对（Cinnamon 5.6 用 default-applications.terminal）"
grep -q "exec='xfce4-terminal'" "$DCONF" || fail "默认终端不是 xfce4-terminal"
# 浏览器没有 Cinnamon schema：由 x-www-browser 与 mimeapps 决定。
grep -q 'x-www-browser /usr/bin/chromium' \
  "$ROOT/overlay/hooks/normal/0090-ezhou-browser.hook.chroot" \
  || fail "默认浏览器没有通过 x-www-browser 指向 chromium"
grep -q "region='zh_CN.UTF-8'" "$DCONF" || fail "系统语言默认值不是中文"
grep -q 'dconf update' "$HOOK" || fail "钩子没有编译 dconf 默认值"

# Live 用户免密，锁屏只会把“开机后放着不动”的机器挡在密码框外（QEMU 冒烟测试
# 抓到的就是只有时钟的锁屏画面），必须关闭加锁。
grep -q '^\[org/cinnamon/desktop/screensaver\]$' "$DCONF" || fail "缺少屏保默认值段"
grep -q '^lock-enabled=false$' "$DCONF" || fail "屏保仍然会加锁（Live 免密用户会被锁在外面）"


# --- Windows 11 皮肤默认值 ------------------------------------------------
grep -q "^\[org/cinnamon/theme\]$" "$DCONF" || fail "缺少 Cinnamon 主题默认值"
grep -q "^name='Win11-Dark'$" "$DCONF" || fail "Cinnamon 主题不是 Win11-Dark"
grep -q "^gtk-theme='Win11-Dark'$" "$DCONF" || fail "GTK 主题不是 Win11-Dark"
grep -q "^icon-theme='Win11'$" "$DCONF" || fail "图标主题不是 Win11"
grep -q "^theme='Win11-Dark'$" "$DCONF" || fail "Muffin 窗口边框主题不是 Win11-Dark"
grep -q "^button-layout=':minimize,maximize,close'$" "$DCONF" \
  || fail "窗口按钮布局不是 Win11 样式（最小化/最大化/关闭在右）"
grep -q "^enabled-applets=\['panel1:center:0:menu@cinnamon.org" "$DCONF" \
  || fail "任务栏没有居中的开始菜单 applet"
# 托盘：音量/电池/通知。applet id 必须真实存在（5.6 里有 sound/power/notifications），
# 写错 id 的话 Cinnamon 只是忽略该项，任务栏会静默少几个图标。
for applet in sound@cinnamon.org power@cinnamon.org notifications@cinnamon.org; do
  grep -q "$applet" "$DCONF" || fail "任务栏缺少 $applet（音量/电池/通知图标不会出现）"
done
for applet in sound@cinnamon.org power@cinnamon.org notifications@cinnamon.org; do
  grep -q "$applet" "$INC/usr/local/bin/ezhou-cinnamon-layout" \
    || fail "运行期布局脚本缺少 $applet，老用户登录后图标还是不会出现"
done
grep -q "^panels-height=\['1:44'\]$" "$DCONF" || fail "任务栏高度不是 44px"
grep -q "panel-zone-icon-sizes='\[{.panelId.:1" "$DCONF" \
  || fail "任务栏图标尺寸未设置"
grep -q "Win11-Dark" "$INC/usr/local/bin/ezhou-cinnamon-layout" \
  || fail "运行期布局脚本没有切换 Win11-Dark 主题"

# 字体必须留 Noto CJK：Selawik 只有拉丁字形，中文标题会掉方框。
grep -q "^font-name='Noto Sans CJK SC 10'$" "$DCONF" \
  || fail "默认字体不是 Noto Sans CJK SC（中文会变方框）"
grep -q "^cursor-theme='Adwaita'$" "$DCONF" \
  || fail "光标主题应为 Adwaita（DMZ-White 未打包）"

test -f "$INC/usr/local/bin/ezhou-cinnamon-layout" \
  || fail "缺少运行期布局脚本 ezhou-cinnamon-layout"
grep -q 'org.cinnamon enabled-applets' "$INC/usr/local/bin/ezhou-cinnamon-layout" \
  || fail "布局脚本没有写任务栏 applet"
grep -q '^OnlyShowIn=Cinnamon;$' "$INC/etc/xdg/autostart/ezhou-cinnamon-layout.desktop" \
  || fail "布局自启动项没有限定 Cinnamon 会话"
grep -q 'chmod 0755 /usr/local/bin/ezhou-cinnamon-layout' "$HOOK" \
  || fail "钩子没有给布局脚本可执行位"
grep -q 'chmod 0644 /etc/xdg/autostart/ezhou-cinnamon-layout.desktop' "$HOOK" \
  || fail "钩子没有给布局自启动项正确权限"

# --- 包列表 ---------------------------------------------------------------
grep -q '^  cinnamon-core \\$' "$PKGHOOK" || fail "包列表缺少 cinnamon-core"
grep -q '^  cinnamon-l10n \\$' "$PKGHOOK" \
  || fail "包列表缺少 cinnamon-l10n（界面会变英文）"
grep -q '^  xfce4-terminal \\$' "$PKGHOOK" || fail "包列表缺少 xfce4-terminal（唯一的终端）"
if grep -q '^  xterm \\$' "$PKGHOOK"; then
  fail "包列表仍含 xterm（开始菜单会出现重复终端）"
fi
grep -q '^  dconf-cli \\$' "$PKGHOOK" || fail "包列表缺少 dconf-cli"
# 这三样以前由 task-xfce-desktop 间接带入，换成 cinnamon-core 后必须显式列出，
# 否则 ISO 起不来图形界面（或落到没有 greeter 的 tty）。
for pkg in xserver-xorg lightdm lightdm-gtk-greeter dbus-x11 xz-utils unzip; do
  grep -q "^  $pkg \\\\$" "$PKGHOOK" \
    || fail "包列表缺少 $pkg（Cinnamon 会话或 Windows 兼容层起不来）"
done
# 声音栈同理：cinnamon 只依赖 gir1.2-cvc-1.0，PulseAudio 本体是推荐项；
# 不显式列出的话任务栏音量图标是灰的，Chromium/Wine 静音。
for pkg in pulseaudio alsa-utils libcanberra-pulse; do
  grep -q "^  $pkg \\\\$" "$PKGHOOK" \
    || fail "包列表缺少 $pkg（任务栏音量与 Wine/Chromium 声音会失效）"
done
grep -q '^Exec=pulseaudio --start --exit-idle-time=-1$' \
  "$INC/etc/xdg/autostart/ezhou-pulseaudio.desktop" \
  || fail "PulseAudio 自启动项缺失或 Exec 不对"
grep -q 'chmod 0644 /etc/xdg/autostart/ezhou-pulseaudio.desktop' "$HOOK" \
  || fail "0100 钩子没有给 PulseAudio 自启动项设权限"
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
for a in ezhou-windows-run ezhou-change-wallpaper zz-ezhou-about; do
  test -f "$INC/usr/share/nemo/actions/$a.nemo_action" \
    || fail "缺少 Nemo 右键动作 $a"
done
grep -q '^Exec=/usr/local/bin/ezhou-windows-run$' \
  "$INC/usr/share/nemo/actions/ezhou-windows-run.nemo_action" \
  || fail "“运行 Windows 程序”动作的 Exec 不对"
grep -q '^Exec=/usr/local/bin/ezhou-wallpaper$' \
  "$INC/usr/share/nemo/actions/ezhou-change-wallpaper.nemo_action" \
  || fail "“更换壁纸”动作的 Exec 不对"
grep -q '^Exec=xdg-open https://www.ezppw.com$' \
  "$INC/usr/share/nemo/actions/zz-ezhou-about.nemo_action" \
  || fail "“关于鄂州品牌网”动作的 Exec 不对"
test ! -e "$INC/usr/share/nemo/actions/ezhou-show-desktop.nemo_action" \
  || fail "不应再提供重复的“显示桌面”右键动作"

# --- 桌面图标：我的电脑 / 主目录 / 回收站 / 磁盘 -------------------------------
grep -q '^\[org/nemo/desktop\]$' "$INC/etc/dconf/db/local.d/00-ezhou" \
  || fail "dconf 缺少 [org/nemo/desktop] 段，桌面不会显示我的电脑/回收站"
for k in computer-icon-visible home-icon-visible trash-icon-visible volumes-visible; do
  grep -q "^$k=true$" "$INC/etc/dconf/db/local.d/00-ezhou" \
    || fail "dconf 未开启 $k，桌面缺少对应图标"
  grep -q "org.nemo.desktop $k true" "$INC/usr/local/bin/ezhou-cinnamon-layout" \
    || fail "布局脚本未同步 org.nemo.desktop $k"
done
grep -q '^use-desktop-grid=true$' "$INC/etc/dconf/db/local.d/00-ezhou" \
  || fail "dconf 未启用 Nemo 桌面网格，图标不会靠左自动排列"
test -x "$INC/usr/local/bin/ezhou-wallpaper" \
  || fail "缺少可执行的壁纸选择器"
grep -q '^Exec=/usr/local/bin/ezhou-wallpaper$' "$INC/usr/share/applications/ezhou-wallpaper.desktop" \
  || fail "“更换壁纸”菜单项的 Exec 不对"
grep -q 'Ezhou Actions separator' "$INC/usr/share/nemo/nemo-directory-view-ui.xml" \
  || fail "Nemo 菜单覆盖文件未把动作移到粘贴之后"
grep -q 'NOPASSWD: /usr/local/bin/ezhou-app-center-backend' "$USERHOOK" \
  || fail "Live 用户没有应用中心后端的免密 sudo 规则"

# --- Nemo menu-config: keep only the core right-click entries -----------------
grep -q '^\[org/nemo/preferences/menu-config\]$' "$INC/etc/dconf/db/local.d/00-ezhou" \
  || fail "dconf 缺少 [org/nemo/preferences/menu-config] 段"
grep -q '^background-menu-scripts=false$' "$INC/etc/dconf/db/local.d/00-ezhou" \
  || fail "dconf 应隐藏 Nemo 脚本菜单"
grep -q '^background-menu-open-in-terminal=true$' "$INC/etc/dconf/db/local.d/00-ezhou" \
  || fail "dconf 应保留 Nemo 终端菜单"
grep -q 'org.nemo.preferences.menu-config background-menu-scripts false' "$INC/usr/local/bin/ezhou-cinnamon-layout" \
  || fail "布局脚本缺少 Nemo menu-config 键"

# --- 更换壁纸入口 --------------------------------------------------------------
test -f "$INC/usr/share/applications/ezhou-wallpaper.desktop" \
  || fail "缺少“更换壁纸”菜单项"
grep -q '^Exec=/usr/local/bin/ezhou-wallpaper$' \
  "$INC/usr/share/applications/ezhou-wallpaper.desktop" \
  || fail "“更换壁纸”菜单项的 Exec 不对"

echo "desktop brand + cinnamon defaults tests passed"
