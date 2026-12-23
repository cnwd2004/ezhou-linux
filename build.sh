#!/usr/bin/env bash
# 一键构建鄂州品牌网 x86 可安装发行版 ISO
# 用法: ./build.sh                          使用默认配置构建
#       EZHOU_DOMAIN=https://xxx ./build.sh
#       EZHOU_VERSION=1.1.0 ./build.sh       指定版本号
#       EZHOU_WINDOWS_COMPAT=1 ./build.sh    完整版：内置 Bottles/Runtime/Wine Runner（+约 1.5 GiB）
#       FORCE_CONFIG=1 ./build.sh            强制重新生成 live-build 骨架
#       CLEAN=1 ./build.sh                   先清理上一次构建产物
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  && [[ "${EZHOU_ALLOW_UNVERSIONED:-0}" != "1" ]]; then
  echo "ERROR: this source directory is not a Git worktree." >&2
  echo "A stale copy must not be used for an ISO build." >&2
  if [[ -x "$ROOT/.repo/build.sh" ]]; then
    echo "Run ../.repo/build.sh or cd into $ROOT/.repo first." >&2
  fi
  exit 78
fi

# Configuration and Plasma patches are covered by tests that run in seconds.
# Do not spend a full ISO build discovering a known drift or unsupported file.
"$ROOT/tests/run.sh"

: "${EZHOU_DISTRO:=trixie}"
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

: "${EZHOU_WINDOWS_COMPAT:=0}"
export EZHOU_WINDOWS_COMPAT
if [[ "$EZHOU_WINDOWS_COMPAT" == "1" ]]; then
  # Build one archive containing Bottles, its Runtime, the Wine Runner and
  # system integration files, then stage it for the chroot hook.
  WINDOWS_WORK="$ROOT/.windows-compat-build"
  WINDOWS_PAYLOAD="$ROOT/output/ezhou-windows-compat-1.7.0.tar.zst"
  PAYLOAD_STAMP="$ROOT/output/.ezhou-payload.sha256"
  OVERLAY_HASH=$(find "$ROOT/overlay" "$ROOT/branding/windows-compat" -type f -print0 \
    | sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)
  if [[ ! -f "$WINDOWS_PAYLOAD" ]] \
     || [[ ! -f "$PAYLOAD_STAMP" ]] \
     || [[ "$(cat "$PAYLOAD_STAMP" 2>/dev/null || true)" != "$OVERLAY_HASH" ]]; then
    rm -rf "$WINDOWS_WORK"
    $SUDO "$ROOT/branding/windows-compat/prepare-components.sh" "$WINDOWS_WORK"
    $SUDO chown -R "$(id -u):$(id -g)" "$WINDOWS_WORK"
    mkdir -p "$WINDOWS_WORK/source/system"
    cp -a "$ROOT/overlay/includes.chroot/." "$WINDOWS_WORK/source/system/"
    "$ROOT/branding/windows-compat/build-payload.sh" \
      "$ROOT/output" "$WINDOWS_WORK" "$WINDOWS_WORK/source"
    rm -rf "$WINDOWS_WORK"
    printf '%s\n' "$OVERLAY_HASH" > "$PAYLOAD_STAMP"
  fi

  # Stage the payload inside the live-build config tree so 0075 can install the
  # offline Flatpak/Runner without downloading them a second time.
  if [[ -f "$WINDOWS_PAYLOAD" ]]; then
    mkdir -p "$ROOT/config/includes.chroot/root"
    cp -f "$WINDOWS_PAYLOAD" \
      "$ROOT/config/includes.chroot/root/ezhou-windows-compat.tar.zst"
    mkdir -p "$ROOT/config/includes.chroot/etc/ezhou"
    : > "$ROOT/config/includes.chroot/etc/ezhou/windows-compat-enabled"
  fi
else
  # Lite is the default: no 1.5 GiB Bottles/Runtime/Runner payload. The app
  # center can install Bottles from Flathub later, so the base ISO stays small.
  rm -f "$ROOT/config/includes.chroot/root/ezhou-windows-compat.tar.zst"
  rm -f "$ROOT/config/includes.chroot/etc/ezhou/windows-compat-enabled"
  rm -f "$ROOT/config/includes.chroot/etc/xdg/autostart/ezhou-ensure-windows-runtime.desktop"
  echo "Windows compatibility layer: disabled (Lite build; use EZHOU_WINDOWS_COMPAT=1 for full)"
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
  stage "build Rust desktop AI application"
  "$ROOT/scripts/build-ai-desktop.sh" \
    "$ROOT/config/includes.chroot/usr/local/bin/ezhou-ai-desktop"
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
  chroot chroot apt-cache policy task-kde-desktop chromium sudo 2>&1 | head -30
  echo "--- apt-cache stats ---"
  chroot chroot apt-cache stats 2>&1 | head -8
  echo "===== END APT STATE DUMP ====="
}

# Recover only the known APT-index failure, then stop. Rebuilding everything
# from scratch inside the same invocation hides the original failure and can
# turn a diagnostic loop into three full builds.
start_heartbeat
if ! build_once; then
  dump_chroot_apt_state || true
  echo "构建失败：尝试重建 chroot 内的 APT 索引后从断点续跑一次..." >&2
  if [ ! -d chroot ] \
    || ! $SUDO chroot chroot apt-get update 2>&1 | tee -a "$LOG"; then
    echo "无法重建 chroot APT 索引；请根据上方诊断修复后重新运行。" >&2
    exit 2
  fi

  # Do not let a poisoned cache restore empty indices over the fix.
  rm -rf cache
  if ! $SUDO stdbuf -oL -eL lb build 2>&1 | tee -a "$LOG"; then
    echo "APT 索引恢复后构建仍失败；已停止自动重试，保留现场供诊断。" >&2
    exit 3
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
echo "ISO size: $(du -h "$OUT" | cut -f1)  rootfs: $(du -sh chroot 2>/dev/null | cut -f1)"
echo "完成：$OUT"
