#!/bin/sh
set -eu

ISO=${1:?ISO path required}
NAME=${2:?file name required}

if ! command -v xorriso >/dev/null 2>&1; then
  echo "缺少 ISO 校验工具: xorriso" >&2
  exit 127
fi

for path in $(xorriso -indev "$ISO" -find / -type f -exec echo --); do
  case "$path" in
    */"$NAME")
      printf '%s\n' "$path"
      exit 0
      ;;
  esac
done

exit 1
