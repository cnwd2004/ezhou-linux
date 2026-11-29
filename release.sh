#!/usr/bin/env bash
# 生成发布校验文件与说明，供下载页使用
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

: "${EZHOU_DOMAIN:=https://www.ezppw.com}"
: "${EZHOU_VERSION:=1.0.0}"

ISO="${1:-$(ls -t output/*.iso 2>/dev/null | head -n 1 || true)}"
if [[ -z "$ISO" || ! -f "$ISO" ]]; then
  echo "未找到 ISO，请先运行 build.sh" >&2
  exit 1
fi

DIR="$(cd "$(dirname "$ISO")" && pwd)"
BASE="$(basename "$ISO")"
( cd "$DIR" && sha256sum "$BASE" > SHA256SUMS )

cat > "$DIR/RELEASE.txt" <<EOF
Ezhou Linux ${EZHOU_VERSION}
Build date: $(date +%Y-%m-%d)
Portal: ${EZHOU_DOMAIN}
File: ${BASE}

Boot the ISO or a USB stick:
  - Live: try the system without changing the disk
  - Install: install Ezhou Linux to the hard disk

Verify download:
  sha256sum -c SHA256SUMS
EOF

echo "发布文件已生成：$DIR/SHA256SUMS  $DIR/RELEASE.txt"
