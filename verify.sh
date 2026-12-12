#!/usr/bin/env bash
# 检查生成 ISO 中是否包含品牌文件与 Fluent 主题。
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
SQUASHFS_PATH=$(sh "$ROOT/scripts/iso-find.sh" "$ISO" filesystem.squashfs || true)
if [[ -z "$SQUASHFS_PATH" ]]; then
  echo "ISO 中未找到 filesystem.squashfs，镜像不完整" >&2
  exit 1
fi
echo "找到根文件系统: $SQUASHFS_PATH"

# 2) 校验 ISO 顶层启动图（isolinux / grub）
# 用 ISO9660 列表，与 iso-find.sh 保持一致；RockRidge 列表作为补充。
echo "--- ISO 顶层启动图 ---"
{
  xorriso -indev "$ISO" -find -type f 2>/dev/null
  xorriso -indev "$ISO" -find / -type f -exec echo -- 2>/dev/null
} | grep -Ei 'splash\.png|background\.png' | sort -u || true

# 3) 从 ISO 中提取 squashfs，列出内部文件校验品牌资源与 Fluent 主题
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# xorriso needs "-osirrox on" before it will take files out of the image;
# without it -extract fails outright. The path spelling also varies with
# the namespace the image uses, so try the found path first and fall back
# to pulling the /live directory and picking the file locally.
extract_squashfs() {
  local candidate
  for candidate in "$SQUASHFS_PATH" \
    "/${SQUASHFS_PATH#/}" \
    "$(printf '%s' "$SQUASHFS_PATH" | tr '[:lower:]' '[:upper:]')" \
    "$(printf '%s' "$SQUASHFS_PATH" | tr '[:lower:]' '[:upper:]');1"; do
    rm -f "$TMP/fs.squashfs"
    if xorriso -osirrox on -indev "$ISO" -extract "$candidate" \
         "$TMP/fs.squashfs" >/dev/null 2>&1 && [ -s "$TMP/fs.squashfs" ]; then
      return 0
    fi
  done
  rm -f "$TMP/fs.squashfs"

  # Fallback: extract the /live directory and pick the file locally. This
  # works no matter which namespace the image uses for its names. It
  # copies the whole squashfs, so it only runs when the direct extraction
  # above failed.
  rm -rf "$TMP/live"
  if ! xorriso -osirrox on -indev "$ISO" -extract /live "$TMP/live" \
       >/dev/null 2>&1; then
    return 1
  fi
  local found
  found=$(find "$TMP/live" -maxdepth 2 -name 'filesystem.squashfs' \
    -type f -print -quit 2>/dev/null || true)
  [ -n "$found" ] || return 1
  mv -f "$found" "$TMP/fs.squashfs"
  return 0
}

if ! extract_squashfs; then
  echo "无法从 ISO 提取 squashfs (路径=$SQUASHFS_PATH)" >&2
  # Print both path namespaces. When extraction fails, the difference
  # between the ISO9660 name and the RockRidge name is exactly what
  # needs fixing, so show both verbatim instead of only the guessed
  # path.
  echo "--- ISO9660 列表中与 squashfs 相关的路径 ---" >&2
  xorriso -indev "$ISO" -find -type f 2>/dev/null \
    | grep -i 'squashfs' | head -20 >&2 || echo "(无)" >&2
  echo "--- RockRidge 列表中与 squashfs 相关的路径 ---" >&2
  xorriso -indev "$ISO" -find / -type f -exec echo -- 2>/dev/null \
    | grep -i 'squashfs' | head -20 >&2 || echo "(无)" >&2
  exit 5
fi
echo "--- squashfs 内部品牌/主题文件 ---"
unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null | grep -Ei 'wallpaper\.png|lightdm-background\.png|ezhou-kiosk|ezhou\.json|themes/Arc|xfce4-panel\.xml|ezhou-apply-layout|ezhou-ensure-panel|config\.conf\.d/ezhou\.conf|99-ezhou\.conf|ezhou-logo\.png|ezhou-installer\.png|ezhou-start\.png|calamares/branding/debian|plymouth/themes/ezhou|0090-ezhou-browser|icons/Adwaita|fonts/.*inter' || {
  echo "squashfs 中未发现品牌/Fluent 主题文件，请检查 overlay/ 与 configure.sh" >&2
  exit 1
}

