#!/bin/sh
# Guards the windows-compat download cache.
#
# prepare-components.sh now separates the ~1.5 GiB network download (Bottles
# flatpak runtime + Wine Runner) from the overlay-derived system files. The
# download must be cached under .wcompat-cache and reused on later runs,
# keyed only by components.lock.json, so a branding change never forces a
# re-download.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SCRIPT="$ROOT/branding/windows-compat/prepare-components.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# --- 1. The script must honour WCOMPAT_CACHE -----------------------------
grep -q 'WCOMPAT_CACHE' "$SCRIPT" ||
  fail "prepare-components.sh does not honour WCOMPAT_CACHE"

# --- 2. The cache path must be independent of overlay/ ------------------
# The whole point of the cache is that overlay/ changes (branding tweaks)
# do not invalidate it. Assert the script never derives cache paths from
# the overlay tree.
if grep -n 'CACHE=.*overlay' "$SCRIPT" | grep -q .; then
  fail "cache path is derived from overlay/ and would be invalidated on every branding change"
fi

# --- 3. Cached artifacts must be reused instead of re-downloaded ---------
# Drive the script against a seeded cache and assert that neither flatpak nor
# curl is invoked.
mkdir -p "$TMP/bin" "$TMP/cache/runner" "$TMP/cache/bottles/flatpak-system"
mkdir -p "$TMP/work"

# A runner file of the exact size the lock file declares, so the size guard
# in the script passes and the cache is considered valid.
run_size=$(python3 -c "
import json,sys
print(json.load(open(sys.argv[1],encoding='utf-8'))['runner']['size'])
" "$ROOT/branding/windows-compat/components.lock.json")
dd if=/dev/zero of="$TMP/cache/runner/soda-11.0-10-x86_64.tar.xz" bs=1 count=0 2>/dev/null
truncate -s "$run_size" "$TMP/cache/runner/soda-11.0-10-x86_64.tar.xz"

# Mock every network tool: any invocation is a failure.
cat > "$TMP/bin/curl" <<'EOF'
#!/bin/sh
echo "curl was invoked - cache was not reused" >&2
exit 97
EOF
cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
echo "flatpak was invoked - cache was not reused" >&2
exit 98
EOF
cat > "$TMP/bin/apt-get" <<'EOF'
#!/bin/sh
echo "apt-get was invoked" >&2
exit 99
EOF
chmod +x "$TMP/bin/curl" "$TMP/bin/flatpak" "$TMP/bin/apt-get"

# The script checks for flatpak/zstd before touching the cache; provide
# stand-ins so the dependency branch is skipped.
for tool in zstd stdbuf; do
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/$tool"
  chmod +x "$TMP/bin/$tool"
done

PATH="$TMP/bin:$PATH"
export PATH
WCOMPAT_CACHE="$TMP/cache"
export WCOMPAT_CACHE

if ! sh "$SCRIPT" "$TMP/work" >"$TMP/out.log" 2>&1; then
  cat "$TMP/out.log" >&2
  fail "prepare-components.sh failed with a seeded cache"
fi

grep -q "reusing cached copy" "$TMP/out.log" ||
  fail "script did not report reusing the cached copy"

[ -f "$TMP/work/runner/soda-11.0-10-x86_64.tar.xz" ] ||
  fail "cached runner was not copied into the work directory"

[ -d "$TMP/work/bottles/flatpak-system" ] ||
  fail "cached flatpak tree was not copied into the work directory"

# --- 4. The workflow must cache the download directory ------------------
WF="$ROOT/.github/workflows/build-iso.yml"
grep -q 'path: .wcompat-cache' "$WF" ||
  fail "workflow does not cache .wcompat-cache"

grep -q "components.lock.json" "$WF" ||
  fail "workflow cache key does not reference components.lock.json"

# The cache key must NOT include overlay/**, otherwise every branding tweak
# throws away 1.5 GiB of downloads.
if grep 'key: ezhou-wcompat-' "$WF" | grep -q 'overlay'; then
  fail "workflow cache key includes overlay/ and would be invalidated on every branding change"
fi

echo "windows-compat cache tests passed"
