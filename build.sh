#!/usr/bin/env bash
# 一键构建鄂州品牌网 x86 可安装发行版 ISO
# 用法: ./build.sh                          使用默认配置构建
#       EZHOU_DOMAIN=https://xxx ./build.sh
#       EZHOU_VERSION=1.1.0 ./build.sh       指定版本号
#       FORCE_CONFIG=1 ./build.sh            强制重新生成 live-build 骨架
#       CLEAN=1 ./build.sh                   先清理上一次构建产物
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

: "${EZHOU_DISTRO:=bookworm}"
: "${EZHOU_ARCH:=amd64}"
: "${EZHOU_DOMAIN:=https://www.ezppw.com}"
: "${EZHOU_VERSION:=1.0.0}"
export EZHOU_DISTRO EZHOU_ARCH EZHOU_DOMAIN EZHOU_VERSION

if [[ $EUID -eq 0 ]]; then SUDO=""; else SUDO="sudo"; fi

if [[ "${CLEAN:-0}" == "1" ]]; then
  # lb clean needs config/ to know where the build dirs live, so run it
  # before wiping anything.
  $SUDO lb clean 2>/dev/null || true
  # Always remove config/ as well. lb clean drops parts of it, and a
  # half-valid config makes live-build abort with
  # "the following stage is required to be done first: config".
  # configure.sh below then regenerates config/ from scratch.
  rm -rf cache chroot binary config
fi

"$ROOT/configure.sh"

# Always start with zero live-build cache. A stale cache (e.g. saved after a
# failed stage) is restored by lb chroot_cache restore and leaves chroot apt
# lists empty, which makes every package "Unable to locate" at install time.
rm -rf cache

mkdir -p output

# Build one archive containing Bottles, its Runtime, the Wine Runner and
# system integration files, then stage it for the chroot hook.
WINDOWS_WORK="$ROOT/.windows-compat-build"
WINDOWS_PAYLOAD="$ROOT/output/ezhou-windows-compat-1.7.0.tar.zst"
if [[ ! -f "$WINDOWS_PAYLOAD" ]]; then
  rm -rf "$WINDOWS_WORK"
  $SUDO "$ROOT/branding/windows-compat/prepare-components.sh" "$WINDOWS_WORK"
  $SUDO chown -R "$(id -u):$(id -g)" "$WINDOWS_WORK"
  mkdir -p "$WINDOWS_WORK/source/system"
  cp -a "$ROOT/overlay/includes.chroot/." "$WINDOWS_WORK/source/system/"
  "$ROOT/branding/windows-compat/build-payload.sh" \
    "$ROOT/output" "$WINDOWS_WORK" "$WINDOWS_WORK/source"
  rm -rf "$WINDOWS_WORK"
fi

LOG="output/build-$(date +%Y%m%d-%H%M%S).log"

# live-build runs ~15 internal stages. If the build stalls, the last stage
# line printed is the only clue about where it hung, so tag every stage with
# an elapsed-time counter.
BUILD_START=$SECONDS
stage() {
  printf '\n===== [%s] +%ss : %s =====\n' \
    "$(date +%H:%M:%S)" "$((SECONDS - BUILD_START))" "$1"
}

build_once() {
  stage "configure live-build skeleton"
  "$ROOT/configure.sh"
  if [[ ! -f config/common ]]; then
    echo "FATAL: config/common missing after configure.sh - live-build would abort with" >&2
    echo "       'the following stage is required to be done first: config'" >&2
    exit 70
  fi
  # isolinux 启动菜单的 timeout 直接来自 live-build 自带模板
  # /usr/share/live/build/bootloaders/isolinux/isolinux.cfg（bookworm 版本没有
  # --bootloader-timeout 选项）。不改它的话镜像会停在“Press
  # ENTER to boot”菜单上不动（QEMU 冒烟测试就是这么发现的）。
  for cfg in /usr/share/live/build/bootloaders/isolinux/isolinux.cfg \
             config/bootloaders/isolinux/isolinux.cfg; do
    [ -f "$cfg" ] || continue
    $SUDO sed -i 's/^timeout .*/timeout 10/' "$cfg"
    $SUDO sed -i 's/^prompt .*/prompt 0/' "$cfg"
    echo "isolinux timeout patched: $cfg -> $(grep -n '^timeout' "$cfg" | head -n 1)"
  done
  stage "lb build (debootstrap -> chroot -> squashfs -> iso)"
  # stdbuf -oL keeps live-build's output line-buffered so the Actions log
  # streams live. Without it a 4 KiB block buffer hides progress for minutes
  # and makes a stalled build look like a dead one.
  if command -v stdbuf >/dev/null 2>&1; then
    $SUDO stdbuf -oL -eL lb build 2>&1 | tee -a "$LOG"
  else
    $SUDO lb build 2>&1 | tee -a "$LOG"
  fi
  stage "lb build finished"
}

