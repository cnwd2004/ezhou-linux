#!/bin/sh
# Windows 运行环境自动初始化回归测试。
# 覆盖：Runner 从镜像模板恢复、Bottle 首次自动创建、重复运行不重复创建、
#       以及 Runner 缺失时明确报错（而不是静默进入 Bottles 向导）。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH
EZHOU_NO_WARMUP=1
export EZHOU_NO_WARMUP

INIT="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-init"
mkdir -p "$TMP/bin" "$TMP/home" "$TMP/skel/runners/soda-11.0-10/bin" \
  "$TMP/data/bottles"
printf 'wine' > "$TMP/skel/runners/soda-11.0-10/bin/wine"

cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_FLATPAK_LOG"
case "$*" in
  *" new "*)
    mkdir -p "$BOTTLES_ROOT/Windows 应用"
    printf 'runner: soda-11.0-10\n' > "$BOTTLES_ROOT/Windows 应用/bottle.yml"
    ;;
esac
EOF
chmod +x "$TMP/bin/flatpak"

PATH="$TMP/bin:$PATH"
HOME="$TMP/home"
BOTTLES_DATA="$TMP/data"
BOTTLES_ROOT="$TMP/data/bottles/bottles"
EZHOU_SKEL_RUNNERS="$TMP/skel/runners"
FAKE_FLATPAK_LOG="$TMP/flatpak-calls"
export PATH HOME BOTTLES_DATA BOTTLES_ROOT EZHOU_SKEL_RUNNERS FAKE_FLATPAK_LOG

# 0) Regression: Bottles sanitizes spaces to hyphens when it creates a bottle
#    directory ("Windows 应用" -> "Windows-应用") while keeping Name="Windows 应用".
#    The init script must locate the bottle by name field, not by folder name.
mkdir -p "$BOTTLES_ROOT/Windows-应用"
printf 'Name: Windows 应用\nRunner: soda-11.0-10\n' > "$BOTTLES_ROOT/Windows-应用/bottle.yml"
NAME=$(sh "$INIT")
test "$NAME" = "Windows 应用"
rm -rf "$BOTTLES_ROOT/Windows-应用"
: > "$FAKE_FLATPAK_LOG"

# 1) Runner absent from the user's home: restored from the image template.
NAME=$(sh "$INIT")
test "$NAME" = "Windows 应用"
test -f "$BOTTLES_DATA/bottles/runners/soda-11.0-10/bin/wine"
test -f "$BOTTLES_ROOT/Windows 应用/bottle.yml"
grep -q -- '--command=bottles-cli' "$FAKE_FLATPAK_LOG"
grep -q -- 'new --bottle-name Windows 应用' "$FAKE_FLATPAK_LOG"
grep -q -- '--runner soda-11.0-10' "$FAKE_FLATPAK_LOG"

# 2) Second run reuses the Bottle; no duplicate creation.
before=$(wc -l < "$FAKE_FLATPAK_LOG")
NAME=$(sh "$INIT")
test "$NAME" = "Windows 应用"
after=$(wc -l < "$FAKE_FLATPAK_LOG")
test "$before" -eq "$after"

# 2b) A partial runner directory is replaced from the image template.
rm -rf "$BOTTLES_DATA/bottles/runners/soda-11.0-10"
mkdir -p "$BOTTLES_DATA/bottles/runners/soda-11.0-10"
NAME=$(sh "$INIT")
test "$NAME" = "Windows 应用"
test -f "$BOTTLES_DATA/bottles/runners/soda-11.0-10/bin/wine"

# 3) Missing runner: clear failure, no bottles-cli call, no silent wizard.
rm -rf "$BOTTLES_DATA/bottles/runners/soda-11.0-10" "$EZHOU_SKEL_RUNNERS/soda-11.0-10"
if sh "$INIT" >"$TMP/out" 2>"$TMP/err"; then
  echo "expected init to fail when the runner is missing" >&2
  exit 1
fi
grep -q '运行环境不完整' "$TMP/err"

# 4) A Bottle template shipped in the image is restored without ever
#    invoking bottles-cli (the fast, fully offline first-run path).  The
#    build hook stores it under the sanitized directory "Windows-应用".
mkdir -p "$TMP/skel/runners/soda-11.0-10/bin" "$TMP/skel-bottles/Windows-应用"
printf 'wine' > "$TMP/skel/runners/soda-11.0-10/bin/wine"
printf 'Name: Windows 应用\nRunner: soda-11.0-10\n' > "$TMP/skel-bottles/Windows-应用/bottle.yml"
rm -rf "$BOTTLES_ROOT/Windows 应用" "$BOTTLES_ROOT/Windows-应用"
: > "$FAKE_FLATPAK_LOG"
EZHOU_SKEL_BOTTLES="$TMP/skel-bottles"
export EZHOU_SKEL_BOTTLES
NAME=$(sh "$INIT")
test "$NAME" = "Windows 应用"
test -f "$BOTTLES_ROOT/Windows-应用/bottle.yml"
test ! -s "$FAKE_FLATPAK_LOG"

echo "windows auto-init tests passed"
