#!/bin/sh
# 桌面快捷方式通过 ezhou-windows-run 直接驱动内置 Wine 运行时。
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
export EZHOU_ENSURE_TIMEOUT=3
export FAKE_LOG="$TMP/wine.log"
mkdir -p "$HOME" "$EZ_WINEPREFIX" "$EZHOU_RUNNER_DIR/bin"
: > "$EZ_WINEPREFIX/system.reg"
: > "$EZ_WINEPREFIX/user.reg"

cat > "$EZHOU_RUNNER_DIR/bin/wine" <<'EOF'
#!/bin/sh
printf 'wine dlloverrides=%s %s\n' "$WINEDLLOVERRIDES" "$*" >> "$FAKE_LOG"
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

printf 'MZ' > "$TMP/game.exe"

# 旧参数格式（快捷方式 v1.7.x 遗留）：<Bottle> <文件>
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-run" \
  "Windows Apps" "$TMP/game.exe"

grep -q "wine dlloverrides=mscoree,mshtml= $TMP/game.exe" "$FAKE_LOG" || {
  echo "legacy shortcut did not launch the executable through wine" >&2
  exit 1
}

# 新参数格式：<文件>
: > "$FAKE_LOG"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-run" "$TMP/game.exe"
grep -q "wine dlloverrides=mscoree,mshtml= $TMP/game.exe" "$FAKE_LOG" || {
  echo "single-argument launch did not reach wine" >&2
  exit 1
}

# 缺少运行时应当给出错误，而不是静默成功。
rm -f "$TMP/prefix/system.reg"
if EZHOU_RUNNER_DIR="$TMP/no-runner" \
   sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-run" \
     "$TMP/game.exe" >/dev/null 2>&1; then
  echo "launch without a runner must fail" >&2
  exit 1
fi

echo "windows direct run tests passed"
