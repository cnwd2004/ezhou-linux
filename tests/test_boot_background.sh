#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SOURCE="$ROOT/branding/source/ezhou-boot-background.png"

for target in \
  "$ROOT/overlay/includes.binary/isolinux/splash.png" \
  "$ROOT/overlay/includes.binary/boot/grub/splash.png" \
  "$ROOT/overlay/includes.chroot/usr/share/backgrounds/ezhou/lightdm-background.png" \
  "$ROOT/overlay/includes.chroot/usr/share/plymouth/themes/ezhou/background.png" \
  "$ROOT/overlay/includes.chroot/usr/share/ezhou/branding/grub-splash.png"; do
  if ! cmp -s "$SOURCE" "$target"; then
    echo "boot background does not match approved artwork: $target" >&2
    exit 1
  fi
done

echo "boot background tests passed"
