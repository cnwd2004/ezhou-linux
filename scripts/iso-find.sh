#!/bin/sh
set -eu

ISO=${1:?ISO path required}
NAME=${2:?file name required}

for path in $(xorriso -indev "$ISO" -find / -type f); do
  case "$path" in
    */"$NAME")
      printf '%s\n' "$path"
      exit 0
      ;;
  esac
done

exit 1
