#!/usr/bin/env bash
# Verify that the built ISO is a KDE Plasma system with the Ezhou branding.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ISO="$(ls -t output/*.iso 2>/dev/null | head -n 1 || true)"
if [ -z "$ISO" ] || [ ! -f "$ISO" ]; then
  echo "No ISO under output/; run build.sh first." >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SQUASHFS=""
mkdir -p "$TMP/live"
if xorriso -osirrox on -indev "$ISO" -extract /live "$TMP/live" >/dev/null 2>&1; then
  SQUASHFS="$(find "$TMP/live" -type f -name filesystem.squashfs | head -n 1)"
fi
if [ -z "$SQUASHFS" ] || [ ! -f "$SQUASHFS" ]; then
  echo "filesystem.squashfs not found inside $ISO" >&2
  exit 1
fi

unsquashfs -l "$SQUASHFS" > "$TMP/fs.list" 2>/dev/null || true
if [ ! -s "$TMP/fs.list" ]; then
  echo "could not list $SQUASHFS" >&2
  exit 1
fi

echo "--- critical files ---"
required=(
  usr/bin/plasmashell
  usr/bin/sddm
  usr/bin/dolphin
  usr/bin/konsole
  usr/bin/plasma-discover
  usr/bin/calamares
  etc/sddm.conf.d/10-ezhou.conf
  usr/share/sddm/themes/ezhou/theme.conf
  usr/share/backgrounds/ezhou/login-background.png
  usr/share/backgrounds/ezhou/wallpaper.png
  etc/skel/.config/kdeglobals
  etc/skel/.config/kwinrc
  etc/skel/.config/plasmarc
  etc/skel/Desktop/ezhou-app-center.desktop
  etc/skel/Desktop/ezhou-about.desktop
  etc/skel/Desktop/install-ezhou.desktop
  etc/skel/Desktop/ezhou-browser.desktop
  usr/share/applications/ezhou-about.desktop
  usr/share/applications/ezhou-app-center.desktop
  etc/default/locale
  etc/environment
  usr/bin/fcitx5
  usr/bin/xdg-user-dir
  usr/sbin/mkfs.fat
  usr/lib/chromium/locales/zh-CN.pak
  etc/calamares/settings.conf
  etc/calamares/modules/shellprocess.conf
  etc/calamares/branding/debian/stylesheet.qss
  usr/share/plymouth/themes/ezhou/ezhou.script
  usr/share/plymouth/themes/ezhou/background.png
  usr/share/plymouth/themes/ezhou/dot.png
  usr/bin/zenity
  usr/bin/unsquashfs
)
fail=0
for p in "${required[@]}"; do
  if grep -q "squashfs-root/$p\$" "$TMP/fs.list"; then
    echo "  OK: $p"
  else
    echo "  FAIL: missing $p" >&2
    fail=1
  fi
done

echo "--- no XFCE remnants ---"
# Ignore Discover's appstream icon cache and Breeze's icon names for optional
# XFCE apps: those are just catalog artwork, not a running XFCE desktop.
xfce_hits="$(grep -Ei 'squashfs-root/.*(xfce|xfdesktop|xfwm4|thunar|whisker|lightdm|picom)' "$TMP/fs.list" \
  | grep -vE '/(var/lib/swcatalog|usr/share/icons/breeze(-dark)?)/' || true)"
if [ -n "$xfce_hits" ]; then
  echo "  FAIL: XFCE/LightDM/picom files are still in the image" >&2
  printf '%s\n' "$xfce_hits" | head -20 >&2
  fail=1
else
  echo "  OK: no XFCE/LightDM/picom runtime files"
fi
if grep -q 'squashfs-root/usr/bin/gnome-shell$' "$TMP/fs.list"; then
  echo "  FAIL: GNOME Shell is still installed" >&2
  fail=1
else
  echo "  OK: GNOME Shell not installed"
fi
if grep -qE 'squashfs-root/.*(Windows-7|win7-icons|aerobird|selawik)' "$TMP/fs.list"; then
  echo "  FAIL: legacy Windows 7 assets found" >&2
  fail=1
else
  echo "  OK: no legacy Windows 7 assets"
fi

echo "--- runtime helpers ---"
mkdir -p "$TMP/root"
unsquashfs -f -d "$TMP/root" "$SQUASHFS" \
  usr/local/bin/ezhou-about \
  usr/local/bin/ezhou-kde-defaults \
  usr/local/bin/ezhou-desktop-terminal \
  etc/skel/.config/kdeglobals \
  etc/skel/.config/kwinrc \
  etc/default/locale \
  etc/environment \
  etc/sddm.conf.d/10-ezhou.conf \
  usr/share/applications/ezhou-about.desktop \
  usr/share/applications/ezhou-app-center.desktop \
  usr/share/backgrounds/ezhou/login-background.png \
  usr/share/backgrounds/ezhou/wallpaper.png 2>/dev/null || true

