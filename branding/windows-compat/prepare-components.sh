#!/bin/sh
set -eu

WORK=${1:?work directory required}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
LOCK="$ROOT/branding/windows-compat/components.lock.json"
PYTHON=${PYTHON:-python3}

mkdir -p "$WORK/bottles" "$WORK/runner" "$WORK/system"

if ! command -v flatpak >/dev/null 2>&1 || ! command -v zstd >/dev/null 2>&1; then
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    flatpak zstd curl
fi

flatpak remote-add --if-not-exists flathub \
  https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install --system --noninteractive flathub \
  com.usebottles.bottles/x86_64/stable \
  org.gnome.Platform/x86_64/50
cp -a /var/lib/flatpak "$WORK/bottles/flatpak-system"

runner_url=$("$PYTHON" - "$LOCK" <<'PY'
import json
import sys

print(json.load(open(sys.argv[1], encoding="utf-8"))["runner"]["url"])
PY
)

curl --proto '=https' --tlsv1.2 --fail --location \
  --output "$WORK/runner/soda-11.0-10-x86_64.tar.xz" "$runner_url"
