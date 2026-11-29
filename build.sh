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

if [[ "${CLEAN:-0}" == "1" && -f config/common ]]; then
  $SUDO lb clean
  # lb clean does NOT remove the cache dir; a failed build leaves a poisoned
  # cache (e.g. empty apt lists) that breaks the next package-install stage.
  rm -rf cache
fi

"$ROOT/configure.sh"

# Always start with zero live-build cache. A stale cache (e.g. saved after a
# failed stage) is restored by lb chroot_cache restore and leaves chroot apt
# lists empty, which makes every package "Unable to locate" at install time.
rm -rf cache

mkdir -p output
LOG="output/build-$(date +%Y%m%d-%H%M%S).log"

build_once() {
  "$ROOT/configure.sh"
  $SUDO lb build 2>&1 | tee -a "$LOG"
}

# Retry once with a fully wiped state: deb.debian.org (Fastly CDN) has been
# observed serving apt metadata in a state that empties chroot package lists,
# which fails the install pass with "Unable to locate package" for ALL
# packages. A clean retry resolves it.
if ! build_once; then
  echo "构建失败，清理状态后自动重试一次..." >&2
  $SUDO lb clean 2>/dev/null || true
  rm -rf cache config
  build_once
fi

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
