#!/usr/bin/env bash
# 检查生成 ISO 中是否包含品牌文件与 Win11 主题。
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

# 3) 从 ISO 中提取 squashfs，列出内部文件校验品牌资源与 Win11 主题
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# live 会话的中文界面靠启动参数里的 locales=zh_CN.UTF-8（live-config 在启动时
# 据此写 /etc/default/locale），ISO 里的 bootsplash/grub 配置如果没有它，进桌面
# 就是英文界面，所以直接当硬性条件校验。
echo "--- 启动参数（语言）---"
BOOT_CFG=""
for candidate in /isolinux/live.cfg /boot/grub/live.cfg /boot/grub/grub.cfg \
  /isolinux/isolinux.cfg /live.cfg /grub/grub.cfg; do
  rm -f "$TMP/boot.cfg"
  if xorriso -osirrox on -indev "$ISO" -extract "$candidate" \
       "$TMP/boot.cfg" >/dev/null 2>&1 && [ -s "$TMP/boot.cfg" ]; then
    BOOT_CFG="$TMP/boot.cfg"
    break
  fi
done
if [ -n "$BOOT_CFG" ] && grep -q 'locales=zh_CN.UTF-8' "$BOOT_CFG"; then
  echo "  OK: 启动参数带 locales=zh_CN.UTF-8（进桌面默认中文界面）"
  grep -o 'locales=[^ ]*' "$BOOT_CFG" | sort -u || true
else
  echo "  FAIL: 启动参数缺少 locales=zh_CN.UTF-8（Live 会话会是英文界面）" >&2
  hard_fail=1
fi
# isolinux 的 timeout=0 表示“永远等用户按键”。第一次 QEMU 冒烟测试就卡在这个
# 菜单上：屏幕上只有 Boot menu 和 Press ENTER，虚拟机看起来像死机。产品镜像
# 必须自己往下走，所以把 timeout 也当硬性条件（0 或缺失都算失败）。
rm -f "$TMP/isolinux.cfg"
if xorriso -osirrox on -indev "$ISO" -extract /isolinux/isolinux.cfg "$TMP/isolinux.cfg" \
     >/dev/null 2>&1 && [ -s "$TMP/isolinux.cfg" ]; then
  ISO_TIMEOUT=$(sed -n 's/^timeout[[:space:]]\{1,\}\([0-9]\{1,\}\).*/\1/p' "$TMP/isolinux.cfg" | head -n 1)
  if [ -n "$ISO_TIMEOUT" ] && [ "$ISO_TIMEOUT" -gt 0 ] 2>/dev/null; then
    echo "  OK: 启动菜单会自动进入（timeout=${ISO_TIMEOUT}）"
  else
    echo "  FAIL: isolinux 菜单不会自动进入（timeout=${ISO_TIMEOUT:-0}，开机后必须手按回车）" >&2
    hard_fail=1
  fi
else
  echo "  FAIL: ISO 里找不到 /isolinux/isolinux.cfg，无法确认启动菜单超时" >&2
  hard_fail=1
fi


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
unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null | grep -Ei 'wallpaper\.png|lightdm-background\.png|ezhou-kiosk|ezhou\.json|themes/Win11-Dark|dconf/db/local|99-ezhou-session|nemo/actions|cinnamon-l10n|config\.conf\.d/ezhou\.conf|99-ezhou\.conf|ezhou-logo\.png|ezhou-installer\.png|calamares/branding/debian|plymouth/themes/ezhou|0090-ezhou-browser|icons/Win11|selawik' || {
  echo "squashfs 中未发现品牌/主题文件，请检查 overlay/ 与 configure.sh" >&2
  exit 1
}

echo "--- 关键配置内容抽查（Cinnamon 会话 / 默认值 / 用户名 / 登录背景 / Plymouth / 浏览器）---"
mkdir -p "$TMP/root"
unsquashfs -f -d "$TMP/root" "$TMP/fs.squashfs" \
  etc/lightdm/lightdm.conf.d/99-ezhou-session.conf \
  etc/dconf/db/local.d/00-ezhou \
  etc/dconf/profile/user \
  etc/live/config.conf.d/ezhou.conf \
  usr/share/plymouth/themes/ezhou/ezhou.plymouth \
  etc/xdg/mimeapps.list \
  etc/skel/Desktop/install-ezhou.desktop \
  etc/skel/Desktop/ezhou-browser.desktop \
  etc/calamares/branding/debian/branding.desc \
  etc/calamares/branding/debian/show.qml \
  usr/share/applications/install-debian.desktop \
  usr/share/pixmaps/ezhou-installer.png \
  usr/local/share/applications/ezhou-windows-app.desktop \
  usr/local/bin/ezhou-windows-open \
  usr/local/bin/ezhou-windows-runtime \
  usr/local/bin/ezhou-windows-init \
  usr/local/bin/ezhou-windows-menu \
  usr/local/bin/ezhou-windows-run \
  usr/local/bin/ezhou-windows-shortcuts \
  "usr/share/themes/Win11-Dark/cinnamon/cinnamon.css" \
  "usr/share/themes/Win11-Dark/metacity-1/metacity-theme-3.xml" \
  "usr/share/themes/Win11-Dark/index.theme" \
  etc/alternatives/x-www-browser \
  usr/share/nemo/actions/ezhou-windows-run.nemo_action 2>/dev/null || true
