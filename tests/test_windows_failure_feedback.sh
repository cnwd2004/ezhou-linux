#!/bin/sh
# 运行失败时窗口必须给出原因和日志，而不是静默退出。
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
export XDG_CACHE_HOME="$TMP/cache"
export DIALOG_LOG="$TMP/dialog"
mkdir -p "$HOME" "$EZ_WINEPREFIX" "$EZHOU_RUNNER_DIR/bin" "$TMP/bin" "$TMP/cache"
: > "$EZ_WINEPREFIX/system.reg"
: > "$EZ_WINEPREFIX/user.reg"

cat > "$EZHOU_RUNNER_DIR/bin/wine" <<'EOF'
#!/bin/sh
echo 'fake wine exploded' >&2
exit 23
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

cat > "$TMP/bin/zenity" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DIALOG_LOG"
EOF
chmod +x "$TMP/bin/zenity"
PATH="$TMP/bin:$PATH"
export PATH

printf 'MZ' > "$TMP/Firefox Installer.exe"

status=0
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-open" \
  "$TMP/Firefox Installer.exe" || status=$?

test "$status" -eq 23 || {
  echo "open should propagate the wine exit code, got $status" >&2
  exit 1
}
grep -q 'run.log' "$DIALOG_LOG" || {
  echo "failure dialog does not point at the run log" >&2
  exit 1
}
grep -q 'fake wine exploded' "$DIALOG_LOG" || {
  echo "failure dialog does not include the wine error" >&2
  exit 1
}

echo "windows failure feedback tests passed"
