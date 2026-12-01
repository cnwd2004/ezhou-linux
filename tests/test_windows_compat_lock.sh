#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/branding/windows-compat/components.lock.json"
PYTHON=${PYTHON:-python3}

"$PYTHON" - "$LOCK" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)

assert data["bottles"]["version"] == "67.7"
assert data["runtime"]["ref"] == "org.gnome.Platform/x86_64/50"
assert data["runner"]["name"] == "soda-11.0-10"
assert data["runner"]["file"] == "soda-11.0-10-x86_64.tar.xz"
assert data["runner"]["archive_root"] == "soda-11.0-10-x86_64"
assert data["runner"]["installed_name"] == "soda-11.0-10"
assert data["runner"]["size"] == 174028776
assert data["runner"]["upstream_checksum"] == "26dd7c203b6722c9702c8b661f27e888"
assert data["runner"]["url"].endswith(
    "/soda-11.0-10/soda-11.0-10-x86_64.tar.xz"
)
PY

echo "windows compatibility lock tests passed"