SESSION_CONF="$TMP/root/etc/lightdm/lightdm.conf.d/99-ezhou-session.conf"
if grep -q '^user-session=cinnamon$' "$SESSION_CONF" 2>/dev/null \
  && grep -q '^autologin-session=cinnamon$' "$SESSION_CONF" 2>/dev/null; then
  echo "  OK: lightdm 默认会话与自动登录会话均为 Cinnamon"
else
  echo "  WARN: lightdm 默认会话未指向 Cinnamon"
fi
DCONF_DEFAULTS="$TMP/root/etc/dconf/db/local.d/00-ezhou"
if grep -q "picture-uri='file:///usr/share/backgrounds/ezhou/wallpaper.png'" \
    "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q "^\[org/cinnamon/desktop/default-applications/terminal\]$" "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q "exec='xfce4-terminal'" "$DCONF_DEFAULTS" 2>/dev/null; then
  echo "  OK: Cinnamon 默认壁纸/终端已设置"
else
  echo "  WARN: Cinnamon 默认值未写全"
fi
# 浏览器没有 Cinnamon schema，由 update-alternatives 与 mimeapps 决定：
# alternatives 的符号链接会落在 /etc/alternatives/x-www-browser。
BROWSER_ALT="$TMP/root/etc/alternatives/x-www-browser"
if [ -L "$BROWSER_ALT" ] && [ "$(readlink "$BROWSER_ALT")" = "/usr/bin/chromium" ]; then
  echo "  OK: 默认浏览器通过 x-www-browser 指向 Chromium"
else
  echo "  WARN: 默认浏览器未通过 update-alternatives 指向 Chromium"
fi
if [ -f "$TMP/root/etc/dconf/profile/user" ]; then
  echo "  OK: dconf profile 已启用 system-db:local"
else
  echo "  WARN: 缺少 /etc/dconf/profile/user（系统默认值不会生效）"
fi
# Live 用户是免密的（sudo 免密），锁屏没有安全意义，却会让“开机后放着不动”的
# 机器停在密码框前——第一次 QEMU 冒烟测试就抓到了一张只有时钟的锁屏图。
if grep -q '^lock-enabled=false$' "$DCONF_DEFAULTS" 2>/dev/null; then
  echo "  OK: 锁屏已关闭（Live 免密用户不会被空密码锁在桌面外）"
else
  echo "  FAIL: dconf 没有关闭锁屏（lock-enabled=false 缺失）" >&2
  hard_fail=1
fi

# Windows 11 皮肤：主题要真装进镜像，并且默认值指向它。
WIN11_THEME="$TMP/root/usr/share/themes/Win11-Dark"
if [ -f "$WIN11_THEME/cinnamon/cinnamon.css" ] && [ -f "$WIN11_THEME/metacity-1/metacity-theme-3.xml" ]; then
  echo "  OK: Win11 皮肤含 Cinnamon/Muffin 主题（cinnamon.css + metacity-1）"
else
  echo "  FAIL: Win11 皮肤缺少 Cinnamon 或 Muffin 主题文件（会退回 Adwaita）" >&2
  hard_fail=1
fi
if grep -q "name='Win11-Dark'" "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q "gtk-theme='Win11-Dark'" "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q "icon-theme='Win11'" "$DCONF_DEFAULTS" 2>/dev/null; then
  echo "  OK: Cinnamon 默认主题已指向 Win11-Dark / Win11 图标"
else
  echo "  FAIL: Cinnamon 默认主题未指向 Win11-Dark / Win11" >&2
  hard_fail=1
fi
if grep -q "enabled-applets=\['panel1:center:0:menu@cinnamon.org" "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q "panels-height=\['1:44'\]" "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q 'sound@cinnamon.org' "$DCONF_DEFAULTS" 2>/dev/null \
  && grep -q 'power@cinnamon.org' "$DCONF_DEFAULTS" 2>/dev/null; then
  echo "  OK: 任务栏布局已按 Win11 预设（底部面板 44px + 居中开始菜单/窗口列表 + 托盘）"
else
  echo "  FAIL: 任务栏布局未按 Win11 预设" >&2
  hard_fail=1
fi
if grep -q '^use-desktop-grid=true$' "$DCONF_DEFAULTS" 2>/dev/null; then
  echo "  OK: Nemo 桌面网格已启用（图标自动靠左排列）"
