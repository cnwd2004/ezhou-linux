#!/bin/sh
# Locate a file inside an ISO and print a path that xorriso -extract accepts.
#
# xorriso exposes two path namespaces and -extract only accepts the
# ISO9660 one:
#
#   xorriso -indev X.iso -find -type f
#       -> ISO9660 names: /LIVE/FILESYSTEM.SQUASHFS;1
#          (upper case, ";1" version suffix)
#   xorriso -indev X.iso -find / -type f -exec echo --
#       -> RockRidge names: /live/filesystem.squashfs
#          (lower case, no suffix, printed inside single quotes)
#
# Feeding a RockRidge path to -extract fails with exit code 5 ("no such
# file"), so the ISO9660 form has to be preferred. The RockRidge listing
# is still useful as a fallback for images whose ISO9660 names are
# mangled, and the two are told apart by their shape.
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

# Pick the line that mentions the wanted file, preferring an ISO9660 path
# (contains ";1" or is upper case) over a RockRidge one.
pick() {
  grep -iF -m5 -- "$NAME" | strip_quotes | awk '
    {
      path = $0
      lower = tolower(path)
      iso9660 = (path ~ /;1$/ || path ~ /^[A-Z0-9_\/.-]+$/)
      if (iso9660) { print path; exit }
      if (!first) { first = path }
    }
    END { if (!iso9660 && first) print first }
  '
}

# Preferred: the plain listing, which yields extractable ISO9660 paths.
path=$(xorriso -indev "$ISO" -find -type f 2>/dev/null | pick || true)

# Fallback: the RockRidge listing. Needed when the plain listing is
# unavailable, though its paths cannot be extracted directly.
if [ -z "$path" ]; then
  path=$(xorriso -indev "$ISO" -find / -type f -exec echo -- 2>/dev/null | pick || true)
fi

[ -n "$path" ] || exit 1
printf '%s\n' "$path"
