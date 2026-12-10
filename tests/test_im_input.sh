#!/bin/sh
# 中文输入法与应用中心「国产软件」入口的回归测试。
#
# 背景（v1.8.10 用户反馈：输入法完全无法使用）：
#   * 镜像只把 GTK_IM_MODULE/QT_IM_MODULE/XMODIFIERS 写进 /etc/skel/.xprofile，
#     而 Debian 的 /etc/X11/Xsession 只 source ~/.xsessionrc 与 Xsession.d/*，
#     从不读取 ~/.xprofile，于是 fcitx5 起来了，程序却拿不到输入法模块。
#   * 应用中心只有 Debian 软件包，微信/QQ/钉钉/WPS 不在 Debian 仓库里，
#     所以列表里“什么都没有”。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
INC="$ROOT/overlay/includes.chroot"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

# --- 输入法环境变量 -------------------------------------------------------
ENVFILE="$INC/etc/environment"
[ -f "$ENVFILE" ] || fail "缺少 /etc/environment（登录会话读不到输入法变量）"
for kv in GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx 'XMODIFIERS=@im=fcitx'; do
  grep -q "^${kv}\$" "$ENVFILE" || fail "/etc/environment 缺少 ${kv}"
done

XSESSION="$INC/etc/X11/Xsession.d/70ezhou-im"
[ -f "$XSESSION" ] || fail "缺少 Xsession.d/70ezhou-im（X 会话不会导出输入法变量）"
for name in GTK_IM_MODULE QT_IM_MODULE XMODIFIERS; do
  grep -q "export ${name}=" "$XSESSION" || fail "70ezhou-im 没有导出 ${name}"
done

PROFILE="$INC/etc/skel/.config/fcitx5/profile"
[ -f "$PROFILE" ] || fail "缺少 skel 的 fcitx5 profile（默认没有拼音输入法）"
grep -q '^DefaultIM=pinyin$' "$PROFILE" || fail "fcitx5 profile 没有把拼音设为默认输入法"
grep -q '^Name=pinyin$' "$PROFILE" || fail "fcitx5 profile 没有拼音项"

AUTOSTART="$INC/etc/xdg/autostart/ezhou-fcitx5.desktop"
[ -f "$AUTOSTART" ] || fail "缺少 fcitx5 自启动项"
grep -q '^Exec=fcitx5 ' "$AUTOSTART" || fail "fcitx5 自启动项没有启动 fcitx5"
grep -q '^OnlyShowIn=Cinnamon;$' "$AUTOSTART" || fail "fcitx5 自启动项没有限定 Cinnamon 会话"

HOOK="$ROOT/overlay/hooks/normal/0001-ezhou-packages.hook.chroot"
grep -q 'fcitx5-frontend-qt5' "$HOOK" || fail "缺少 Qt 输入法前端（WPS 等 Qt 程序无法输入中文）"
grep -q 'fcitx5-chinese-addons' "$HOOK" || fail "缺少 fcitx5 中文附加包"

# --- 应用中心：国产软件入口 ----------------------------------------------
CENTER="$INC/usr/local/bin/ezhou-app-center"
[ -f "$CENTER" ] || fail "缺少应用中心脚本"
for token in 'wechat' '微信' 'WPS Office' '安装本地包' 'DOWNLOADS'; do
  grep -q "$token" "$CENTER" || fail "应用中心缺少 ${token} 入口"
done
grep -q 'Gtk.Revealer.set_reveal_child\|set_reveal_child' "$CENTER" || fail "应用中心用了错误 Revealer API"

BACKEND="$INC/usr/local/bin/ezhou-app-center-backend"
grep -q '^install_file()' "$BACKEND" || fail "后端缺少 install_file 函数（本地 deb 无法安装）"
grep -q 'install-file)' "$BACKEND" || fail "后端缺少 install-file 子命令"
grep -q '!<arch>' "$BACKEND" || fail "后端没有校验 deb 文件头"

echo "input method + app center catalog OK"