else
  echo "  FAIL: 未启用 Nemo 桌面网格，图标位置会沿用旧布局" >&2
  hard_fail=1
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
if grep -q 'text/html=chromium.desktop' "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null; then
  echo "  OK: 默认浏览器已指向 Chromium"
else
  echo "  WARN: 默认浏览器配置缺失"
fi
if [ -f "$TMP/root/usr/share/nemo/actions/ezhou-windows-run.nemo_action" ]; then
  echo "  OK: 桌面右键“运行 Windows 程序”动作已打包"
else
  echo "  WARN: 缺少 Nemo 右键动作"
fi 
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
  && grep -q 'productName:.*鄂州品牌网 Linux' \
    "$TMP/root/etc/calamares/branding/debian/branding.desc"; then
  echo "  OK: Calamares 产品名已替换为鄂州品牌网"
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
  | grep -Eq 'var/lib/flatpak/app/com\.usebottles\.bottles|etc/skel/\.var/app/com\.usebottles\.bottles'; then
  echo "  FAIL: 镜像仍残留 Bottles/Flatpak（体积与启动故障源）" >&2
  hard_fail=1
else
  echo "  OK: Bottles/Flatpak 已移除（Runner 直接运行）"
fi
if [ -x "$TMP/root/usr/local/bin/ezhou-windows-open" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-windows-runtime" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-windows-menu" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-windows-shortcuts" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-windows-init" ]; then
  echo "  OK: Windows 程序启动、内置运行时与快捷方式工具已安装"
else
  echo "  FAIL: Windows 程序辅助工具缺失或不可执行" >&2
  hard_fail=1
fi
if unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null \
  | grep -q 'etc/skel/.local/share/ezhou/windows/prefix/system.reg'; then
  echo "  OK: 预初始化的 Wine prefix 已打包（首次双击更快）"
else
  echo "  WARN: 预初始化 prefix 缺失（首次运行会现场初始化）"
fi
if grep -q '^application/x-ms-dos-executable=ezhou-windows-app.desktop$' \
  "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null; then
  echo "  OK: EXE 双击由内置 Wine 运行时直接打开"
else
  echo "  WARN: EXE 文件关联缺失"
fi
# .lnk 的关联和 EXE 是两条独立记录：EXE 修好而 .lnk 掉了，用户双击快捷方式
# 仍然是"没有程序能打开"。Nemo 只认 mimeapps.list，所以这条必须是硬校验。
if grep -q '^application/x-ms-shortcut=ezhou-windows-app.desktop$' \
  "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null \
  && grep -q 'application/x-ms-shortcut' \
  "$TMP/root/usr/local/share/applications/ezhou-windows-app.desktop" 2>/dev/null; then
  echo "  OK: .lnk 快捷方式双击由内置 Wine 运行时直接打开"
else
  echo "  FAIL: .lnk 关联缺失（双击 Windows 快捷方式会提示没有程序能打开）" >&2
  hard_fail=1
fi
if unsquashfs -l "$TMP/fs.squashfs" 2>/dev/null \
  | grep -q 'ezhou-windows-compat-'; then
  echo "  WARN: 最终镜像中保留了 Windows 兼容层中间载荷"
else
  echo "  OK: Windows 兼容层中间载荷已清理"
fi

