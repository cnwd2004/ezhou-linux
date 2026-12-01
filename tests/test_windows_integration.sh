#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
PYTHON=${PYTHON:-python3}
export PATH PYTHON

BUILD="$TMP/payload"
INSTALL_ROOT="$TMP/root"
mkdir -p "$BUILD/bottles/flatpak-system/refs"
mkdir -p "$BUILD/runner" "$BUILD/system/usr/local/bin" "$INSTALL_ROOT"
printf 'repo' > "$BUILD/bottles/flatpak-system/refs/stable"
printf '#!/bin/sh\n' > "$BUILD/system/usr/local/bin/ezhou-windows-open"
printf '#!/bin/sh\n' > "$BUILD/system/usr/local/bin/ezhou-windows-init"
printf '#!/bin/sh\n' > "$BUILD/system/usr/local/bin/ezhou-windows-menu"
printf '#!/bin/sh\n' > "$BUILD/system/usr/local/bin/ezhou-windows-run"
printf '#!/bin/sh\n' > "$BUILD/system/usr/local/bin/ezhou-windows-shortcuts"
mkdir -p "$TMP/runner-root/soda-11.0-10-x86_64/bin"
printf 'runner' > "$TMP/runner-root/soda-11.0-10-x86_64/bin/wine"
tar -czf "$BUILD/runner/soda-11.0-10-x86_64.tar.xz" \
  -C "$TMP/runner-root" soda-11.0-10-x86_64

cat > "$BUILD/manifest.json" <<'EOF'
{"payload":"ezhou-windows-compat-1.7.0","runner":"soda-11.0-10"}
EOF
"$PYTHON" - "$BUILD" <<'PY'
import hashlib
import sys
from pathlib import Path

build = Path(sys.argv[1])
lines = []
for path in sorted(p for p in build.rglob("*") if p.is_file()):
    relative = path.relative_to(build)
    if relative.name == "manifest.sha256":
        continue
    lines.append(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {relative.as_posix()}")
(build / "manifest.sha256").write_text("\n".join(lines) + "\n", encoding="utf-8")
PY
tar -czf "$TMP/ezhou-windows-compat-1.7.0.tar.gz" \
  -C "$BUILD" manifest.json manifest.sha256 bottles runner system

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-install-windows-payload" \
  "$INSTALL_ROOT" "$TMP/ezhou-windows-compat-1.7.0.tar.gz"

test -f "$INSTALL_ROOT/var/lib/flatpak/refs/stable"
test -f "$INSTALL_ROOT/etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners/soda-11.0-10/bin/wine"
test -f "$INSTALL_ROOT/usr/local/bin/ezhou-windows-open"
test -x "$INSTALL_ROOT/usr/local/bin/ezhou-windows-init"

echo "windows compatibility integration tests passed"