echo "--- 关键配置内容抽查（面板位置字符串 / 用户名 / 登录背景 / Plymouth / 浏览器）---"
mkdir -p "$TMP/root"
unsquashfs -f -d "$TMP/root" "$TMP/fs.squashfs" \
  etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml \
  etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/settings.xml \
  etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml \
  etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-notifyd.xml \
  etc/live/config.conf.d/ezhou.conf \
  usr/share/plymouth/themes/ezhou/ezhou.plymouth \
  usr/share/themes/Arc/gtk-3.0/gtk.css \
  usr/share/themes/Arc/xfwm4/themerc \
  usr/share/icons/Adwaita/index.theme \
  etc/calamares/branding/debian/stylesheet.qss \
  etc/calamares/settings.conf \
  etc/calamares/modules/shellprocess.conf \
  etc/default/locale \
  etc/environment \
  etc/lightdm/lightdm-gtk-greeter.conf \
  usr/lib/chromium/locales/zh-CN.pak \
  usr/bin/xfce4-terminal \
  usr/bin/gnome-software \
  usr/share/applications/ezhou-app-center.desktop \
  usr/bin/nm-applet \
  usr/bin/xdg-user-dir \
  usr/sbin/mkfs.fat \
  usr/bin/fcitx5 \
  etc/xdg/picom-ezhou.conf \
  etc/xdg/xfce4/helpers.rc \
  etc/xdg/mimeapps.list \
  etc/skel/Desktop/install-ezhou.desktop \
  etc/skel/Desktop/ezhou-browser.desktop \
  etc/calamares/branding/debian/branding.desc \
  etc/calamares/branding/debian/show.qml \
  usr/share/applications/install-debian.desktop \
  usr/share/pixmaps/ezhou-installer.png \
  etc/xdg/mimeapps.list \
  usr/local/share/applications/ezhou-windows-app.desktop \
  usr/local/bin/ezhou-windows-open \
  usr/local/bin/ezhou-windows-menu \
  usr/local/bin/ezhou-windows-run \
  usr/local/bin/ezhou-windows-shortcuts \
  usr/local/bin/ezhou-apply-layout \
  usr/local/bin/ezhou-ensure-panel \
  usr/local/bin/ezhou-about 2>/dev/null || true
if grep -q 'value="48"' "$TMP/root/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" 2>/dev/null \
  && grep -q 'whiskermenu' "$TMP/root/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" 2>/dev/null; then
  echo "  OK: 面板配置为 48px 且包含 Whisker 菜单"
else
  echo "  FAIL: 面板配置缺少 48px 或 Whisker 菜单" >&2
  exit 1
fi
if grep -q 'name="ThemeName".*value="Arc"' \
  "$TMP/root/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/settings.xml" \
  2>/dev/null \
  && grep -q 'name="theme".*value="Arc"' \
    "$TMP/root/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml" \
    2>/dev/null; then
  echo "  OK: GTK 与窗口主题均设为 Arc（Fluent 风格）"
else
  echo "  WARN: Arc 系统主题未正确应用"
fi
if [ -x "$TMP/root/usr/local/bin/ezhou-ensure-panel" ]; then
  echo "  OK: 面板插件自检脚本已打包"
else
  echo "  WARN: 面板插件自检脚本缺失或不可执行"
fi
if [ -f "$TMP/root/etc/live/config.conf.d/ezhou.conf" ]; then
  grep -q 'LIVE_USER_FULLNAME' "$TMP/root/etc/live/config.conf.d/ezhou.conf" \
    && echo "  OK: live 用户全名已品牌化" \
    || echo "  WARN: live 用户全名配置缺失"
fi
if [ -f "$TMP/root/usr/share/plymouth/themes/ezhou/ezhou.plymouth" ]; then
  echo "  OK: 鄂州品牌 Plymouth 主题已打包"
else
  echo "  WARN: Plymouth 品牌主题缺失"
fi
if [ -f "$TMP/root/etc/xdg/xfce4/helpers.rc" ] && grep -q 'WebBrowser=chromium' "$TMP/root/etc/xdg/xfce4/helpers.rc"; then
  echo "  OK: 默认浏览器已指向 Chromium"
else
  echo "  WARN: 默认浏览器配置缺失"
