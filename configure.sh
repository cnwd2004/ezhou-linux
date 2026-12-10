#!/usr/bin/env bash
# 生成 live-build 骨架并把 overlay/ 中的品牌配置覆盖进 config/
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

: "${EZHOU_DISTRO:=bookworm}"
: "${EZHOU_ARCH:=amd64}"
: "${EZHOU_DOMAIN:=https://www.ezppw.com}"

for cmd in lb debootstrap xorriso mksquashfs; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "缺少依赖: $cmd  (Debian/Ubuntu 执行 sudo apt install live-build debootstrap xorriso squashfs-tools)" >&2
    exit 1
  }
done

# 显式指定 Debian 镜像与安全源。构建宿主是 Ubuntu 时，live-build 会按宿主
# 推断出 archive.ubuntu.com 并去找 .../dists/bookworm/Release（不存在），
# 因此必须固定为 Debian 官方源，保证在任意 Debian/Ubuntu 上都能构建。
# 必须用 HTTPS：GitHub Actions 等环境对 HTTP apt 流量有透明缓存代理，
# 缓存会返回 "Hit InRelease" 但内容损坏的 Packages 索引，导致 install pass
# 报所有包 Unable to locate。HTTPS 绕过该代理层。
MIRROR="${EZHOU_MIRROR:-https://deb.debian.org/debian/}"
MIRROR_SECURITY="${EZHOU_MIRROR_SECURITY:-https://deb.debian.org/debian-security/}"

if [[ ! -f config/common || "${FORCE_CONFIG:-0}" == "1" ]]; then
  lb config \
    --distribution "$EZHOU_DISTRO" \
    --architecture "$EZHOU_ARCH" \
    --binary-images iso-hybrid \
    --debian-installer none \
    --archive-areas "main contrib non-free-firmware" \
    --mirror-bootstrap "$MIRROR" \
    --mirror-binary "$MIRROR" \
    --mirror-binary-security "$MIRROR_SECURITY" \
    --mirror-chroot "$MIRROR" \
    --mirror-chroot-security "$MIRROR_SECURITY" \
    --iso-application "Ezhou Linux" \
    --iso-publisher "Ezhou Brand Network" \
    --iso-volume "EZHOU_LIVE" \
    --bootappend-live "boot=live components locales=zh_CN.UTF-8 keyboard-layouts=us hostname=ezhou-live quiet splash user-fullname=鄂州品牌网用户"
fi

cp -a overlay/. config/

# 启动菜单自动进入：Debian live-build 的 isolinux 模板是 timeout 0（等用户按回车），
# 真实用户会以为镜像卡死。bookworm 的 lb config 没有 --bootloader-timeout 选项，
# 所以直接改已经生成到 config/ 里的模板，binary 钩子里再兜底改一次生成结果。
if [ -f config/bootloaders/isolinux/isolinux.cfg ]; then
  sed -i 's/^timeout .*/timeout 10/' config/bootloaders/isolinux/isolinux.cfg
  if grep -q '^prompt ' config/bootloaders/isolinux/isolinux.cfg; then
    sed -i 's/^prompt .*/prompt 0/' config/bootloaders/isolinux/isolinux.cfg
  else
    echo 'prompt 0' >> config/bootloaders/isolinux/isolinux.cfg
  fi
  grep -q '^timeout 10' config/bootloaders/isolinux/isolinux.cfg \
    || echo "WARNING: isolinux.cfg 仍然没有 timeout 10" >&2
fi

# 把域名占位符替换为实际地址
files=$(grep -rl '__EZHOU_DOMAIN__' config 2>/dev/null || true)
if [[ -n "$files" ]]; then
  echo "$files" | while IFS= read -r f; do
    sed -i "s|__EZHOU_DOMAIN__|${EZHOU_DOMAIN}|g" "$f"
  done
fi

chmod +x config/hooks/normal/*.hook.chroot config/hooks/normal/*.hook.binary 2>/dev/null || true
chmod +x config/includes.chroot/usr/local/bin/* 2>/dev/null || true

echo "配置就绪：distro=$EZHOU_DISTRO arch=$EZHOU_ARCH domain=$EZHOU_DOMAIN"
