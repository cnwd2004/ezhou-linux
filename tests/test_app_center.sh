#!/bin/sh
# 应用中心：桌面入口、国内源切换、安装/卸载调用。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

BIN="$ROOT/overlay/includes.chroot/usr/local/bin"
DESKTOP="$ROOT/overlay/includes.chroot/usr/share/applications/ezhou-app-center.desktop"
BACKEND="$BIN/ezhou-app-center-backend"

test -x "$BACKEND" || { echo "后端脚本不可执行" >&2; exit 1; }
test -f "$DESKTOP" || { echo "缺少应用中心桌面入口" >&2; exit 1; }
grep -q '^Name=应用中心$' "$DESKTOP"
grep -q '^Exec=/usr/local/bin/ezhou-app-center$' "$DESKTOP"
grep -q '^Icon=ezhou-app-center$' "$DESKTOP"
grep -q '^Categories=System;PackageManager;$' "$DESKTOP"

# GTK3 的 Gtk.Revealer 只有 set_reveal_child；调用 set_revealed 会让窗口在启动时崩溃。
grep -q 'set_reveal_child' "$BIN/ezhou-app-center"
if grep -q 'set_revealed' "$BIN/ezhou-app-center"; then
  echo "应用中心仍调用 Gtk.Revealer.set_revealed（GTK3 中不存在，会启动崩溃）" >&2
  exit 1
fi

grep -q 'tuna.tsinghua.edu.cn' "$BACKEND"
grep -q 'mirrors.ustc.edu.cn' "$BACKEND"
grep -q 'mirrors.aliyun.com' "$BACKEND"
grep -q 'apt-get update' "$BACKEND"
grep -q 'install -y --no-install-recommends' "$BACKEND"
grep -q 'dldir1v6.qq.com/weixin/Universal/Linux/WeChatLinux_x86_64.deb' "$BIN/ezhou-app-center"

# 图形界面脚本必须能编译（Windows 的 python3 可能是应用商店占位程序）。
PY=""
for cand in python3 python; do
  if "$cand" -c 'import py_compile' >/dev/null 2>&1; then
    PY=$cand
    break
  fi
done
if [ -n "$PY" ]; then
  "$PY" -m py_compile "$BIN/ezhou-app-center" || {
    echo "应用中心界面无法编译" >&2
    exit 1
  }
fi

# mirror-status 读取 sources.list 中的首个 deb 行。
printf 'deb https://mirrors.tuna.tsinghua.edu.cn/debian bookworm main\n' \
  > "$TMP/sources.list"
host=$(EZHOU_SOURCES="$TMP/sources.list" sh "$BACKEND" mirror-status)
test "$host" = "https://mirrors.tuna.tsinghua.edu.cn/debian" || {
  echo "mirror-status 输出错误: $host" >&2
  exit 1
}

# installed 子命令使用 dpkg-query，按状态判断。
mkdir -p "$TMP/bin"
cat > "$TMP/bin/dpkg-query" <<'EOF'
#!/bin/sh
case "${3:-}" in
  installed-pkg) printf 'install ok installed' ;;
  *) printf 'deinstall ok config-files' ;;
esac
EOF
chmod +x "$TMP/bin/dpkg-query"
PATH="$TMP/bin:$PATH"
export PATH
sh "$BACKEND" installed installed-pkg
if sh "$BACKEND" installed other-pkg; then
  echo "installed 子命令对未安装软件返回成功" >&2
  exit 1
fi

# 在 CI 的 root 环境中完整走一遍安装/卸载路径（apt-get 用替身）。
if [ "$(id -u)" = "0" ]; then
  cat > "$TMP/bin/apt-get" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_APT_LOG"
EOF
  cat > "$TMP/bin/curl" <<'EOF'
#!/bin/sh
exit 22
EOF
  chmod +x "$TMP/bin/apt-get" "$TMP/bin/curl"
  export FAKE_APT_LOG="$TMP/apt.log"
  printf 'deb http://deb.debian.org/debian bookworm main\n' > "$TMP/sources.list"
  EZHOU_SOURCES="$TMP/sources.list" sh "$BACKEND" install vlc
  grep -q '^update ' "$TMP/apt.log"
  grep -q '^install -y --no-install-recommends vlc$' "$TMP/apt.log"
  EZHOU_SOURCES="$TMP/sources.list" sh "$BACKEND" remove vlc
  grep -q '^remove -y --purge vlc$' "$TMP/apt.log"
fi

echo "app center tests passed"
