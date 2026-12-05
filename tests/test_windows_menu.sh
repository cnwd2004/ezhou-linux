#!/bin/sh
# 右键“运行 Windows 程序”：选择文件后直接用内置 Wine 运行时打开。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

export HOME="$TMP/home"
export EZ_WINEPREFIX="$TMP/prefix"
export EZHOU_RUNNER_DIR="$TMP/runner"
export EZHOU_ENSURE_TIMEOUT=3
export FAKE_WINE_LOG="$TMP/wine.log"
export FAKE_FLATPAK_CALL="$TMP/flatpak.called"
mkdir -p "$HOME" "$EZ_WINEPREFIX" "$EZHOU_RUNNER_DIR/bin" "$TMP/bin" "$TMP/work" \
  "$TMP/cache"
: > "$EZ_WINEPREFIX/system.reg"
: > "$EZ_WINEPREFIX/user.reg"

cat > "$EZHOU_RUNNER_DIR/bin/wine" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_WINE_LOG"
EOF
cat > "$EZHOU_RUNNER_DIR/bin/wineboot" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$EZHOU_RUNNER_DIR/bin/wineserver" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$EZHOU_RUNNER_DIR"/bin/*

# 选择器返回工作目录下的 fake.exe。
cat > "$TMP/bin/zenity" <<'EOF'
#!/bin/sh
printf 'fake.exe\n'
EOF
# 默认路径不允许回退到 Bottles/Flatpak。
cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf 'flatpak was invoked\n' > "$FAKE_FLATPAK_CALL"
exit 99
EOF
chmod +x "$TMP/bin/zenity" "$TMP/bin/flatpak"
PATH="$TMP/bin:$PATH"
export PATH
XDG_CACHE_HOME="$TMP/cache"
export XDG_CACHE_HOME

printf 'MZ' > "$TMP/work/fake.exe"
cd "$TMP/work"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-menu"

grep -q "fake.exe" "$FAKE_WINE_LOG" || {
  echo "菜单入口没有通过 Wine 运行时启动程序" >&2
  exit 1
}
test ! -e "$FAKE_FLATPAK_CALL" || {
  echo "菜单入口不应再依赖 Bottles/Flatpak" >&2
  exit 1
}

echo "windows menu tests passed"