fi
[ -f "$TMP/root/usr/share/themes/Arc/gtk-3.0/gtk.css" ] && echo "  OK: Arc 主题已打包" || echo "  WARN: Arc 主题缺失"
[ -f "$TMP/root/usr/share/icons/Adwaita/index.theme" ] && echo "  OK: Adwaita 图标主题已打包" || echo "  WARN: Adwaita 图标主题缺失"
[ -f "$TMP/root/etc/xdg/picom-ezhou.conf" ] && echo "  OK: picom 毛玻璃配置已打包" || echo "  WARN: picom 配置缺失" 
if [ -x "$TMP/root/etc/skel/Desktop/install-ezhou.desktop" ]; then
  echo "  OK: 安装到硬盘桌面启动器可执行"
else
  echo "  WARN: 安装到硬盘桌面启动器缺失或不可执行"
fi
if [ -x "$TMP/root/etc/skel/Desktop/ezhou-browser.desktop" ]; then
  echo "  OK: Chromium 桌面启动器可执行"
else
  echo "  WARN: Chromium 桌面启动器缺失或不可执行"
fi
if [ -f "$TMP/root/etc/calamares/branding/debian/branding.desc" ] \
  && grep -q 'productName:.*Ezhou Linux.*鄂州品牌网' \
    "$TMP/root/etc/calamares/branding/debian/branding.desc"; then
  echo "  OK: Calamares 产品名已替换为 Fluent 品牌名"
else
  echo "  WARN: Calamares 产品名未正确品牌化"
fi
if [ -f "$TMP/root/etc/calamares/branding/debian/show.qml" ] \
  && grep -q '欢迎使用鄂州品牌网 Linux' \
    "$TMP/root/etc/calamares/branding/debian/show.qml"; then
  echo "  OK: Calamares 欢迎页已替换为鄂州品牌网"
else
  echo "  WARN: Calamares 欢迎页仍含旧文案"
fi
if grep -Rqi 'Install Debian\|Welcome to Debian' \
  "$TMP/root/etc/skel/Desktop" \
  "$TMP/root/etc/calamares/branding/debian" \
  "$TMP/root/usr/share/applications/install-debian.desktop"; then
  echo "  WARN: 安装器中仍残留 Debian 品牌文案"
else
  echo "  OK: 安装器中未发现 Debian 品牌文案"
fi
if unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null \
  | grep -q 'var/lib/flatpak/app/com.usebottles.bottles'; then
  echo "  OK: Bottles Flatpak 已安装"
else
  echo "  WARN: Bottles Flatpak 缺失"
fi
if unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null \
  | grep -q 'etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners/soda-11.0-10'; then
  echo "  OK: Soda Wine Runner 已安装"
else
  echo "  WARN: Soda Wine Runner 缺失"
fi
if [ -x "$TMP/root/usr/local/bin/ezhou-windows-open" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-windows-menu" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-windows-shortcuts" ]; then
  echo "  OK: Windows 程序启动与快捷方式工具已安装"
else
  echo "  WARN: Windows 程序辅助工具缺失或不可执行"
fi
if unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null \
  | grep -q 'etc/skel/.var/app/com.usebottles.bottles/data/bottles/bottles/Windows-应用/bottle.yml'; then
  echo "  OK: 预置 Windows 应用 Bottle 已打包（首次运行无需配置）"
else
  echo "  WARN: 预置 Bottle 缺失，首次打开 EXE 时将自动创建"
fi
if grep -q '^application/x-ms-dos-executable=ezhou-windows-app.desktop$' \
  "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null; then
  echo "  OK: EXE 默认由 Bottles 打开"
else
  echo "  WARN: EXE 文件关联缺失"
fi
unsquashfs -l "$TMP/fs.squashfs" > "$TMP/fs.list" 2>/dev/null || true
HAS_COMPAT=0
if grep -q 'etc/ezhou/windows-compat-enabled' "$TMP/fs.list"; then
  HAS_COMPAT=1
fi
if grep -qE 'ezhou-windows-compat.*\.tar\.(zst|gz)' "$TMP/fs.list"; then
  echo "  WARN: 最终镜像中保留了 Windows 兼容层中间载荷"
else
  echo "  OK: Windows 兼容层中间载荷已清理"
fi

