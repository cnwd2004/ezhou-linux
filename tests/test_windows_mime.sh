#!/bin/sh
# EXE 双击流程：直接使用内置 Wine 运行时，不经过 Bottles/Flatpak 图形向导。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

export HOME="$TMP/home"
export EZ_WINEPREFIX="$TMP/prefix"
export EZHOU_RUNNER_DIR="$TMP/runner"
export EZHOU_RUNTIME_LOG="$TMP/runtime.log"
export FAKE_LOG="$TMP/wine.log"
export DESKTOP_DIR="$TMP/desktop"
mkdir -p "$HOME" "$EZ_WINEPREFIX" "$EZHOU_RUNNER_DIR/bin" "$DESKTOP_DIR" \
  "$TMP/bin" "$TMP/cache"
: > "$EZ_WINEPREFIX/system.reg"
: > "$EZ_WINEPREFIX/user.reg"

cat > "$EZHOU_RUNNER_DIR/bin/wine" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"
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

# Bottles must not be part of the default double-click path.
cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf 'flatpak was invoked: %s\n' "$*" >&2
exit 99
EOF
chmod +x "$TMP/bin/flatpak"

# 模拟 Windows 程序安装后写入开始菜单，双击后应生成桌面快捷方式。
START_MENU="$EZ_WINEPREFIX/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Demo"
mkdir -p "$START_MENU"
printf 'MZ' > "$START_MENU/Demo.lnk"

printf 'MZ' > "$TMP/setup.exe"
PATH="$TMP/bin:$PATH"
export PATH
XDG_CACHE_HOME="$TMP/cache"
export XDG_CACHE_HOME

cd "$TMP"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-open" setup.exe

grep -q "$TMP/setup.exe" "$FAKE_LOG" || {
  echo "setup.exe was not passed to wine" >&2
  exit 1
}

test -f "$DESKTOP_DIR/Demo.desktop" || {
  echo "shortcut from the Windows Start Menu was not created" >&2
  exit 1
}
grep -q '^Exec=/usr/local/bin/ezhou-windows-run "' "$DESKTOP_DIR/Demo.desktop" || {
  echo "generated shortcut does not use the direct runtime" >&2
  exit 1
}
grep -q '^X-Ezhou-WindowsShortcut=true$' "$DESKTOP_DIR/Demo.desktop" || {
  echo "generated shortcut is missing its marker" >&2
  exit 1
}

for mime in \
  application/x-ms-dos-executable \
  application/x-msi \
  application/x-ms-shortcut \
  application/x-wine-extension-msp; do
  grep -q "^$mime=ezhou-windows-app.desktop$" \
    "$ROOT/overlay/includes.chroot/usr/local/share/ezhou/mimeapps.list"
done

echo "windows MIME tests passed"
