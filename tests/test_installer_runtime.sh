#!/bin/sh
# “安装到硬盘”运行时回归测试。
# v1.7.22 在 pkexec 返回 1 时既不回退 sudo 也不弹窗，桌面表现为"点了没反应"。
# 这里用桩程序模拟 polkit 拒绝，验证任意失败码都会回退，且最终失败可见。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

mkdir -p "$TMP/bin"
LAUNCHER="$TMP/ezhou-installer"
# Redirect the absolute binary paths to the sandbox so the test never
# touches the real /usr/bin/calamares or /etc/fstab.
sed -e "s#/usr/bin/calamares#$TMP/calamares#g" \
  -e "s#/usr/bin/mv#$TMP/mv#g" \
  -e "s#/run/live/medium#$TMP/live-medium#g" \
  -e "s#/lib/live/mount/medium#$TMP/live-medium#g" \
  -e "s#/proc/cmdline#$TMP/cmdline#g" \
  "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-installer" > "$LAUNCHER"
chmod +x "$LAUNCHER"
mkdir -p "$TMP/live-medium"
printf 'BOOT_IMAGE=/live/vmlinuz boot=live' > "$TMP/cmdline"
printf '#!/bin/sh\nprintf "calamares\\n" >> "$CALL_LOG"\n' > "$TMP/calamares"
printf '#!/bin/sh\nprintf "mv %s\\n" "$*" >> "$CALL_LOG"\n' > "$TMP/mv"
chmod +x "$TMP/calamares" "$TMP/mv"

cat > "$TMP/bin/id" <<'EOF'
#!/bin/sh
printf '1000\n'
EOF
cat > "$TMP/bin/xhost" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$TMP/bin/zenity" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DIALOG_LOG"
EOF
cat > "$TMP/bin/pkexec" <<'EOF'
#!/bin/sh
printf 'pkexec %s\n' "$*" >> "$CALL_LOG"
exit "${FAKE_PKEXEC_STATUS:-0}"
EOF
cat > "$TMP/bin/sudo" <<'EOF'
#!/bin/sh
printf 'sudo %s\n' "$*" >> "$CALL_LOG"
exit "${FAKE_SUDO_STATUS:-0}"
EOF
chmod +x "$TMP/bin/"*

PATH="$TMP/bin:$PATH"
HOME="$TMP/home"
CALL_LOG="$TMP/calls"
DIALOG_LOG="$TMP/dialogs"
FAKE_PKEXEC_STATUS=1
FAKE_SUDO_STATUS=0
export PATH HOME CALL_LOG DIALOG_LOG FAKE_PKEXEC_STATUS FAKE_SUDO_STATUS

# Polkit refuses with a plain status 1 (the v1.7.22 silent case).
sh "$LAUNCHER"
grep -q '^pkexec ' "$CALL_LOG"
grep -q '^sudo ' "$CALL_LOG"
grep -q 'calamares' "$CALL_LOG"
test ! -f "$DIALOG_LOG"

# Both privilege paths fail -> an on-screen error must be requested.
: > "$CALL_LOG"
: > "$DIALOG_LOG"
FAKE_SUDO_STATUS=1
sh "$LAUNCHER" && true
grep -q '^pkexec ' "$CALL_LOG"
grep -q '^sudo ' "$CALL_LOG"
grep -q '无法启动安装程序' "$DIALOG_LOG"

echo "installer runtime tests passed"