# ---------------------------------------------------------------------------
# 硬性校验：以下每一项都曾是"能构建、能发布、但用户拿到手是坏的"。
# 缺任何一项都会让镜像在用户手里表现为"开机黑屏 / 右键英文 /
# 安装到硬盘点了没反应"，所以这里直接失败，不再只打 WARN。
# ---------------------------------------------------------------------------
hard_fail=${hard_fail:-0}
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
  etc/plymouth/plymouthd.conf \
  etc/xdg/autostart/polkit-gnome-authentication-agent-1.desktop \
  etc/polkit-1/rules.d/60-ezhou-calamares.rules \
  etc/sudoers.d/ezhou-installer \
  usr/bin/efibootmgr \
  usr/bin/zenity \
  usr/local/bin/ezhou-windows-init \
  usr/local/bin/ezhou-windows-runtime \
  usr/local/bin/ezhou-app-center \
  usr/local/bin/ezhou-app-center-backend \
  usr/local/bin/ezhou-wallpaper \
  usr/local/bin/ezhou-display-auto \
  etc/sudoers.d/ezhou-live \
  usr/share/nemo/actions/zz-ezhou-about.nemo_action \
  usr/share/nemo/actions/ezhou-change-wallpaper.nemo_action \
  usr/share/applications/ezhou-wallpaper.desktop \
  usr/local/bin/ezhou-preload \
  etc/skel/Desktop/ezhou-app-center.desktop \
  usr/share/applications/ezhou-portal.desktop \
  usr/share/icons/hicolor/256x256/apps/ezhou-start-orb.png \
  usr/share/icons/hicolor/48x48/apps/ezhou-start-orb.png \
  usr/bin/cinnamon-session \
  usr/bin/muffin \
  usr/bin/nemo \
  usr/share/cinnamon-session/sessions/cinnamon.session \
  etc/lightdm/lightdm.conf.d/99-ezhou-session.conf \
  etc/dconf/db/local \
  etc/dconf/profile/user \
  usr/share/nemo/actions/ezhou-windows-run.nemo_action \
  etc/chromium.d/ezhou.conf \
  etc/xdg/autostart/ezhou-preload.desktop \
  etc/xdg/autostart/ezhou-ensure-windows-runtime.desktop \
  usr/libexec/xdg-desktop-portal \
  usr/libexec/xdg-document-portal \
  usr/libexec/xdg-desktop-portal-gtk \
  usr/bin/unsquashfs \
  usr/local/bin/ezhou-install-deb \
  usr/local/bin/ezhou-polkit-agent \
  usr/local/bin/ezhou-expand-overlay \
  etc/systemd/system/ezhou-expand-overlay.service \
  etc/systemd/system/multi-user.target.wants/ezhou-expand-overlay.service \
  usr/bin/xclip \
  usr/bin/xfce4-clipman \
  usr/bin/fcitx5 \
  usr/bin/pulseaudio \
  usr/bin/alsamixer \
  etc/xdg/autostart/ezhou-pulseaudio.desktop \
  usr/bin/mugshot \
  usr/libexec/accounts-daemon \
  usr/bin/xfce4-terminal \
  usr/bin/pkexec \
  usr/lib/polkit-1/polkitd \
  usr/share/applications/ezhou-deb-install.desktop \
  etc/sudoers.d/50-ezhou-packages \
  etc/sudoers.d/50-ezhou-admin \
  etc/xdg/mimeapps.list \
  etc/xdg/autostart/ezhou-clipman.desktop \
  etc/xdg/autostart/ezhou-fcitx5.desktop \
  etc/xdg/autostart/ezhou-polkit-agent.desktop \
  etc/xdg/autostart/ezhou-display-auto.desktop \
  etc/skel/.xprofile \
  etc/skel/.config/fcitx5/profile \
  usr/local/bin/ezhou-installer; do
  extract_one "$p" || true
done
H="$TMP/hard"

# 这些文件在硬性解包之后才能检查（$TMP/root 只放了 dconf 等少量文件）。
if [ -f "$H/usr/share/nemo/actions/zz-ezhou-about.nemo_action" ]; then
  echo "  OK: “关于鄂州品牌网”右键动作已打包"
else
  echo "  FAIL: “关于鄂州品牌网”右键动作缺失" >&2
  hard_fail=1
fi
if grep -q 'NOPASSWD: /usr/local/bin/ezhou-app-center-backend' \
  "$H/etc/sudoers.d/ezhou-live" 2>/dev/null; then
  echo "  OK: Live 用户可免密调用应用中心后端"
else
  echo "  FAIL: Live 用户无法提权，应用中心会卡在安装" >&2
  hard_fail=1
fi
if [ -x "$H/usr/local/bin/ezhou-wallpaper" ]; then
  echo "  OK: 壁纸选择器已打包"
else
  echo "  FAIL: 壁纸选择器缺失" >&2
  hard_fail=1
fi

echo "--- 硬性校验 ---"
# Debian bookworm's plymouth-set-default-theme does not create an
# /etc/alternatives symlink: it writes "Theme=ezhou" into plymouthd.conf.
if [ -n "$plymouth_script" ] && [ -f "$H/$plymouth_script" ] \
  && [ -f "$H/usr/share/plymouth/themes/ezhou/background.png" ] \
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
for mo in cinnamon nemo; do
  unsquashfs -f -d "$TMP/mo" "$TMP/fs.squashfs" \
    "usr/share/locale/zh_CN/LC_MESSAGES/$mo.mo" >/dev/null 2>&1 || true
done
CINNAMON_MO="$TMP/mo/usr/share/locale/zh_CN/LC_MESSAGES/cinnamon.mo"
NEMO_MO="$TMP/mo/usr/share/locale/zh_CN/LC_MESSAGES/nemo.mo"
if [ -s "$CINNAMON_MO" ] && [ -s "$NEMO_MO" ]; then
  echo "  OK: Cinnamon/Nemo 中文语言包已就位（cinnamon-l10n）"
  if ! grep -q '桌面' "$CINNAMON_MO"; then
    echo "  WARN: cinnamon.mo 中未找到“桌面”字样，请人工确认翻译覆盖" >&2
  fi
else
  echo "  FAIL: 缺少 Cinnamon 中文语言包（cinnamon-l10n 没装进镜像，菜单会是英文）" >&2
  hard_fail=1
