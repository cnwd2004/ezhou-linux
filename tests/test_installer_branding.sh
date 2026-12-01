#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

ROOT="$TMP/root"
SOURCE="$REPO_ROOT/overlay/includes.chroot/usr/local/share/ezhou"
PATH="$REPO_ROOT/tests/fixtures/core-bin:$PATH"
export PATH
mkdir -p \
  "$ROOT/etc/xdg/autostart" \
  "$ROOT/etc/skel/Desktop" \
  "$ROOT/etc/calamares/branding/debian" \
  "$ROOT/usr/share/applications"
printf '[Desktop Entry]\nName=Install Debian\n' \
  > "$ROOT/usr/share/applications/install-debian.desktop"
touch "$ROOT/etc/xdg/autostart/calamares-desktop-icon.desktop"

sh "$REPO_ROOT/overlay/includes.chroot/usr/local/bin/ezhou-apply-installer-branding" \
  "$ROOT" "$SOURCE"

grep -q '^Name=安装到硬盘$' \
  "$ROOT/usr/share/applications/install-debian.desktop"
grep -q '^Exec=/usr/local/bin/ezhou-installer$' \
  "$ROOT/usr/share/applications/install-debian.desktop"
grep -q '^Name=安装到硬盘$' \
  "$ROOT/etc/skel/Desktop/install-ezhou.desktop"
test -f "$ROOT/etc/skel/Desktop/install-ezhou.desktop"
test -s "$ROOT/usr/share/pixmaps/ezhou-installer.png"
test ! -e "$ROOT/etc/xdg/autostart/calamares-desktop-icon.desktop"
grep -q '^    productName:         鄂州品牌网 Linux$' \
  "$ROOT/etc/calamares/branding/debian/branding.desc"
component_name=$(awk '$1 == "componentName:" {print $2; exit}' \
  "$ROOT/etc/calamares/branding/debian/branding.desc")
test "$component_name" = "debian"
grep -q '欢迎使用鄂州品牌网 Linux' \
  "$ROOT/etc/calamares/branding/debian/show.qml"
if grep -RqiE \
  'Install Debian|Welcome to Debian|(^|[[:space:]])productName:[[:space:]]+Debian|(^|[[:space:]])shortProductName:[[:space:]]+Debian' \
  "$ROOT/etc/skel/Desktop" "$ROOT/etc/calamares/branding/debian"; then
  echo "Debian branding remains in installer assets" >&2
  exit 1
fi

echo "installer branding tests passed"
