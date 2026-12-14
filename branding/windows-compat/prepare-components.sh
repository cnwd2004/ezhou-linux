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
runner_sha256=$("$PYTHON" - "$LOCK" <<'PY'
import json
import sys

print(json.load(open(sys.argv[1], encoding="utf-8"))["runner"]["upstream_sha256"])
PY
)

runner_ok() {
  [ -f "$1" ] || return 1
  [ "$(wc -c < "$1")" -eq "$runner_size" ] || return 1
  printf '%s  %s\n' "$runner_sha256" "$1" | sha256sum -c - >/dev/null 2>&1
}

# --- Wine Runner -------------------------------------------------------
if runner_ok "$CACHE/runner/$RUNNER_FILE"; then
  echo "Wine Runner: reusing cached copy (SHA-256 verified)"
  cp -a "$CACHE/runner/$RUNNER_FILE" "$WORK/runner/$RUNNER_FILE"
else
  echo "Wine Runner: downloading ($runner_url)"
  rm -f "$CACHE/runner/$RUNNER_FILE"
  curl --proto '=https' --tlsv1.2 --fail --location \
    --retry 3 --retry-delay 5 --connect-timeout 30 --max-time 1800 \
    --output "$CACHE/runner/$RUNNER_FILE" "$runner_url"
  runner_ok "$CACHE/runner/$RUNNER_FILE" || {
    echo "Wine Runner size/SHA-256 mismatch after download" >&2
    exit 1
  }
  cp -a "$CACHE/runner/$RUNNER_FILE" "$WORK/runner/$RUNNER_FILE"
fi

# --- Bottles flatpak runtime -------------------------------------------
# Use a dedicated system installation instead of copying the host's complete
# /var/lib/flatpak tree, which could include unrelated applications.
lock_sha256=$(sha256sum "$LOCK" | cut -d' ' -f1)
flatpak_stamp="$CACHE/bottles/lock.sha256"
if [ -d "$CACHE/bottles/flatpak-system" ] \
  && [ -f "$flatpak_stamp" ] \
  && [ "$(cat "$flatpak_stamp")" = "$lock_sha256" ]; then
  echo "Bottles runtime: reusing cached copy"
  rm -rf "$WORK/bottles/flatpak-system"
  cp -a "$CACHE/bottles/flatpak-system" "$WORK/bottles/flatpak-system"
else
  echo "Bottles runtime: downloading from flathub"
  rm -rf "$CACHE/bottles/flatpak-system"
  mkdir -p "$CACHE/bottles/flatpak-system"
  FLATPAK_SYSTEM_DIR="$CACHE/bottles/flatpak-system" \
    flatpak remote-add --if-not-exists flathub \
    https://dl.flathub.org/repo/flathub.flatpakrepo
  FLATPAK_SYSTEM_DIR="$CACHE/bottles/flatpak-system" \
    flatpak install --system --noninteractive flathub \
      com.usebottles.bottles/x86_64/stable \
      org.gnome.Platform/x86_64/50
  FLATPAK_SYSTEM_DIR="$CACHE/bottles/flatpak-system" \
    flatpak list --system --app --columns=application,version 2>/dev/null \
    | grep -q '^com\.usebottles\.bottles[[:space:]]\+67\.11$' || {
      echo "Bottles 67.11 is not available on flathub stable; update components.lock.json or pin a commit." >&2
      exit 1
    }
  printf '%s\n' "$lock_sha256" > "$flatpak_stamp"
  rm -rf "$WORK/bottles/flatpak-system"
  cp -a "$CACHE/bottles/flatpak-system" "$WORK/bottles/flatpak-system"
fi
