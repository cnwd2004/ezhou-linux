#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

export HOME="$TMP/home"
export TEST_CALL_LOG="$TMP/calls"
export PATH="$ROOT/tests/fixtures/panel-guard-bin:$PATH"
mkdir -p "$HOME"

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-ensure-panel"

expected="$TMP/expected"
printf '%s\n' \
  '--add=whiskermenu' \
  '--add=tasklist' \
  '--add=separator' \
  '--add=systray' \
  '--add=clock' \
  '--add=showdesktop' \
  '--save' > "$expected"

if ! diff -u "$expected" "$TEST_CALL_LOG"; then
  echo "panel guard failed to repair missing plugins" >&2
  exit 1
fi

: > "$TEST_CALL_LOG"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-ensure-panel"

if [ -s "$TEST_CALL_LOG" ]; then
  echo "panel guard added duplicate plugins on a second run" >&2
  cat "$TEST_CALL_LOG" >&2
  exit 1
fi

echo "panel guard tests passed"
