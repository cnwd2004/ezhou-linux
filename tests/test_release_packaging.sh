#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
PYTHON=${PYTHON:-python3}
export PATH PYTHON
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/output"

mkdir -p "$TMP/bin"
cat > "$TMP/bin/sha256sum" <<'EOF'
#!/bin/sh
"$PYTHON" - "$@" <<'PY'
import hashlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
print(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path}")
PY
EOF
chmod +x "$TMP/bin/sha256sum"
PATH="$TMP/bin:$PATH"
export PATH

ISO="$TMP/output/ezhou-linux-amd64-1.7.8-20261130.iso"
"$PYTHON" - "$ISO" <<'PY'
import sys

with open(sys.argv[1], "wb") as handle:
    handle.write(b"\0" * (2 * 1048576))
    handle.write(b"release-tail")
PY

if command -v bash >/dev/null 2>&1; then
  RELEASE_SHELL=bash
else
  RELEASE_SHELL=sh
fi
EZHOU_VERSION=1.7.8 EZHOU_RELEASE_PART_SIZE=1048576 \
  "$RELEASE_SHELL" "$ROOT/release.sh" "$ISO"

test "$(find "$TMP/output" -name '*.part[0-9][0-9]' | wc -l)" -eq 3
test -x "$TMP/output/join-iso-linux.sh"
test -s "$TMP/output/PARTS-SHA256SUMS"
grep -q 'Release gate:' "$TMP/output/RELEASE.txt"
"$PYTHON" - "$TMP/output/join-iso.ps1" <<'PY'
import sys

raw = open(sys.argv[1], "rb").read()
assert raw.startswith(b"\xef\xbb\xbf"), "join-iso.ps1 must start with a UTF-8 BOM"
text = raw[3:].decode("utf-8")
assert "SHA-256 校验失败，请重新下载 ISO 分卷。" in text
PY

mkdir "$TMP/join"
cp "$TMP/output"/*.part[0-9][0-9] "$TMP/join/"
cp "$TMP/output/join-iso-linux.sh" "$TMP/join/"
sh "$TMP/join/join-iso-linux.sh" "$TMP/joined.iso"
cmp "$ISO" "$TMP/joined.iso"

"$PYTHON" - "$ISO" "$TMP/joined.iso" <<'PY'
import hashlib
import sys

def digest(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()

assert digest(sys.argv[1]) == digest(sys.argv[2])
PY

echo "release packaging tests passed"
