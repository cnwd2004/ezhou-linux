#!/bin/sh
set -eu

OUTPUT=${1:?output directory required}
BUILD=${2:?build directory required}
SOURCE=${3:?source directory required}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
LOCK=${WCOMPAT_LOCK:-"$ROOT/branding/windows-compat/components.lock.json"}
PYTHON=${PYTHON:-python3}
EXT=${PAYLOAD_EXT:-tar.zst}
COMPRESSOR=${PAYLOAD_COMPRESSOR:---zstd}
NAME="ezhou-windows-compat-1.7.0.$EXT"
RUNNER="$BUILD/runner/soda-11.0-10-x86_64.tar.xz"

mkdir -p "$OUTPUT" "$BUILD/system"

[ -d "$BUILD/bottles/flatpak-system" ] || {
  echo "Flatpak system tree is missing" >&2
  exit 1
}
[ -f "$RUNNER" ] || {
  echo "Soda Runner is missing" >&2
  exit 1
}
[ "$(wc -c < "$RUNNER")" -eq 174028776 ] || {
  echo "Soda Runner size mismatch" >&2
  exit 1
}

rm -rf "$BUILD/system"
cp -a "$SOURCE/system" "$BUILD/system"

"$PYTHON" - "$LOCK" "$BUILD" <<'PY'
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

lock = json.load(open(sys.argv[1], encoding="utf-8"))
build = Path(sys.argv[2])
runner = build / "runner" / lock["runner"]["file"]

assert lock["bottles"]["version"] == "67.11"
assert lock["runtime"]["ref"] == "org.gnome.Platform/x86_64/50"
assert lock["runner"]["name"] == "soda-11.0-10"
assert runner.stat().st_size == lock["runner"]["size"]

runner_hash = hashlib.sha256(runner.read_bytes()).hexdigest()
assert runner_hash == lock["runner"]["upstream_sha256"], (
    "Wine Runner SHA-256 does not match the independent upstream lock"
)
manifest = {
    "payload": "ezhou-windows-compat-1.7.0",
    "bottles": lock["bottles"]["version"],
    "runtime": lock["runtime"]["ref"],
    "runner": lock["runner"]["name"],
    "runner_archive_root": lock["runner"]["archive_root"],
    "runner_installed_name": lock["runner"]["installed_name"],
    "runner_upstream_sha256": lock["runner"]["upstream_sha256"],
    "runner_sha256": runner_hash,
    "generated_at": datetime.now(timezone.utc).isoformat(),
}
(build / "manifest.json").write_text(
    json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)

checksums = []
for path in sorted(p for p in build.rglob("*") if p.is_file()):
    relative = path.relative_to(build)
    if relative.name in {"manifest.json", "manifest.sha256"}:
        continue
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    checksums.append(f"{digest}  {relative.as_posix()}")
(build / "manifest.sha256").write_text(
    "\n".join(checksums) + "\n",
    encoding="utf-8",
)
PY

if tar --help 2>/dev/null | grep -q -- '--sort=name'; then
  tar "$COMPRESSOR" --sort=name --owner=0 --group=0 --numeric-owner \
    -C "$BUILD" -cf "$OUTPUT/$NAME" \
    manifest.json manifest.sha256 bottles runner system
else
  tar "$COMPRESSOR" -C "$BUILD" -cf "$OUTPUT/$NAME" \
    manifest.json manifest.sha256 bottles runner system
fi
