#!/bin/sh
# Locate a file inside an ISO and print a path that xorriso -extract accepts.
#
# xorriso exposes two path namespaces:
#
#   xorriso -indev X.iso -find -type f
#       -> ISO9660 names: /LIVE/FILESYSTEM.SQUASHFS;1
#   xorriso -indev X.iso -find / -type f -exec echo --
#       -> RockRidge names: '/live/filesystem.squashfs' (quoted)
#
# Which one appears depends on how the image was built. live-build's
# iso-hybrid images carry RockRidge names, so the plain listing can come
# back empty while the RockRidge listing has the file.
#
# Extraction is the harder half: "-extract" needs -osirrox on, and the
# path must be spelled the way xorriso addresses the file. Rather than
# guess, the caller extracts the /live directory and looks for the file
# inside it; that works regardless of which namespace the image uses.
#
# This script therefore only has to answer "which path should we try",
# and it returns the RockRidge path first because that is what the
# current images use.
set -eu

ISO=${1:?ISO path required}
NAME=${2:?file name required}

if ! command -v xorriso >/dev/null 2>&1; then
  echo "缺少 ISO 校验工具: xorriso" >&2
  exit 127
fi

# Strip the quoting that "-exec echo --" adds around every path.
strip_quotes() {
  tr -d '\r' | sed -E "s/^[[:space:]]+//; s/^'//; s/'$//"
}

# Prefer an ISO9660 path (upper case or ";1" suffix) when one exists,
# because -extract addresses those directly. Otherwise fall back to the
# RockRidge path.
pick() {
  grep -iF -m5 -- "$NAME" | strip_quotes | awk '
    {
      path = $0
      iso9660 = (path ~ /;1$/ || path ~ /^[A-Z0-9_\/.-]+$/)
      if (iso9660) { print path; exit }
      if (!first) { first = path }
    }
    END { if (!iso9660 && first) print first }
  '
}

path=$(xorriso -indev "$ISO" -find / -type f -exec echo -- 2>/dev/null | pick || true)
if [ -z "$path" ]; then
  path=$(xorriso -indev "$ISO" -find -type f 2>/dev/null | pick || true)
fi

[ -n "$path" ] || exit 1
printf '%s\n' "$path"