fi
if [ -f "$H/etc/lightdm/lightdm.conf.d/99-ezhou-session.conf" ] \
  && grep -q '^user-session=cinnamon$' "$H/etc/lightdm/lightdm.conf.d/99-ezhou-session.conf" \
  && [ -x "$H/usr/bin/cinnamon-session" ] \
  && [ -x "$H/usr/bin/muffin" ] \
  && [ -x "$H/usr/bin/nemo" ]; then
  echo "  OK: 默认桌面为 Cinnamon（cinnamon-session + Muffin + Nemo 均已打包）"
else
  echo "  FAIL: Cinnamon 桌面不完整（会话配置 / cinnamon-session / muffin / nemo）" >&2
  hard_fail=1
fi
if [ -f "$H/etc/dconf/profile/user" ] \
  && grep -q '^system-db:local$' "$H/etc/dconf/profile/user" \
  && [ -f "$H/etc/dconf/db/local" ]; then
  echo "  OK: dconf 系统默认值已编译（壁纸/终端/浏览器/中文语言）"
else
  echo "  FAIL: dconf 系统默认值未编译（dconf update 没执行或缺少 profile）" >&2
  hard_fail=1
fi
# LightDM 按文件名字典序合并 lightdm.conf.d/*.conf：排在 99-ezhou-session.conf
# 之后的片段可以再改回默认会话（live-config 的片段排在 50，没问题；但别人后来
# 加一个 zz-*.conf 就会悄悄把用户踢回裸 X）。所以要求我们这份必须是最后一个。
LAST_LIGHTDM_CONF=$(grep -E '^squashfs-root/etc/lightdm/lightdm\.conf\.d/[^/]+\.conf$' "$TMP/fs.list" 2>/dev/null \
  | sed 's|^squashfs-root/etc/lightdm/lightdm\.conf\.d/||' | sort | tail -n 1)
if [ "$LAST_LIGHTDM_CONF" = "99-ezhou-session.conf" ]; then
  echo "  OK: LightDM 会话片段顺序正确（99-ezhou-session.conf 是最后一个，不会被覆盖）"
else
  echo "  FAIL: LightDM 配置片段 ${LAST_LIGHTDM_CONF:-<none>} 排在 99-ezhou-session.conf 之后，可能覆盖会话选择" >&2
  hard_fail=1
fi
# zram 只在 /etc/systemd/.../zramswap.service 或 rc 链接存在时才真的会启用。
# zram-tools 装了但没 enable 时，内存压缩根本不生效（低内存机器会卡死）。
if grep -qE '^squashfs-root/(etc/systemd/system/[^/]*\.wants/zramswap\.service|etc/init\.d/zramswap|etc/rc[0-9S]\.d/[SK][0-9]+zramswap)$' "$TMP/fs.list" 2>/dev/null; then
  echo "  OK: zram 内存压缩已启用（开机自启链接存在）"
else
  echo "  FAIL: zram 未启用（zram-tools 已装但没有开机自启，低内存机器会卡）" >&2
  hard_fail=1
fi

# cinnamon-session，即使 autologin-session=cinnamon 也会退回默认会话（黑屏/退回
# 到无面板的裸 X），因此必须把会话文件本身也校验一遍。
XSESSION_FILE=$(grep -E '^squashfs-root/usr/share/xsessions/.*\.desktop$' "$TMP/fs.list" 2>/dev/null \
  | head -n 1 | sed 's|^squashfs-root/||')
if [ -n "$XSESSION_FILE" ]; then
  extract_one "$XSESSION_FILE"
  if grep -q '^Exec=cinnamon-session' "$H/$XSESSION_FILE" 2>/dev/null; then
    echo "  OK: LightDM 会话文件已指向 Cinnamon（$XSESSION_FILE）"
  else
    echo "  FAIL: 会话文件 $XSESSION_FILE 未指向 cinnamon-session（登录后进不了 Cinnamon）" >&2
    hard_fail=1
  fi
else
  echo "  FAIL: /usr/share/xsessions 下没有会话文件（LightDM 无法启动 Cinnamon）" >&2
  hard_fail=1
fi
# Cinnamon 的“本体 + 桌面图标 + 中文字体”三件套缺一个，用户看到的就是黑屏、
# 白桌面或方框字，所以一并卡住。
CIN_BIN=0; NEMO_BIN=0; CJK_FONT=0
grep -qE '^squashfs-root/usr/bin/cinnamon$' "$TMP/fs.list" 2>/dev/null && CIN_BIN=1
grep -qE '^squashfs-root/usr/bin/nemo$' "$TMP/fs.list" 2>/dev/null && NEMO_BIN=1
grep -q "font-name='Noto Sans CJK SC 10'" "$TMP/root/etc/dconf/db/local.d/00-ezhou" 2>/dev/null && CJK_FONT=1
if [ "$CIN_BIN" = 1 ] && [ "$NEMO_BIN" = 1 ] && [ "$CJK_FONT" = 1 ]; then
  echo "  OK: Cinnamon 本体、Nemo 与中文字体默认值齐全"