# ---------------------------------------------------------------------------
# 硬性校验：以下每一项都曾是"能构建、能发布、但用户拿到手是坏的"。
# 缺任何一项都会让镜像在用户手里表现为"开机黑屏 / 右键英文 /
# 安装到硬盘点了没反应"，所以这里直接失败，不再只打 WARN。
# ---------------------------------------------------------------------------
hard_fail=0
# "unsquashfs -ll" only lists two directory levels, so deep paths such as
# usr/lib/x86_64-linux-gnu/plymouth/script.so are never shown. Use the full
# listing to find the real paths, then extract just those files.
# With "-d DIR" unsquashfs puts the extracted paths directly in DIR (there
# is no extra "squashfs-root" level).
rm -rf "$TMP/hard"
unsquashfs -l "$TMP/fs.squashfs" > "$TMP/fs.list" 2>/dev/null || true
echo "--- squashfs 中与开机/安装器相关的条目 ---"
grep -Ei 'squashfs-root/.*(plymouth|polkit|sudoers|efibootmgr|bin/ezhou-installer)' \
  "$TMP/fs.list" | grep -v 'themes/ezhou' | head -40 || true

# Extract a file only when it really exists in this image. Asking
# unsquashfs for one missing path aborts the whole extraction, which made
# every hard check fail even though the files were present.
extract_one() {
  local rel="$1"
  grep -qF "squashfs-root/$rel" "$TMP/fs.list" || return 1
  unsquashfs -f -d "$TMP/hard" "$TMP/fs.squashfs" "$rel" >/dev/null 2>&1 || true
}
plymouth_script=""
for p in usr/lib/x86_64-linux-gnu/plymouth/script.so \
  lib/x86_64-linux-gnu/plymouth/script.so \
  usr/lib/plymouth/script.so lib/plymouth/script.so; do
  if grep -qF "squashfs-root/$p" "$TMP/fs.list"; then
    plymouth_script="$p"
    break
  fi
done
[ -z "$plymouth_script" ] || extract_one "$plymouth_script" || true
for p in usr/share/plymouth/themes/ezhou/background.png \
  usr/share/plymouth/themes/ezhou/ezhou.script \
  usr/share/plymouth/themes/ezhou/dot.png \
  etc/plymouth/plymouthd.conf \
  etc/xdg/autostart/polkit-gnome-authentication-agent-1.desktop \
  etc/polkit-1/rules.d/60-ezhou-calamares.rules \
  etc/sudoers.d/ezhou-installer \
  usr/bin/efibootmgr \
  usr/bin/zenity \
  usr/local/bin/ezhou-windows-init \
  etc/xdg/autostart/ezhou-ensure-windows-runtime.desktop \
  usr/libexec/xdg-desktop-portal \
  usr/libexec/xdg-document-portal \
  usr/libexec/xdg-desktop-portal-gtk \
  usr/bin/unsquashfs \
  usr/bin/calamares \
  usr/bin/gnome-software \
  usr/share/applications/ezhou-app-center.desktop \
  usr/local/bin/ezhou-about \
  etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-notifyd.xml \
  usr/bin/xfce4-terminal \
  usr/bin/nm-applet \
  usr/bin/xdg-user-dir \
  usr/bin/fcitx5 \
  usr/sbin/mkfs.fat \
  usr/lib/chromium/locales/zh-CN.pak \
  usr/share/themes/Arc/gtk-3.0/gtk.css \
  usr/share/icons/Adwaita/index.theme \
  etc/default/locale \
  etc/environment \
  etc/calamares/settings.conf \
  etc/calamares/modules/shellprocess.conf \
  etc/calamares/branding/debian/stylesheet.qss \
  etc/lightdm/lightdm-gtk-greeter.conf \
  usr/local/bin/ezhou-installer; do
  extract_one "$p" || true
done
H="$TMP/hard"

echo "--- 硬性校验 ---"
# Debian bookworm's plymouth-set-default-theme does not create an
# /etc/alternatives symlink: it writes "Theme=ezhou" into plymouthd.conf.
if [ -n "$plymouth_script" ] && [ -f "$H/$plymouth_script" ] \
  && [ -f "$H/usr/share/plymouth/themes/ezhou/background.png" ] \
  && [ -f "$H/usr/share/plymouth/themes/ezhou/ezhou.script" ] \
  && [ -f "$H/usr/share/plymouth/themes/ezhou/dot.png" ] \
  && [ -f "$H/etc/plymouth/plymouthd.conf" ] \
  && grep -qE '^[[:space:]]*Theme[[:space:]]*=[[:space:]]*ezhou[[:space:]]*$' \
       "$H/etc/plymouth/plymouthd.conf"; then
  echo "  OK: Plymouth 已安装且默认主题为鄂州品牌背景"