# Heartbeat: prints the newest log line and disk state every 60 seconds so a
# stalled build still shows what it was doing. Actions only renders the full
# log after the step ends, so without this a hang is a black box.
start_heartbeat() {
  (
    while :; do
      sleep 60
      last_line=$(tail -n 1 "$LOG" 2>/dev/null | cut -c1-140)
      free=$(df -h / 2>/dev/null | tail -1 | awk '{print $4}')
      echo "::heartbeat:: +$((SECONDS - BUILD_START))s | disk_free=${free:-?} | ${last_line:-waiting for first log line}"
    done
  ) &
  HEARTBEAT_PID=$!
}

stop_heartbeat() {
  if [[ -n "${HEARTBEAT_PID:-}" ]]; then
    kill "$HEARTBEAT_PID" 2>/dev/null || true
    wait "$HEARTBEAT_PID" 2>/dev/null || true
    HEARTBEAT_PID=""
  fi
}

trap stop_heartbeat EXIT

# Dump the chroot's apt state right after a failed install pass so the build
# log tells us exactly why every package resolves as "Unable to locate".
dump_chroot_apt_state() {
  echo "===== APT STATE DUMP (post-failure) ====="
  echo "--- /etc/apt/sources.list ---"
  cat chroot/etc/apt/sources.list 2>/dev/null || echo "(missing)"
  echo "--- /etc/apt/sources.list.d/ ---"
  ls -la chroot/etc/apt/sources.list.d/ 2>/dev/null || true
  for f in chroot/etc/apt/sources.list.d/*; do
    [[ -f "$f" ]] && { echo "### $f"; cat "$f"; }
  done
  echo "--- /etc/apt/apt.conf ---"
  cat chroot/etc/apt/apt.conf 2>/dev/null || echo "(missing)"
  echo "--- /etc/apt/apt.conf.d/ ---"
  ls -la chroot/etc/apt/apt.conf.d/ 2>/dev/null || true
  echo "--- /var/lib/apt/lists/ ---"
  ls -la chroot/var/lib/apt/lists/ 2>/dev/null | head -40
  echo "--- package index sizes ---"
  find chroot/var/lib/apt/lists -maxdepth 1 -type f -printf '%s %f\n' 2>/dev/null | sort -n | tail -20
  echo "--- chroot/root/packages.chroot (install-pass input) ---"
  cat chroot/root/packages.chroot 2>/dev/null | head -40 || echo "(missing)"
  echo "--- raw bytes of package list ---"
  od -c chroot/root/packages.chroot 2>/dev/null | head -12 || true
  echo "--- apt-cache policy ---"
  chroot chroot apt-cache policy cinnamon-core chromium sudo 2>&1 | head -30
  echo "--- apt-cache stats ---"
  chroot chroot apt-cache stats 2>&1 | head -8
  echo "===== END APT STATE DUMP ====="
}

# Retry once with a fully wiped state: deb.debian.org (Fastly CDN) has been
# observed serving apt metadata in a state that empties chroot package lists,
# which fails the install pass with "Unable to locate package" for ALL
# packages. A clean retry resolves it.
start_heartbeat
if ! build_once; then
  dump_chroot_apt_state || true
  echo "install pass 失败：先在 chroot 内重建 apt 索引，再从断点续跑..." >&2
  RESUMED=0
  if $SUDO chroot chroot apt-get update 2>&1 | tee -a "$LOG"; then
    # Do not let a poisoned cache restore empty indices over the fix.
    rm -rf cache
    if $SUDO stdbuf -oL -eL lb build 2>&1 | tee -a "$LOG"; then
      RESUMED=1
    fi
  fi
  if [[ "$RESUMED" != "1" ]]; then
    echo "续跑仍失败，清理全部状态后从头重试一次..." >&2
    $SUDO lb clean 2>/dev/null || true
    rm -rf cache config
    build_once
  fi
fi
stop_heartbeat

ISO=""
for f in live-image-"${EZHOU_ARCH}".hybrid.iso live-image-"${EZHOU_ARCH}".iso; do
  [[ -f "$f" ]] && ISO="$f" && break
done
if [[ -z "$ISO" ]]; then
  echo "构建失败：未找到 ISO，请查看 $LOG" >&2
  exit 1
fi

OUT="output/ezhou-linux-${EZHOU_ARCH}-${EZHOU_VERSION}-$(date +%Y%m%d).iso"
mv -f "$ISO" "$OUT"
"$ROOT/release.sh" "$OUT"
echo "完成：$OUT"
