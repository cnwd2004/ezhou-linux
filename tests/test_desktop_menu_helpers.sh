#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

mkdir -p "$TMP/bin" "$TMP/Desktop"
cat > "$TMP/bin/xdg-user-dir" <<EOF
#!/bin/sh
printf '%s\n' '$TMP/Desktop'
EOF
cat > "$TMP/bin/xfce4-terminal" <<'EOF'
#!/bin/sh
pwd > "$TERMINAL_CWD"
EOF
cat > "$TMP/bin/wmctrl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$WMCTRL_CALL"
EOF
chmod +x "$TMP/bin/xdg-user-dir" "$TMP/bin/xfce4-terminal" "$TMP/bin/wmctrl"

PATH="$TMP/bin:$PATH"
TERMINAL_CWD="$TMP/terminal.cwd"
WMCTRL_CALL="$TMP/wmctrl.call"
export PATH TERMINAL_CWD WMCTRL_CALL

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-new-folder"
test -d "$TMP/Desktop/新建文件夹"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-terminal"
grep -qx "$TMP/Desktop" "$TERMINAL_CWD"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-show"
grep -qx -- '-k on' "$WMCTRL_CALL"

# Regression (v1.8.x shipped without xdg-user-dirs): with no xdg-user-dir on
# PATH the helpers must fall back to ~/Desktop instead of dying on the failed
# command substitution. This is the "右键新建文件夹点了没反应" bug.
mv "$TMP/bin/xdg-user-dir" "$TMP/bin/xdg-user-dir.off"
mkdir -p "$TMP/home/Desktop"
HOME="$TMP/home" \
  sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-new-folder"
test -d "$TMP/home/Desktop/新建文件夹"

# A second click must not collide: 新建文件夹 2, 3, ...
HOME="$TMP/home" \
  sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-new-folder"
test -d "$TMP/home/Desktop/新建文件夹 2"

HOME="$TMP/home" \
  sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-terminal"
grep -qx "$TMP/home/Desktop" "$TERMINAL_CWD"
mv "$TMP/bin/xdg-user-dir.off" "$TMP/bin/xdg-user-dir"

echo "desktop menu helper tests passed"
