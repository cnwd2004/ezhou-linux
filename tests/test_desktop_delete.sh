#!/bin/sh
# 「桌面上的文件删不掉」的回归测试。
#
# 原因链：live 镜像 /etc/skel/Desktop 是 root:root，user-setup 复制到家目录后
# 用户没有写权限 -> 桌面图标删不掉、右键新建文件夹也静默失败；同时镜像里没有
# gvfs，回收站目录不存在时「移到回收站」直接报错。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SETUP="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-session-setup"
LIGHTDM="$ROOT/overlay/includes.chroot/etc/lightdm/lightdm.conf.d/99-ezhou-session.conf"
PKGS="$ROOT/overlay/hooks/normal/0001-ezhou-packages.hook.chroot"
USERHOOK="$ROOT/overlay/hooks/normal/0060-ezhou-user.hook.chroot"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

[ -f "$SETUP" ] || fail "缺少 ezhou-session-setup"
[ -x "$SETUP" ] || fail "ezhou-session-setup 没有可执行位"
sh -n "$SETUP" || fail "ezhou-session-setup 语法错误"

grep -q 'chown -R' "$SETUP" || fail "登录脚本没有修正子目录所有权"
grep -q 'chmod u+rwx' "$SETUP" || fail "登录脚本没有修正桌面写权限"
grep -q 'Trash/files' "$SETUP" || fail "登录脚本没有准备回收站目录"
grep -q 'Trash/info' "$SETUP" || fail "登录脚本没有准备回收站 info 目录"

[ -f "$LIGHTDM" ] || fail "缺少 lightdm 会话配置"
grep -q 'session-setup-script=/usr/local/bin/ezhou-session-setup' "$LIGHTDM" \
  || fail "lightdm 没有挂上 session-setup-script"
grep -q '^user-session=cinnamon$' "$LIGHTDM" \
  || fail "lightdm 没有把默认会话设为 Cinnamon"

grep -q 'gvfs-daemons' "$PKGS" || fail "镜像没有安装 gvfs-daemons（回收站后端）"
grep -q 'gvfs \\' "$PKGS" || fail "镜像没有安装 gvfs 基础包"

grep -q 'chown 1000:1000 "/etc/skel/\$d"' "$USERHOOK" \
  || fail "0060 钩子没有把 skel 标准目录转给用户"
grep -q 'chmod 0755 "/etc/skel/\$d"' "$USERHOOK" \
  || fail "0060 钩子没有设置 skel 目录权限"

# 登录脚本必须是幂等的：重复执行也只是 chown/chmod。
count=$(grep -c 'exit 0' "$SETUP")
[ "$count" -ge 2 ] || fail "登录脚本缺少提前退出分支"

echo "desktop delete permissions OK"