for f in usr/local/bin/ezhou-about usr/local/bin/ezhou-kde-defaults; do
  if [ -x "$TMP/root/$f" ]; then
    echo "  OK: $f executable"
  else
    echo "  FAIL: $f missing or not executable" >&2
    fail=1
  fi
done
if grep -q 'exec konsole' "$TMP/root/usr/local/bin/ezhou-desktop-terminal" 2>/dev/null; then
  echo "  OK: desktop terminal uses Konsole"
else
  echo "  FAIL: desktop terminal is not using Konsole" >&2
  fail=1
fi
if grep -q '^Exec=plasma-discover' "$TMP/root/usr/share/applications/ezhou-app-center.desktop" 2>/dev/null; then
  echo "  OK: App Center uses Plasma Discover"
else
  echo "  FAIL: App Center does not use plasma-discover" >&2
  fail=1
fi
if grep -q '^LANG=zh_CN.UTF-8' "$TMP/root/etc/default/locale" 2>/dev/null \
  && grep -q '^GTK_IM_MODULE=fcitx' "$TMP/root/etc/environment" 2>/dev/null \
  && grep -q 'squashfs-root/usr/lib/locale/zh_CN.utf8' "$TMP/fs.list"; then
  echo "  OK: Chinese locale and fcitx5 environment"
else
  echo "  FAIL: Chinese locale / fcitx5 environment missing" >&2
  fail=1
fi
if grep -q '^\[Theme\]' "$TMP/root/etc/sddm.conf.d/10-ezhou.conf" 2>/dev/null \
  && grep -q '^Current=ezhou' "$TMP/root/etc/sddm.conf.d/10-ezhou.conf" 2>/dev/null; then
  echo "  OK: SDDM branded theme configured"
else
  echo "  FAIL: SDDM theme configuration missing" >&2
  fail=1
fi

echo "--- Windows compatibility (optional) ---"
if grep -q 'squashfs-root/etc/ezhou/windows-compat-enabled$' "$TMP/fs.list"; then
  if grep -q 'squashfs-root/var/lib/flatpak/app/com.usebottles.bottles' "$TMP/fs.list" \
    && grep -q 'squashfs-root/etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners/soda-11.0-10/bin/wine' "$TMP/fs.list"; then
    echo "  OK: full build includes Bottles + Wine Runner"
  else
    echo "  FAIL: full build is missing Bottles/Runner" >&2
    fail=1
  fi
else
  echo "  OK: Lite build (Bottles installable from App Center)"
fi

echo "--- boot branding ---"
ISO_CFG=""
for candidate in binary/isolinux/isolinux.cfg binary/ISOLINUX/ISOLINUX.CFG; do
  if [ -f "$candidate" ]; then ISO_CFG="$candidate"; break; fi
done
if [ -z "$ISO_CFG" ]; then
  mkdir -p "$TMP/boot"
  for p in /isolinux /ISOLINUX; do
    if xorriso -osirrox on -indev "$ISO" -extract "$p" "$TMP/boot" >/dev/null 2>&1; then
      ISO_CFG="$(find "$TMP/boot" -type f -name 'isolinux.cfg' | head -n 1)"
      [ -n "$ISO_CFG" ] && break
    fi
  done
fi
if [ -n "$ISO_CFG" ] && [ -f "$ISO_CFG" ]; then
  if grep -q '^menu hidden' "$ISO_CFG" && grep -q '^timeout' "$ISO_CFG"; then
    echo "  OK: BIOS menu hidden with timeout"
  else
    echo "  FAIL: BIOS menu is not hidden/timed" >&2
    fail=1
  fi
else
  echo "  WARN: no isolinux.cfg (UEFI-only image?)"
fi
GRUB_CFG=""
for candidate in binary/boot/grub/grub.cfg binary/boot/grub/grub-efi.cfg; do
  if [ -f "$candidate" ]; then GRUB_CFG="$candidate"; break; fi
done
if [ -z "$GRUB_CFG" ]; then
  mkdir -p "$TMP/grubdir"
  if xorriso -osirrox on -indev "$ISO" -extract /boot/grub "$TMP/grubdir" >/dev/null 2>&1; then
    GRUB_CFG="$(find "$TMP/grubdir" -type f -name 'grub.cfg' | head -n 1)"
  fi
fi
if [ -n "$GRUB_CFG" ] && [ -f "$GRUB_CFG" ]; then
  if grep -q 'timeout_style=hidden' "$GRUB_CFG" \
    && grep -q 'quiet splash' "$GRUB_CFG"; then
    echo "  OK: GRUB hidden and quiet splash in kernel lines"
  else
    echo "  FAIL: GRUB boot menu/quiet-splash configuration incomplete" >&2
    fail=1
  fi
else
  echo "  WARN: no GRUB config found"
fi

if [ "$fail" -ne 0 ]; then
  echo "KDE ISO verification failed." >&2
  exit 1
fi
echo "KDE ISO verification passed."