else
  echo "  FAIL: Cinnamon 运行面不完整（usr/bin/cinnamon / usr/bin/nemo / 中文字体默认值）" >&2
  echo "        cinnamon=$CIN_BIN nemo=$NEMO_BIN cjk-font=$CJK_FONT" >&2
  hard_fail=1
fi
# 桌面图标由 Nemo 绘制：cinnamon.session 的 RequiredComponents 里必须点名
# nemo-desktop，否则 Cinnamon 是启动了，但桌面上什么都没有（启动器全消失）。
extract_one usr/share/cinnamon-session/sessions/cinnamon.session || true
CS="$H/usr/share/cinnamon-session/sessions/cinnamon.session"
if [ -f "$CS" ]; then
  if grep -qE 'nemo-autostart|nemo-desktop' "$CS"; then
    echo "  OK: Cinnamon 会话会拉起 Nemo 桌面（桌面图标与启动器可见）"
    if grep -qE '^squashfs-root/(usr/bin/nemo-desktop|usr/share/applications/nemo-autostart\.desktop)$' "$TMP/fs.list"; then
      echo "  OK: Nemo 桌面组件文件齐全（nemo-desktop / nemo-autostart.desktop）"
    else
      echo "  WARN: 会话点名了 nemo-autostart，但没找到对应可执行文件或 .desktop" >&2
      grep -E 'nemo' "$TMP/fs.list" 2>/dev/null | head -n 12 >&2 || true
    fi
  else
    echo "  WARN: cinnamon.session 未点名 nemo-autostart，桌面图标可能不显示" >&2
    grep -E '^(RequiredComponents|DefaultProvider|DesktopName)' "$CS" >&2 || true
  fi
else
  echo "  WARN: 未找到 cinnamon.session 会话定义" >&2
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
  && grep -q 'SKEL_PREFIX' "$H/usr/local/bin/ezhou-windows-init" \
  && grep -q 'ezhou-windows-runtime' "$H/usr/local/bin/ezhou-windows-init"; then
  echo "  OK: EXE 首次运行可恢复预置 prefix 并预热（无需用户配置环境）"
else
  echo "  FAIL: Windows 运行环境自动初始化脚本缺失或不完整" >&2
  hard_fail=1
fi
if grep -q 'squashfs-root/usr/lib/ezhou/wine/soda-8.0-2/bin/wine' "$TMP/fs.list"; then
  echo "  OK: 系统级 Soda Wine Runner 已打入镜像"
else
  echo "  FAIL: Soda Wine Runner 未打入镜像" >&2
  hard_fail=1
fi
if grep -q 'squashfs-root/var/lib/flatpak/app/com.usebottles.bottles' "$TMP/fs.list"; then
  echo "  FAIL: 镜像仍包含 Bottles Flatpak（应已移除）" >&2
  hard_fail=1
else
  echo "  OK: 镜像不再包含 Bottles Flatpak"
fi
if [ -f "$H/etc/xdg/autostart/ezhou-ensure-windows-runtime.desktop" ]; then
  echo "  OK: Windows 运行环境登录预热已安装"
else
  echo "  FAIL: Windows 运行环境登录预热缺失" >&2
  hard_fail=1
fi
if [ -x "$H/usr/local/bin/ezhou-windows-runtime" ] \
  && grep -q 'WINEDLLOVERRIDES' "$H/usr/local/bin/ezhou-windows-runtime" \
  && grep -q 'wineboot' "$H/usr/local/bin/ezhou-windows-runtime"; then
  echo "  OK: 内置 Wine 运行时已安装（双击 EXE 不再弹出下载向导）"
else
  echo "  FAIL: 内置 Wine 运行时缺失或不完整（EXE 无法开箱即用）" >&2
  hard_fail=1
fi
if [ -x "$H/usr/local/bin/ezhou-app-center" ] \
  && [ -x "$H/usr/local/bin/ezhou-app-center-backend" ] \
  && [ -f "$H/etc/skel/Desktop/ezhou-app-center.desktop" ]; then
  echo "  OK: 应用中心已安装并出现在桌面"
  if grep -q 'dldir1v6.qq.com/weixin/Universal/Linux/WeChatLinux_x86_64.deb' \
    "$H/usr/local/bin/ezhou-app-center"; then
    echo "  OK: 微信下载直链已指向当前官方域名 dldir1v6.qq.com"
  else
    echo "  FAIL: 微信下载直链仍是旧域名，应用中心会 404" >&2
    hard_fail=1
  fi
else
  echo "  FAIL: 应用中心或桌面入口缺失" >&2
  hard_fail=1