else
  echo "  FAIL: 开机背景未生效（缺少 plymouth / 品牌主题 / 默认主题指向 ezhou）" >&2
  echo "       script=$plymouth_script theme_config=$H/etc/plymouth/plymouthd.conf" >&2
  grep -E 'Theme=' "$H/etc/plymouth/plymouthd.conf" >&2 2>/dev/null || true
  hard_fail=1
fi
if [ -f "$H/etc/xdg/autostart/polkit-gnome-authentication-agent-1.desktop" ] \
  && [ -f "$H/etc/polkit-1/rules.d/60-ezhou-calamares.rules" ] \
  && [ -f "$H/etc/sudoers.d/ezhou-installer" ]; then
  echo "  OK: 安装器可从桌面启动（polkit 认证代理 + 免密规则 + sudoers）"
else
  echo "  FAIL: 安装器启动权限缺失（polkit 代理 / 免密规则 / sudoers）" >&2
  hard_fail=1
fi
if [ -f "$H/usr/bin/efibootmgr" ]; then
  echo "  OK: 已包含 efibootmgr（安装系统后写入 UEFI 启动项）"
else
  echo "  FAIL: 缺少 efibootmgr" >&2
  hard_fail=1
fi

# Runtime desktop commands that task-xfce-desktop only Recommends. These are
# the difference between "the menu entry exists" and "clicking it works".
for c in usr/bin/xfce4-terminal usr/bin/gnome-software usr/bin/nm-applet \
         usr/bin/xdg-user-dir usr/bin/fcitx5 usr/sbin/mkfs.fat usr/bin/calamares; do
  if [ -x "$H/$c" ]; then
    echo "  OK: $c 已安装"
  else
    echo "  FAIL: 缺少 $c（桌面/安装器运行时命令缺失）" >&2
    hard_fail=1
  fi
done

if [ -f "$H/usr/share/applications/ezhou-app-center.desktop" ] \
  && grep -q 'etc/skel/Desktop/ezhou-app-center.desktop' "$TMP/fs.list"; then
  echo "  OK: 应用中心入口已安装（菜单 + 桌面快捷方式）"
else
  echo "  FAIL: 应用中心入口缺失（gnome-software / 桌面快捷方式）" >&2
  hard_fail=1
fi

locale_fail=0
if [ ! -f "$H/etc/default/locale" ]; then
  echo "  FAIL: /etc/default/locale 缺失" >&2
  locale_fail=1
elif ! grep -q '^LANG=zh_CN.UTF-8' "$H/etc/default/locale"; then
  echo "  FAIL: /etc/default/locale 的 LANG 不是 zh_CN.UTF-8" >&2
  cat "$H/etc/default/locale" >&2 || true
  locale_fail=1
fi
if [ ! -f "$H/etc/environment" ]; then
  echo "  FAIL: /etc/environment 缺失" >&2
  locale_fail=1
elif ! grep -q '^GTK_IM_MODULE=fcitx' "$H/etc/environment"; then
  echo "  FAIL: /etc/environment 缺少 GTK_IM_MODULE=fcitx" >&2
  locale_fail=1
fi
if ! grep -q 'usr/lib/locale/zh_CN.utf8' "$TMP/fs.list"; then
  echo "  FAIL: 镜像中没有 /usr/lib/locale/zh_CN.utf8 编译数据" >&2
  grep 'usr/lib/locale' "$TMP/fs.list" | head -20 >&2 || true
  locale_fail=1
fi
if [ "$locale_fail" -eq 0 ]; then
  echo "  OK: 中文 Locale 已生成，fcitx5 输入法环境已配置"
else
  echo "  FAIL: 中文 Locale / 输入法环境缺失" >&2
  hard_fail=1
fi

if [ -s "$H/usr/lib/chromium/locales/zh-CN.pak" ]; then
  echo "  OK: Chromium 中文语言包已安装"
else
  echo "  FAIL: 缺少 Chromium 中文语言包（zh-CN.pak），界面会回退英文" >&2
  hard_fail=1
fi

