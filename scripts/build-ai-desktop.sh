#!/usr/bin/env bash
# Build the native Ezhou AI desktop application and install it into the
# live-build config tree. Run after configure.sh and before lb build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESKTOP="$ROOT/desktop/ezhou-ai"
TARGET="${1:-$ROOT/config/includes.chroot/usr/local/bin/ezhou-ai-desktop}"

if ! command -v cargo >/dev/null 2>&1; then
  echo "ERROR: cargo is required to build the Ezhou AI desktop application." >&2
  echo "Install rustc/cargo and the X11/Wayland/OpenGL development packages." >&2
  exit 1
fi

cd "$DESKTOP"
LOCK=()
if [[ -f Cargo.lock ]]; then
  LOCK=(--locked)
fi
cargo build --release "${LOCK[@]}"
install -Dm755 target/release/ezhou-ai-desktop "$TARGET"
echo "Installed Ezhou AI desktop application: $TARGET"