fi
if [ -f "$H/usr/share/applications/ezhou-portal.desktop" ] \
  && grep -q '^Name=鄂州品牌网$' "$H/usr/share/applications/ezhou-portal.desktop" \
  && [ ! -e "$H/etc/skel/Desktop/ezhou-portal.desktop" ]; then
  echo "  OK: 鄂州品牌网入口已安装（右键菜单/应用菜单，桌面不再放图标）"
else
  echo "  FAIL: 鄂州品牌网入口缺失或仍被当作桌面图标" >&2
  hard_fail=1
fi
if [ -f "$H/usr/share/icons/hicolor/256x256/apps/ezhou-start-orb.png" ]; then
  echo "  OK: 品牌开始按钮图标资源已打包（Win11 皮肤使用）"
else
  echo "  WARN: 缺少 256x256 ezhou-start-orb.png（Win11 皮肤会用到）"
fi
if [ -x "$H/usr/local/bin/ezhou-install-deb" ] \
  && [ -f "$H/usr/share/applications/ezhou-deb-install.desktop" ] \
  && grep -q 'application/vnd.debian.binary-package' "$H/usr/share/applications/ezhou-deb-install.desktop" 2>/dev/null \
  && grep -q 'application/vnd.debian.binary-package=ezhou-deb-install.desktop' "$H/etc/xdg/mimeapps.list" 2>/dev/null \
  && grep -q 'sudo -n' "$H/usr/local/bin/ezhou-install-deb" 2>/dev/null \
  && grep -q 'NOPASSWD: /usr/bin/apt-get' "$H/etc/sudoers.d/50-ezhou-packages" 2>/dev/null \
  && grep -q 'NOPASSWD: ALL' "$H/etc/sudoers.d/50-ezhou-admin" 2>/dev/null; then
  echo "  OK: .deb 双击安装已关联系统包管理器（自动解决依赖，免密码提权）"
else
  echo "  FAIL: .deb 安装器未正确关联 MIME 或免密提权" >&2
  for f in usr/local/bin/ezhou-install-deb \
    usr/share/applications/ezhou-deb-install.desktop \
    etc/xdg/mimeapps.list; do
    if [ -e "$H/$f" ]; then
      echo "  [diag] $f mode=$(stat -c '%a' "$H/$f" 2>/dev/null) size=$(wc -c <"$H/$f" 2>/dev/null)" >&2
    else
      echo "  [diag] MISSING $f" >&2
    fi
  done
  grep -n 'debian.binary-package' "$H/etc/xdg/mimeapps.list" 2>&1 | head -n 4 >&2 || true
  grep -n 'debian.binary-package' "$H/usr/share/applications/ezhou-deb-install.desktop" 2>&1 | head -n 4 >&2 || true
  grep -n 'debian.binary-package' "$H/etc/xdg/mimeapps.list" 2>&1 | head -n 4 >&2 || true
  hard_fail=1
fi
if [ -x "$H/usr/bin/xclip" ] \
  && [ -x "$H/usr/bin/fcitx5" ] \
  && [ -f "$H/etc/xdg/autostart/ezhou-fcitx5.desktop" ] \
  && [ -f "$H/etc/xdg/autostart/ezhou-clipman.desktop" ] \
  && grep -q 'GTK_IM_MODULE=fcitx' "$H/etc/skel/.xprofile" 2>/dev/null \
  && grep -q 'pinyin' "$H/etc/skel/.config/fcitx5/profile" 2>/dev/null; then
  echo "  OK: 中文输入法（fcitx5）与剪贴板管理器已预装并随会话启动"
else
  echo "  FAIL: 中文输入法或剪贴板管理器缺失" >&2
  hard_fail=1
fi
# 声音：Cinnamon 只依赖 gir1.2-cvc-1.0（音量控件库），PulseAudio 本体是任务包的
# 推荐项，被 --no-install-recommends 砍掉后任务栏音量图标是灰的、Chromium 与 Wine
# 也没有声音（它们只连 PulseAudio）。这里把“声音栈在不在”变成硬校验。
if [ -x "$H/usr/bin/pulseaudio" ] \
  && [ -f "$H/etc/xdg/autostart/ezhou-pulseaudio.desktop" ]; then
  echo "  OK: 声音栈已打包（PulseAudio + ALSA 工具 + 会话自启动）"
else
  echo "  FAIL: 缺少 PulseAudio 或声音自启动项，任务栏音量图标会失效" >&2
  grep -E 'squashfs-root/(usr/bin/pulseaudio|etc/xdg/autostart/ezhou-pulseaudio.desktop)' \
    "$TMP/fs.list" >&2 2>/dev/null || true
  hard_fail=1
