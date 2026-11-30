#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SOURCE="$ROOT/branding/source/ezhou-boot-background.png"
PYTHON=${PYTHON:-python3}

for target in \
  "$ROOT/overlay/includes.binary/boot/grub/splash.png" \
  "$ROOT/overlay/includes.chroot/usr/share/backgrounds/ezhou/lightdm-background.png" \
  "$ROOT/overlay/includes.chroot/usr/share/plymouth/themes/ezhou/background.png" \
  "$ROOT/overlay/includes.chroot/usr/share/ezhou/branding/grub-splash.png"; do
  if ! cmp -s "$SOURCE" "$target"; then
    echo "boot background does not match approved artwork: $target" >&2
    exit 1
  fi
done

check_png_size() {
  file=$1
  expected_width=$2
  expected_height=$3
  set -- $("$PYTHON" - "$file" <<'PY'
import struct
import sys

with open(sys.argv[1], "rb") as handle:
    header = handle.read(24)

if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
    raise SystemExit("isolinux splash is not a PNG file")

width, height = struct.unpack(">II", header[16:24])
print(width, height)
PY
  )

  if [ "$#" -ne 2 ] \
    || [ "$1" -ne "$expected_width" ] \
    || [ "$2" -ne "$expected_height" ]; then
    echo "$file must be ${expected_width}x${expected_height}" >&2
    exit 1
  fi
}

check_png_size "$ROOT/overlay/includes.binary/isolinux/splash.png" 640 480
check_png_size "$ROOT/overlay/includes.binary/isolinux/splash800x600.png" 800 600

echo "boot background tests passed"
