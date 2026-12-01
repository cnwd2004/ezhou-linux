#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PYTHON=${PYTHON:-python3}

mkdir -p "$TMP/build/bottles/flatpak-system/refs" "$TMP/build/runner"
mkdir -p "$TMP/source/system/bin" "$TMP/output"
printf 'flatpak' > "$TMP/build/bottles/flatpak-system/refs/stable"
"$PYTHON" - "$TMP/build/runner/soda-11.0-10-x86_64.tar.xz" <<'PY'
import sys

with open(sys.argv[1], "wb") as handle:
    handle.seek(174028776 - 1)
    handle.write(b"\0")
PY
printf '#!/bin/sh\n' > "$TMP/source/system/bin/ezhou-windows-open"

PAYLOAD_COMPRESSOR=--gzip PAYLOAD_EXT=tar.gz \
  sh "$ROOT/branding/windows-compat/build-payload.sh" \
    "$TMP/output" "$TMP/build" "$TMP/source"

payload="$TMP/output/ezhou-windows-compat-1.7.0.tar.gz"
test -s "$payload"
mkdir -p "$TMP/build/expanded"
tar -xzf "$payload" -C "$TMP/build/expanded"
test -f "$TMP/build/expanded/system/bin/ezhou-windows-open"
"$PYTHON" - "$TMP/build/expanded/manifest.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)

assert data["payload"] == "ezhou-windows-compat-1.7.0"
assert data["bottles"] == "67.7"
assert data["runtime"] == "org.gnome.Platform/x86_64/50"
assert data["runner"] == "soda-11.0-10"
assert data["runner_archive_root"] == "soda-11.0-10-x86_64"
assert data["runner_installed_name"] == "soda-11.0-10"
assert len(data["runner_sha256"]) == 64
PY

echo "windows compatibility payload tests passed"