if [ -f "$H/usr/share/themes/Arc/gtk-3.0/gtk.css" ] \
  && [ -f "$H/usr/share/icons/Adwaita/index.theme" ]; then
  echo "  OK: Fluent 主题栈（Arc + Adwaita）已安装"
else
  echo "  FAIL: Fluent 主题栈缺失（Arc/Adwaita）" >&2
  hard_fail=1
fi

if grep -q 'icons/hicolor/.*/apps/ezhou-start.png' "$TMP/fs.list"; then
  echo "  OK: Fluent 开始按钮图标已安装"
else
  echo "  FAIL: 缺少 ezhou-start.png，开始按钮会回退到旧图标" >&2
  hard_fail=1
fi

if [ -x "$H/usr/local/bin/ezhou-about" ]; then
  echo "  OK: 桌面右键“关于鄂州品牌网”脚本已安装"
else
  echo "  FAIL: 缺少 ezhou-about，桌面右键“关于鄂州品牌网”会消失" >&2
  hard_fail=1
fi

if grep -q 'do-not-disturb.*value="true"' \
  "$H/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-notifyd.xml" 2>/dev/null; then
  echo "  OK: 默认关闭通知弹窗（Do Not Disturb）"
else
  echo "  FAIL: 未设置 xfce4-notifyd Do Not Disturb，登录后仍会弹通知" >&2
  hard_fail=1
fi

if [ -f "$H/etc/calamares/settings.conf" ] \
  && grep -q 'shellprocess' "$H/etc/calamares/settings.conf" \
  && [ -f "$H/etc/calamares/modules/shellprocess.conf" ] \
  && [ -f "$H/etc/calamares/branding/debian/stylesheet.qss" ]; then
  echo "  OK: Calamares Fluent 样式与安装后清理模块已接入"
else
  echo "  FAIL: Calamares Fluent 样式或安装后清理模块缺失" >&2
  hard_fail=1
fi

if [ -f "$H/etc/lightdm/lightdm-gtk-greeter.conf" ] \
  && ! grep -qE '^(greeter-title|logo)=' "$H/etc/lightdm/lightdm-gtk-greeter.conf" \
  && grep -q '^theme-name=Arc-Dark' "$H/etc/lightdm/lightdm-gtk-greeter.conf"; then
  echo "  OK: LightDM 使用有效键与 Arc-Dark 主题"
else
  echo "  FAIL: LightDM 仍含无效键或未设置 Fluent 主题" >&2
  hard_fail=1
fi

# The binary hook is the only place that can set the BIOS menu timeout; check
# the source tree because it is not inside the squashfs.
if grep -q 'timeout 100' "$ROOT/overlay/hooks/normal/0200-ezhou-splash.hook.binary" \
   && grep -q 'ontimeout' "$ROOT/overlay/hooks/normal/0200-ezhou-splash.hook.binary"; then
  echo "  OK: BIOS 启动菜单已设置 10 秒超时"
else
  echo "  FAIL: BIOS 启动菜单仍可能 timeout 0" >&2
  hard_fail=1
fi

# No legacy Windows 7 assets may survive in the image.
if grep -Eq 'themes/(Windows 7|Aerobird)|icons/Windows-7|fonts/truetype/selawik' "$TMP/fs.list"; then
  echo "  FAIL: 镜像中仍残留 Windows 7/Aerobird/Selawik 资产" >&2
  hard_fail=1
else
  echo "  OK: 镜像中未发现 Windows 7 主题残留"
fi
unsquashfs -f -d "$TMP/mo" "$TMP/fs.squashfs" \
  usr/share/locale/zh_CN/LC_MESSAGES/xfdesktop.mo >/dev/null 2>&1 || true
if [ -s "$TMP/mo/usr/share/locale/zh_CN/LC_MESSAGES/xfdesktop.mo" ] \
  && grep -q '新建文件夹' "$TMP/mo/usr/share/locale/zh_CN/LC_MESSAGES/xfdesktop.mo" \
  && grep -q '运行 Windows 程序' "$TMP/mo/usr/share/locale/zh_CN/LC_MESSAGES/xfdesktop.mo" \
  && grep -q '显示桌面' "$TMP/mo/usr/share/locale/zh_CN/LC_MESSAGES/xfdesktop.mo"; then
  echo "  OK: 桌面右键菜单已包含简体中文翻译"
