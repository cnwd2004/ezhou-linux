#!/usr/bin/env bash
# 生成 live-build 骨架并把 overlay/ 中的品牌配置覆盖进 config/
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

: "${EZHOU_DISTRO:=trixie}"
: "${EZHOU_ARCH:=amd64}"
: "${EZHOU_DOMAIN:=https://www.ezppw.com}"

for cmd in lb debootstrap xorriso mksquashfs; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "缺少依赖: $cmd  (Debian/Ubuntu 执行 sudo apt install live-build debootstrap xorriso squashfs-tools)" >&2
    exit 1
  }
done

# 显式指定 Debian 镜像与安全源。构建宿主是 Ubuntu 时，live-build 会按宿主
# 推断出 archive.ubuntu.com 并去找 .../dists/trixie/Release（不存在），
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
    --bootappend-live "boot=live components locales=zh_CN.UTF-8 timezone=Asia/Shanghai keyboard-layouts=us hostname=ezhou-live quiet splash loglevel=3 vt.global_cursor_default=0 systemd.mask=ldconfig.service user-fullname=鄂州品牌网用户"
fi

cp -a overlay/. config/

# Ship the curated AI model catalog in the image so a fresh live boot can show
# a usable model list instantly without any network wait.  The backend reads
# /usr/share/ezhou-ai/catalog.json as its offline seed and still replaces it
# with the cached/refreshed remote catalog later.
install -D -m 0644 "$ROOT/models/catalog.json" \
  config/includes.chroot/usr/share/ezhou-ai/catalog.json

# Remove theme/hook files that belonged to the old Windows 7 stack. Without
# this, a reused config/ tree keeps shipping the deleted assets even though
# overlay/ no longer contains them.
rm -f config/hooks/normal/0050-ezhou-win7theme.hook.chroot \
      config/hooks/normal/0055-ezhou-aerobird.hook.chroot \
      config/hooks/normal/0055-ezhou-fluent.hook.chroot
rm -f config/includes.chroot/usr/local/bin/ezhou-kiosk \
      config/includes.chroot/usr/local/bin/ezhou-exit-kiosk \
      config/includes.chroot/usr/local/bin/ezhou-install-windows-payload \
      config/includes.chroot/usr/local/bin/ezhou-desktop-refresh \
      config/package-lists/ezhou.list.chroot
rm -rf config/includes.chroot/usr/share/ezhou/themes
# Lite builds do not bundle the Windows compatibility payload (Bottles/
# Runtime/Runner, ~1.5 GiB); the login prewarm autostart would just fail.
if [[ "${EZHOU_WINDOWS_COMPAT:-0}" != "1" ]]; then
  rm -f config/includes.chroot/etc/xdg/autostart/ezhou-ensure-windows-runtime.desktop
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
chmod +x config/includes.chroot/usr/local/libexec/* 2>/dev/null || true

echo "配置就绪：distro=$EZHOU_DISTRO arch=$EZHOU_ARCH domain=$EZHOU_DOMAIN"
