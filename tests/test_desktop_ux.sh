#!/bin/sh
# 真机使用反馈回归：终端粘贴、.deb 双击安装、输入法与软件中心权限。
# 1.9.0 起桌面是 Cinnamon，自启动项统一用 OnlyShowIn=Cinnamon。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

PKG_HOOK="$ROOT/overlay/hooks/normal/0001-ezhou-packages.hook.chroot"
BRAND_HOOK="$ROOT/overlay/hooks/normal/0100-ezhou-brand.hook.chroot"
AUTOSTART="$ROOT/overlay/includes.chroot/etc/xdg/autostart"
SKEL="$ROOT/overlay/includes.chroot/etc/skel"
DEB_BIN="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-install-deb"
DEB_DESKTOP="$ROOT/overlay/includes.chroot/usr/share/applications/ezhou-deb-install.desktop"
MIMEAPPS="$ROOT/overlay/includes.chroot/etc/xdg/mimeapps.list"
CENTER_BIN="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-app-center"
VERIFY="$ROOT/verify.sh"

# --- 剪贴板：终端粘贴来自网页的文本 ---------------------------------------
for pkg in xclip xsel xfce4-clipman; do
  grep -q "^  $pkg\\b" "$PKG_HOOK" || {
    echo "系统未预装 $pkg，终端粘贴网页内容可能失效" >&2
    exit 1
  }
done
test -f "$AUTOSTART/ezhou-clipman.desktop" || {
  echo "缺少剪贴板管理器自启动项" >&2
  exit 1
}
grep -q '^Exec=xfce4-clipman$' "$AUTOSTART/ezhou-clipman.desktop"
grep -q '^OnlyShowIn=Cinnamon;$' "$AUTOSTART/ezhou-clipman.desktop" || {
  echo "剪贴板自启动项只对 XFCE 生效，Cinnamon 下不会运行" >&2
  exit 1
}

# --- .deb 双击安装，apt 自动解决依赖 --------------------------------------
test -f "$DEB_BIN" || { echo "缺少 .deb 安装脚本" >&2; exit 1; }
grep -qE '^#!/bin/(ba)?sh$' "$DEB_BIN"
grep -q 'apt-get install' "$DEB_BIN"
grep -q 'pkexec' "$DEB_BIN"
# 双击后必须能看到进度和结果：默认在终端窗口里跑，结束弹出结果对话框
grep -q 'x-terminal-emulator' "$DEB_BIN" || {
  echo "安装 .deb 时没有打开终端窗口，用户只会看到转圈没有结果" >&2
  exit 1
}
grep -q 'zenity' "$DEB_BIN" || {
  echo "安装 .deb 结束后没有结果对话框" >&2
  exit 1
}
grep -q 'Installed-Size' "$DEB_BIN" || {
  echo "安装 .deb 前没有检查剩余空间（内存盘装大软件会失败）" >&2
  exit 1
}
grep -q '安装空间不足' "$DEB_BIN"
grep -q 'no space left' "$DEB_BIN"
grep -q 'update-desktop-database' "$DEB_BIN" || {
  echo "安装后没有刷新开始菜单缓存" >&2
  exit 1
}
grep -q 'create_shortcuts' "$DEB_BIN" || {
  echo "安装后没有创建桌面快捷方式" >&2
  exit 1
}
test -f "$DEB_DESKTOP" || { echo "缺少 .deb 安装器桌面入口" >&2; exit 1; }
grep -q '^Exec=/usr/local/bin/ezhou-install-deb %f$' "$DEB_DESKTOP"
grep -q '^MimeType=application/vnd.debian.binary-package;$' "$DEB_DESKTOP"
grep -q 'application/vnd.debian.binary-package=ezhou-deb-install.desktop' "$MIMEAPPS"
# 0090-ezhou-browser 会用浏览器版 mimeapps.list 覆盖 /etc/xdg/mimeapps.list，
# 因此浏览器源文件与 0100 钩子都必须保留 .deb 关联。
grep -q 'application/vnd.debian.binary-package=ezhou-deb-install.desktop' \
  "$ROOT/overlay/includes.chroot/usr/local/share/ezhou/mimeapps.list"