else
  echo "  FAIL: 桌面右键菜单缺少简体中文翻译（xfdesktop.mo）" >&2
  hard_fail=1
fi
if [ -x "$H/usr/local/bin/ezhou-installer" ] \
  && grep -q 'pkexec /usr/bin/calamares' "$H/usr/local/bin/ezhou-installer" \
  && grep -q 'sudo -n /usr/bin/calamares' "$H/usr/local/bin/ezhou-installer" \
  && grep -q 'if \[ "$status" -ne 0 \]; then' "$H/usr/local/bin/ezhou-installer" \
  && [ -x "$H/usr/bin/zenity" ]; then
  echo "  OK: 安装器带 pkexec→sudo 全失败回退，且失败时可弹窗提示"
else
  echo "  FAIL: 安装器缺少全失败回退或 GUI 提示工具（点击后可能无响应）" >&2
  hard_fail=1
fi
if [ -x "$H/usr/local/bin/ezhou-windows-init" ] \
  && grep -q 'bottles_cli new' "$H/usr/local/bin/ezhou-windows-init" \
  && grep -q -- '--runner' "$H/usr/local/bin/ezhou-windows-init"; then
  echo "  OK: EXE 首次运行可自动创建 Bottle（无需用户配置环境）"
else
  echo "  FAIL: Windows 运行环境自动初始化脚本缺失或不完整" >&2
  hard_fail=1
fi
if [ "$HAS_COMPAT" -eq 1 ]; then
  if grep -q 'squashfs-root/var/lib/flatpak/app/com.usebottles.bottles' "$TMP/fs.list" \
    && grep -q 'squashfs-root/etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners/soda-11.0-10/bin/wine' "$TMP/fs.list"; then
    echo "  OK: Bottles 与 Soda Wine Runner 已打入镜像"
  else
    echo "  FAIL: Bottles 或 Soda Wine Runner 未打入镜像" >&2
    hard_fail=1
  fi
  if [ -f "$H/etc/xdg/autostart/ezhou-ensure-windows-runtime.desktop" ]; then
    echo "  OK: Windows 运行环境登录预热已安装"
  else
    echo "  FAIL: Windows 运行环境登录预热缺失" >&2
    hard_fail=1
  fi
else
  echo "  OK: Lite 镜像未内置 Windows 兼容层（可从应用中心安装 Bottles）"
fi
if [ -x "$H/usr/libexec/xdg-desktop-portal" ] \
  && [ -x "$H/usr/libexec/xdg-document-portal" ] \
  && [ -x "$H/usr/libexec/xdg-desktop-portal-gtk" ]; then
  echo "  OK: XDG Desktop / Document Portal 已安装（Flatpak 可转发用户文件）"
else
  echo "  FAIL: XDG Document Portal 缺失（Bottles 无法打开 Downloads 中的 EXE）" >&2
  hard_fail=1
fi
if [ -x "$H/usr/bin/unsquashfs" ]; then
  echo "  OK: Calamares 可从 ISO 解包 squashfs（unsquashfs 已安装）"
else
  echo "  FAIL: 缺少 unsquashfs，Calamares 安装到硬盘必然失败" >&2
  hard_fail=1
fi
# 安装到硬盘时 Calamares 会用 apt 从安装介质安装 grub，介质里必须带仓库。
iso_listing=$({
  xorriso -indev "$ISO" -find / -type f -exec echo -- 2>/dev/null
  xorriso -indev "$ISO" -find -type f 2>/dev/null
} | tr '[:upper:]' '[:lower:]' || true)
for needed in 'dists/bookworm/release' 'pool/main/g/grub2/grub-efi-amd64_' 'pool/main/g/grub2/grub-pc_'; do
  if printf '%s\n' "$iso_listing" | grep -q -- "$needed"; then
    echo "  OK: 安装介质包含 $needed"
  else
    echo "  FAIL: 安装介质缺少 $needed，安装到硬盘时无法离线安装 grub" >&2
    hard_fail=1
  fi
done
if [ "$hard_fail" -ne 0 ]; then
  echo "硬性校验未通过，拒绝发布该镜像。" >&2
  exit 1
fi

echo "校验通过：ISO 可引导且包含品牌文件与 Fluent 主题。"

echo "虚拟机快速预览:"
echo "  qemu-system-x86_64 -m 2048 -cdrom $ISO"
