#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

mkdir -p "$TMP/bin"
cat > "$TMP/bin/xfconf-query" <<'SCRIPT'
#!/bin/sh

channel=
property=
list=false

while [ "$#" -gt 0 ]; do
  case "$1" in
    -c)
      channel=$2
      shift 2
      ;;
    -p)
      property=$2
      shift 2
      ;;
    -l)
      list=true
      shift
      ;;
    *)
      shift
      ;;
  esac
done

[ "$channel" = "xfce4-panel" ] || exit 1

if [ "$list" = true ]; then
  index=1
  for plugin in ${TEST_EXISTING_PLUGINS:-}; do
    printf '/plugins/plugin-%s\n' "$index"
    index=$((index + 1))
  done
  exit 0
fi

case "$property" in
  /panels)
    echo 1
    ;;
  /plugins/plugin-*)
    wanted=${property#/plugins/plugin-}
    index=1
    for plugin in ${TEST_EXISTING_PLUGINS:-}; do
      if [ "$index" -eq "$wanted" ]; then
        echo "$plugin"
        exit 0
      fi
      index=$((index + 1))
    done
    exit 1
    ;;
  *)
    exit 1
    ;;
esac
SCRIPT
if command -v chmod >/dev/null 2>&1; then
  chmod +x "$TMP/bin/xfconf-query"
fi

export HOME="$TMP/home"
export TEST_CALL_LOG="$TMP/calls"
export TEST_EXISTING_PLUGINS='tasklist separator systray clock showdesktop'
export PATH="$TMP/bin:$ROOT/tests/fixtures/panel-guard-bin:$PATH"
mkdir -p "$HOME"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-ensure-panel"

expected="$TMP/expected"
printf '%s\n' \
  '--add=whiskermenu' \
  '--save' > "$expected"

if ! diff -u "$expected" "$TEST_CALL_LOG"; then
  echo "panel guard failed to restore only the missing start menu plugin" >&2
  exit 1
fi

: > "$TEST_CALL_LOG"
export TEST_EXISTING_PLUGINS='whiskermenu tasklist separator systray clock showdesktop'
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-ensure-panel"

if [ -s "$TEST_CALL_LOG" ]; then
  echo "panel guard modified an already-complete panel" >&2
  cat "$TEST_CALL_LOG" >&2
  exit 1
fi

echo "panel guard preserves an existing start menu"