grep -q 'application/vnd.debian.binary-package=' "$BRAND_HOOK"
grep -q 'ezhou-install-deb' "$BRAND_HOOK"
# 双击 .deb 不应要求输入密码：sudoers 免密规则 + 脚本优先 sudo -n
SUDOERS="$ROOT/overlay/includes.chroot/etc/sudoers.d/50-ezhou-packages"
test -f "$SUDOERS" || { echo "缺少免密包管理 sudoers 规则" >&2; exit 1; }
grep -q 'NOPASSWD: /usr/bin/apt-get' "$SUDOERS"
grep -q '^%sudo ALL=' "$SUDOERS"
grep -q 'sudo -n' "$DEB_BIN"
grep -q 'chmod 0440 /etc/sudoers.d/50-ezhou-packages' "$BRAND_HOOK"
# 管理员命令（宝塔安装、gparted 等）也必须能免密提权，否则 live 会话无密码可用
ADMIN_SUDOERS="$ROOT/overlay/includes.chroot/etc/sudoers.d/50-ezhou-admin"
test -f "$ADMIN_SUDOERS" || { echo "缺少管理员免密 sudoers 规则" >&2; exit 1; }
grep -q '^%sudo ALL=(ALL) NOPASSWD: ALL$' "$ADMIN_SUDOERS"
grep -q 'chmod 0440 /etc/sudoers.d/50-ezhou-admin' "$BRAND_HOOK"

# --- 中文输入法：fcitx5 预装并随会话启动 ----------------------------------
for pkg in fcitx5 fcitx5-modules fcitx5-chinese-addons fcitx5-frontend-gtk3 fcitx5-config-qt; do
  grep -q "^  $pkg\\b" "$PKG_HOOK" || {
    echo "系统未预装 $pkg" >&2
    exit 1
  }
done
test -f "$AUTOSTART/ezhou-fcitx5.desktop" || {
  echo "缺少输入法自启动项" >&2
  exit 1
}
# fcitx5 既可用 -d 也可用 -d --replace；后者会顶掉已有实例，避免会话里
# 出现两份输入法进程（旧检查只接受 -d，导致 v1.8.11 构建在测试阶段静默失败）。
grep -qE '^Exec=fcitx5 -d( --replace)?$' "$AUTOSTART/ezhou-fcitx5.desktop" || {
  echo "输入法自启动项 Exec 不是 fcitx5 -d 或 fcitx5 -d --replace" >&2
  exit 1
}
grep -q '^OnlyShowIn=Cinnamon;$' "$AUTOSTART/ezhou-fcitx5.desktop" || {
  echo "输入法自启动项只对 XFCE 生效，Cinnamon 下不会运行" >&2
  exit 1
}
grep -q 'GTK_IM_MODULE' "$SKEL/.xprofile"
grep -q 'QT_IM_MODULE' "$SKEL/.xprofile"
grep -q 'XMODIFIERS' "$SKEL/.xprofile"
grep -q 'pinyin' "$SKEL/.config/fcitx5/profile"
# /etc/environment + Xsession.d 才是桌面会话真正读到的位置
grep -q 'GTK_IM_MODULE' \
  "$ROOT/overlay/includes.chroot/etc/X11/Xsession.d/70ezhou-im"
grep -q 'GTK_IM_MODULE' "$ROOT/overlay/includes.chroot/etc/environment"

# --- 编辑个人资料：mugshot + accounts-daemon -------------------------------
# 任务包只把 mugshot 放在 Suggests，--no-install-recommends 时不会装，
# 菜单里的“编辑个人资料”就会弹“执行进程'mugshot'失败（没有那个文件或目录）”。
for pkg in mugshot accountsservice; do
  grep -q "^  $pkg\\b" "$PKG_HOOK" || {
    echo "系统未预装 $pkg，“编辑个人资料”会报错" >&2
    exit 1
  }
done
grep -q 'mugshot' "$VERIFY" || {
  echo "verify.sh 缺少 mugshot 检查" >&2
  exit 1
}

