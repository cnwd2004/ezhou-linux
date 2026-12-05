#!/bin/sh
# 浏览器/本地程序启动加速：启动参数、页面缓存预热。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATH="$ROOT/tests/fixtures/core-bin:$PATH"
export PATH

CONF="$ROOT/overlay/includes.chroot/etc/chromium.d/ezhou.conf"
PRELOAD="$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-preload"
AUTOSTART="$ROOT/overlay/includes.chroot/etc/xdg/autostart/ezhou-preload.desktop"

test -f "$CONF" || { echo "缺少 Chromium 启动参数" >&2; exit 1; }
grep -q -- '--no-first-run' "$CONF"
grep -q -- '--no-default-browser-check' "$CONF"
grep -q -- '--disable-background-networking' "$CONF"
grep -q -- '--disk-cache-dir=/dev/shm' "$CONF"

test -x "$PRELOAD" || { echo "缺少页面缓存预热脚本" >&2; exit 1; }
sh -n "$PRELOAD"
grep -q 'chromium' "$PRELOAD"
grep -q 'soda-11.0-10' "$PRELOAD"
grep -q 'nice -n 19' "$PRELOAD"

test -f "$AUTOSTART" || { echo "缺少预热自启动项" >&2; exit 1; }
grep -q '^Exec=/usr/local/bin/ezhou-preload$' "$AUTOSTART"
grep -q '^NoDisplay=true$' "$AUTOSTART"

# 预热应在应用启动后再开始，避免与桌面加载争抢磁盘。
grep -q 'EZHOU_PRELOAD_DELAY' "$PRELOAD"

echo "browser startup tests passed"
