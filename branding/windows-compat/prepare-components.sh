#!/bin/sh
# Fetch the Bottles flatpak runtime and the Wine Runner archive.
#
# These two artifacts are ~1.5 GiB and come from the network, so they are
# cached in a shared directory keyed only by components.lock.json. The system
# integration files (overlay/) are NOT part of this cache: they change with
# every branding tweak and would invalidate the whole download.
#
# Usage: prepare-components.sh <work-directory>
set -eu

WORK=${1:?work directory required}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
LOCK=${WCOMPAT_LOCK:-"$ROOT/branding/windows-compat/components.lock.json"}
PYTHON=${PYTHON:-python3}
CACHE=${WCOMPAT_CACHE:-$ROOT/.wcompat-cache}
RUNNER_FILE=soda-11.0-10-x86_64.tar.xz

mkdir -p "$WORK/bottles" "$WORK/runner" "$WORK/system"
mkdir -p "$CACHE/bottles" "$CACHE/runner"

if ! command -v flatpak >/dev/null 2>&1 || ! command -v zstd >/dev/null 2>&1; then
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    flatpak zstd curl
fi

runner_url=$("$PYTHON" - "$LOCK" <<'PY'
import json
import sys

print(json.load(open(sys.argv[1], encoding="utf-8"))["runner"]["url"])
PY
)
runner_size=$("$PYTHON" - "$LOCK" <<'PY'
import json
import sys

print(json.load(open(sys.argv[1], encoding="utf-8"))["runner"]["size"])
PY
)
runner_md5=$("$PYTHON" - "$LOCK" <<'PY'
import json
import sys

print(json.load(open(sys.argv[1], encoding="utf-8"))["runner"]["upstream_checksum"])
PY
)

runner_ok() {
  [ -f "$1" ] || return 1
  [ "$(wc -c < "$1")" -eq "$runner_size" ] || return 1
  printf '%s  %s\n' "$runner_md5" "$1" | md5sum -c - >/dev/null 2>&1
}

# --- Wine Runner -------------------------------------------------------
if runner_ok "$CACHE/runner/$RUNNER_FILE"; then
  echo "Wine Runner: reusing cached copy (MD5 verified)"
  cp -a "$CACHE/runner/$RUNNER_FILE" "$WORK/runner/$RUNNER_FILE"
else
  echo "Wine Runner: downloading ($runner_url)"
  rm -f "$CACHE/runner/$RUNNER_FILE"
  curl --proto '=https' --tlsv1.2 --fail --location \
    --retry 3 --retry-delay 5 --connect-timeout 30 --max-time 1800 \
    --output "$CACHE/runner/$RUNNER_FILE" "$runner_url"
  runner_ok "$CACHE/runner/$RUNNER_FILE" || {
    echo "Wine Runner size/MD5 mismatch after download" >&2
    exit 1
  }
  cp -a "$CACHE/runner/$RUNNER_FILE" "$WORK/runner/$RUNNER_FILE"
fi

# --- Bottles flatpak runtime -------------------------------------------
if [ -d "$CACHE/bottles/flatpak-system" ]; then
  echo "Bottles runtime: reusing cached copy"
  rm -rf "$WORK/bottles/flatpak-system"
  cp -a "$CACHE/bottles/flatpak-system" "$WORK/bottles/flatpak-system"
else
  echo "Bottles runtime: downloading from flathub"
  flatpak remote-add --if-not-exists flathub \
    https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak install --system --noninteractive flathub \
    com.usebottles.bottles/x86_64/stable \
    org.gnome.Platform/x86_64/50
  flatpak list --system --app --columns=application,version 2>/dev/null \
    | grep -q '^com\.usebottles\.bottles[[:space:]]\+67\.11$' || {
      echo "Bottles 67.11 is not available on flathub stable; update components.lock.json or pin a commit." >&2
      exit 1
    }
  rm -rf "$CACHE/bottles/flatpak-system"
  cp -a /var/lib/flatpak "$CACHE/bottles/flatpak-system"
  rm -rf "$WORK/bottles/flatpak-system"
  cp -a "$CACHE/bottles/flatpak-system" "$WORK/bottles/flatpak-system"
fi