# --- 软件中心：权限提示更明确，并列出输入法与更多软件 ----------------------
test -f "$AUTOSTART/ezhou-polkit-agent.desktop" || {
  echo "缺少 PolicyKit 认证代理自启动项" >&2
  exit 1
}
grep -q '^OnlyShowIn=Cinnamon;$' "$AUTOSTART/ezhou-polkit-agent.desktop" || {
  echo "PolicyKit 认证代理只对 XFCE 生效，Cinnamon 下提权会失败" >&2
  exit 1
}
grep -q 'ezhou-polkit-agent' "$BRAND_HOOK"
# pkexec 与 polkitd 必须随系统安装，否则提权失败会表现为“权限不够”。
for pkg in pkexec polkitd; do
  grep -q "^  $pkg\\b" "$PKG_HOOK" || {
    echo "系统未预装 $pkg，管理员提权会失败" >&2
    exit 1
  }
done
grep -q 'def show_error' "$CENTER_BIN"
grep -q '无法获得管理员权限' "$CENTER_BIN"
for pkg in fcitx5 fcitx5-chinese-addons fcitx5-config-qt telegram-desktop blender; do
  grep -q "\"$pkg\"" "$CENTER_BIN" || {
    echo "应用中心缺少软件条目：$pkg" >&2
    exit 1
  }
done
apps=$(grep -c '^    ("' "$CENTER_BIN")
[ "$apps" -ge 45 ] || {
  echo "应用中心软件条目过少（$apps < 45）" >&2
  exit 1
}

# --- 终端：必须是 xfce4-terminal，xterm 不支持 Ctrl+Shift+V ----------------
if grep -q '^  xterm ' "$PKG_HOOK"; then
  echo "包列表仍含 xterm：开始菜单会出现重复终端" >&2
  exit 1
fi
grep -q '^  xfce4-terminal ' "$PKG_HOOK" || {
  echo "系统未预装 xfce4-terminal，终端会退回 xterm（Ctrl+Shift+V 无效）" >&2
  exit 1
}
grep -q 'update-alternatives --set x-terminal-emulator /usr/bin/xfce4-terminal' "$PKG_HOOK" || {
  echo "未把 xfce4-terminal 设为默认终端模拟器" >&2
  exit 1
}
grep -q "exec='xfce4-terminal'" \
  "$ROOT/overlay/includes.chroot/etc/dconf/db/local.d/00-ezhou" || {
  echo "Cinnamon 的默认终端没有指向 xfce4-terminal" >&2
  exit 1
}

# --- 体验模式根分区扩容：内存盘默认只有一半内存 ----------------------------
EXPAND_BIN="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-expand-overlay"
EXPAND_UNIT="$ROOT/overlay/includes.chroot/etc/systemd/system/ezhou-expand-overlay.service"
test -f "$EXPAND_BIN" || { echo "缺少根分区扩容脚本" >&2; exit 1; }
grep -q 'remount,size=' "$EXPAND_BIN"
grep -q 'MemTotal' "$EXPAND_BIN"
test -f "$EXPAND_UNIT" || { echo "缺少根分区扩容 systemd 服务" >&2; exit 1; }
grep -q 'ExecStart=/usr/local/bin/ezhou-expand-overlay' "$EXPAND_UNIT"
grep -q 'systemctl enable ezhou-expand-overlay.service' "$BRAND_HOOK" || {
  echo "扩容服务没有设为开机启动" >&2
  exit 1
}
grep -q '^  desktop-file-utils \\$' "$PKG_HOOK" || {
  echo "未安装 desktop-file-utils，开始菜单刷新会失败" >&2
  exit 1
}
grep -q '^  zram-tools$' "$PKG_HOOK" || {
  echo "未安装 zram-tools，内存紧张时体验模式容易卡死" >&2
  exit 1
}

# --- verify.sh 必须检查这些新增内容 ---------------------------------------
for needle in '中文输入法' '\.deb 双击安装' 'ezhou-install-deb' 'fcitx5' 'pkexec' 'xfce4-terminal' \
  'ezhou-expand-overlay' '根分区扩容' 'cinnamon'; do
  grep -q "$needle" "$VERIFY" || {
    echo "verify.sh 缺少检查：$needle" >&2
    exit 1
  }
done

echo "desktop UX regression tests passed"