fi
# Cinnamon 菜单/系统设置里的“用户账户”与“编辑资料”调用 mugshot；任务包只把
# 它放在 Suggests 里，漏装时会弹“执行进程'mugshot'失败（没有那个文件或目录）”。
# mugshot 通过 accounts-daemon(D-Bus) 读写用户资料，两者必须同时在场。
if [ -x "$H/usr/bin/mugshot" ] && [ -x "$H/usr/libexec/accounts-daemon" ]; then
  echo "  OK: 编辑个人资料（mugshot + accountsservice）已预装"
else
  echo "  FAIL: 缺少 mugshot 或 accounts-daemon，“编辑个人资料”会报错" >&2
  grep -E 'squashfs-root/(usr/bin/mugshot|usr/libexec/accounts-daemon)' \
    "$TMP/fs.list" >&2 2>/dev/null || true
  hard_fail=1
fi
if [ -x "$H/usr/bin/xfce4-terminal" ]; then
  echo "  OK: 默认终端为 xfce4-terminal（Ctrl+Shift+V 粘贴可用）"
else
  echo "  FAIL: 缺少 xfce4-terminal，终端会退回 xterm（Ctrl+Shift+V 无效）" >&2
  hard_fail=1
fi
if [ -x "$H/usr/bin/xterm" ]; then
  echo "  FAIL: 镜像仍含 xterm，开始菜单会出现重复终端" >&2
  hard_fail=1
else
  echo "  OK: 未安装 xterm，只保留 xfce4-terminal"
fi
# 体验模式的根分区是内存盘，默认只有一半内存；大软件（如 TRAE 需 1.5 GB）
# 必须靠开机扩容 + 安装前空间预检，否则只会“转圈没下文”。
if [ -x "$H/usr/local/bin/ezhou-expand-overlay" ] \
  && [ -f "$H/etc/systemd/system/ezhou-expand-overlay.service" ] \
  && [ -L "$H/etc/systemd/system/multi-user.target.wants/ezhou-expand-overlay.service" ] \
  && grep -q 'Installed-Size' "$H/usr/local/bin/ezhou-install-deb" 2>/dev/null \
  && grep -q 'update-desktop-database' "$H/usr/local/bin/ezhou-install-deb" 2>/dev/null \
  && grep -q 'x-terminal-emulator' "$H/usr/local/bin/ezhou-install-deb" 2>/dev/null; then
  echo "  OK: .deb 安装有终端进度与结果提示，并已扩容根分区、刷新开始菜单"
else
  echo "  FAIL: .deb 安装反馈或根分区扩容缺失" >&2
  for f in usr/local/bin/ezhou-expand-overlay \
    etc/systemd/system/ezhou-expand-overlay.service \
    etc/systemd/system/multi-user.target.wants/ezhou-expand-overlay.service; do
    if [ -e "$H/$f" ]; then
      echo "  [diag] $f mode=$(stat -c '%a' "$H/$f" 2>/dev/null) size=$(wc -c <"$H/$f" 2>/dev/null)" >&2
    else
      echo "  [diag] MISSING $f" >&2
    fi
  done
  hard_fail=1
fi
if [ -x "$H/usr/bin/pkexec" ] \
  && [ -f "$H/usr/lib/polkit-1/polkitd" ] \
  && [ -f "$H/etc/xdg/autostart/ezhou-polkit-agent.desktop" ]; then
  echo "  OK: 管理员提权组件（pkexec + polkitd + 图形认证代理）已安装"
else
  echo "  FAIL: 管理员提权组件缺失（pkexec / polkitd / 认证代理），软件中心会提示权限不够" >&2
  hard_fail=1
fi
if grep -q -- '--no-first-run' "$H/etc/chromium.d/ezhou.conf" 2>/dev/null \
  && grep -q -- '--disk-cache-dir=/dev/shm' "$H/etc/chromium.d/ezhou.conf" 2>/dev/null \
  && [ -x "$H/usr/local/bin/ezhou-preload" ] \
  && [ -f "$H/etc/xdg/autostart/ezhou-preload.desktop" ]; then
  echo "  OK: 浏览器启动优化与页面缓存预热已安装"
else
  echo "  FAIL: 浏览器启动优化缺失" >&2
  hard_fail=1
fi
if [ -x "$H/usr/libexec/xdg-desktop-portal" ] \
  && [ -x "$H/usr/libexec/xdg-document-portal" ] \
  && [ -x "$H/usr/libexec/xdg-desktop-portal-gtk" ]; then
  echo "  OK: XDG Desktop / Document Portal 已安装（Chromium 文件选择器可访问用户文件）"
else
  echo "  FAIL: XDG Document Portal 缺失（Chromium 无法打开 Downloads 中的文件）" >&2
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

echo "校验通过：ISO 可引导且包含品牌文件与 Win11 主题。"

echo "虚拟机快速预览:"
echo "  qemu-system-x86_64 -m 2048 -cdrom $ISO"
