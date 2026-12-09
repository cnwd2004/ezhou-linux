#!/bin/sh
# Verify the direct Wine runtime used for double-clicked Windows programs.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
BIN="$ROOT/overlay/includes.chroot/usr/local/bin"

fail() {
  echo "not ok - $1" >&2
  exit 1
}

pass() {
  echo "ok - $1"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

HOME_DIR="$TMP/home"
RUNNER="$TMP/runner"
LOG="$TMP/runtime.log"
PREFIX="$TMP/prefix"
mkdir -p "$HOME_DIR" "$RUNNER/bin"

cat > "$RUNNER/bin/wineboot" <<'SH'
#!/bin/sh
mkdir -p "$WINEPREFIX"
: > "$WINEPREFIX/system.reg"
: > "$WINEPREFIX/user.reg"
echo "wineboot dlloverrides=$WINEDLLOVERRIDES" >> "${FAKE_LOG:-/dev/null}"
[ -n "${FAKE_WINEBOOT_DELAY:-}" ] && sleep "$FAKE_WINEBOOT_DELAY"
exit 0
SH

cat > "$RUNNER/bin/wineserver" <<'SH'
#!/bin/sh
echo "wineserver $*" >> "${FAKE_LOG:-/dev/null}"
exit 0
SH

cat > "$RUNNER/bin/wine" <<'SH'
#!/bin/sh
echo "wine dlloverrides=$WINEDLLOVERRIDES $*" >> "${FAKE_LOG:-/dev/null}"
exit 0
SH

chmod +x "$RUNNER"/bin/*

runtime() {
  HOME="$HOME_DIR" \
  XDG_CACHE_HOME="$TMP/cache" \
  EZ_WINEPREFIX="$PREFIX" \
  EZHOU_RUNNER_DIR="$RUNNER" \
  EZHOU_RUNTIME_LOG="$LOG" \
  FAKE_LOG="$LOG" \
  sh "$BIN/ezhou-windows-runtime" "$@"
}

runtime ready && fail "runtime reported ready before init"
pass "runtime not ready before init"

[ "$(runtime prefix)" = "$PREFIX" ] || fail "prefix subcommand path mismatch"
pass "prefix subcommand prints WINEPREFIX"

runtime init >/dev/null 2>&1 || fail "init failed"
[ -f "$PREFIX/system.reg" ] || fail "init did not create system.reg"
[ -f "$PREFIX/user.reg" ] || fail "init did not create user.reg"
runtime ready || fail "runtime not ready after init"
pass "init creates prefix and readiness marker"

grep -q 'wineserver' "$LOG" || fail "persistent wineserver was not started"
pass "init starts a persistent wineserver"

grep -q 'dlloverrides=mscoree,mshtml=' "$LOG" || fail "Wine download dialogs not disabled"
pass "Gecko/Mono download overrides exported"

printf 'x' > "$TMP/MyApp.exe"
runtime run "$TMP/MyApp.exe" || fail "run exe failed"
grep -q "wine dlloverrides=mscoree,mshtml= $TMP/MyApp.exe" "$LOG" || fail "exe not passed to wine"
pass "exe runs through wine"

# The run log must record the detected architecture so a failed 32-bit program
# can be explained instead of just "exited with 1".
dd if=/dev/zero of="$TMP/app32.exe" bs=1 count=256 2>/dev/null
printf 'MZ' | dd of="$TMP/app32.exe" bs=1 seek=0 conv=notrunc 2>/dev/null
printf '\200\000\000\000' | dd of="$TMP/app32.exe" bs=1 seek=60 conv=notrunc 2>/dev/null
printf 'PE\000\000' | dd of="$TMP/app32.exe" bs=1 seek=128 conv=notrunc 2>/dev/null
printf '\114\001' | dd of="$TMP/app32.exe" bs=1 seek=132 conv=notrunc 2>/dev/null
runtime run "$TMP/app32.exe" || fail "run 32-bit exe failed"
grep -q 'arch: 32' "$LOG" || fail "32-bit architecture not logged"
pass "run logs the PE architecture"

printf 'x' > "$TMP/setup.msi"
runtime run "$TMP/setup.msi" || fail "run msi failed"
grep -q "msiexec /i $TMP/setup.msi" "$LOG" || fail "msi not installed via msiexec"
pass "msi dispatched to msiexec /i"

printf 'x' > "$TMP/Shortcut.lnk"
runtime run "$TMP/Shortcut.lnk" || fail "run lnk failed"
grep -q "start /unix $TMP/Shortcut.lnk" "$LOG" || fail "lnk not opened via wine start"
pass "lnk dispatched to wine start"

printf 'x' > "$TMP/run.bat"
runtime run "$TMP/run.bat" || fail "run bat failed"
grep -q "cmd /c $TMP/run.bat" "$LOG" || fail "bat not run via wine cmd"
pass "bat dispatched to wine cmd"

# A second process while init is in flight must wait instead of failing.
rm -rf "$PREFIX" "$TMP/cache"
runtime ready && fail "ready marker survived prefix removal"
(
  FAKE_WINEBOOT_DELAY=2 runtime init >/dev/null 2>&1
) &
init_pid=$!
sleep 0.3
runtime ensure 20 || fail "ensure did not wait for concurrent init"
wait "$init_pid" 2>/dev/null || true
pass "concurrent init is serialised via lock"

# Missing runner: init must fail with a non-zero status.
rm -rf "$PREFIX" "$TMP/cache"
if HOME="$HOME_DIR" XDG_CACHE_HOME="$TMP/cache" EZ_WINEPREFIX="$PREFIX" \
   EZHOU_RUNNER_DIR="$TMP/no-runner" EZHOU_RUNTIME_LOG="$LOG" \
   sh "$BIN/ezhou-windows-runtime" init >/dev/null 2>&1; then
  fail "init succeeded without a runner"
fi
pass "missing runner fails init"

# warm must return immediately and initialise in the background.
rm -rf "$PREFIX" "$TMP/cache"
runtime warm >/dev/null 2>&1 || fail "warm failed"
count=0
while [ "$count" -lt 20 ]; do
  if runtime ready; then
    break
  fi
  sleep 0.5
  count=$((count + 1))
done
runtime ready || fail "warm did not initialise the prefix in background"
pass "warm initialises prefix asynchronously"

echo "windows runtime tests passed"
