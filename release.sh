#!/usr/bin/env bash
# 生成发布校验文件与说明，供下载页使用
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

: "${EZHOU_DOMAIN:=https://www.ezppw.com}"
: "${EZHOU_VERSION:=1.0.0}"
: "${EZHOU_RELEASE_PART_SIZE:=1900M}"
PYTHON=${PYTHON:-python3}

ISO="${1:-$(ls -t output/*.iso 2>/dev/null | head -n 1 || true)}"
if [[ -z "$ISO" || ! -f "$ISO" ]]; then
  echo "未找到 ISO，请先运行 build.sh" >&2
  exit 1
fi

DIR="$(cd "$(dirname "$ISO")" && pwd)"
BASE="$(basename "$ISO")"

# GitHub Releases rejects individual assets at 2 GiB. Keep the installable
# ISO intact locally, but publish sub-2-GiB parts plus one-click join scripts.
"$PYTHON" - "$ISO" "$EZHOU_RELEASE_PART_SIZE" <<'PY'
import hashlib
import re
import sys
from pathlib import Path

iso = Path(sys.argv[1])
size_text = sys.argv[2]
match = re.fullmatch(r"(\d+)([KMG]?)", size_text, re.IGNORECASE)
if match is None:
    raise SystemExit(f"invalid EZHOU_RELEASE_PART_SIZE: {size_text}")

part_size = int(match.group(1))
unit = match.group(2).upper()
if unit:
    part_size *= {"K": 1024, "M": 1024**2, "G": 1024**3}[unit]
if part_size <= 0 or part_size >= 2 * 1024**3:
    raise SystemExit("release parts must be smaller than 2 GiB")

digest = hashlib.sha256()
with iso.open("rb") as source:
    while chunk := source.read(8 * 1024 * 1024):
        digest.update(chunk)
iso_sha256 = digest.hexdigest()

for old_part in iso.parent.glob(f"{iso.name}.part[0-9][0-9]"):
    old_part.unlink()

part_hashes = []
count = 0
with iso.open("rb") as source:
    while chunk := source.read(part_size):
        count += 1
        part = iso.with_name(f"{iso.name}.part{count:02d}")
        part.write_bytes(chunk)
        part_hashes.append((hashlib.sha256(chunk).hexdigest(), part.name))

if count == 0:
    raise SystemExit("ISO is empty")

(iso.parent / "SHA256SUMS").write_text(
    f"{iso_sha256}  {iso.name}\n", encoding="utf-8"
)
(iso.parent / "PARTS-SHA256SUMS").write_text(
    "".join(f"{digest_value}  {name}\n" for digest_value, name in part_hashes),
    encoding="utf-8",
)

linux_join = """#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
OUTPUT=${1:-"$HERE/__BASE__"}
TMP="${OUTPUT}.joining"
rm -f "$TMP"
: > "$TMP"
for part in "$HERE"/__BASE__.part[0-9][0-9]; do
  [ -f "$part" ] || continue
  cat "$part" >> "$TMP"
done
actual=$(sha256sum "$TMP" | cut -d' ' -f1)
if [ "$actual" != "__SHA256__" ]; then
  rm -f "$TMP"
  echo "SHA-256 校验失败" >&2
  exit 1
fi
mv -f "$TMP" "$OUTPUT"
echo "已生成并通过校验: $OUTPUT"
"""
linux_join = (
    linux_join.replace("__BASE__", iso.name)
    .replace("__SHA256__", iso_sha256)
)
linux_path = iso.parent / "join-iso-linux.sh"
linux_path.write_text(linux_join, encoding="utf-8", newline="\n")
linux_path.chmod(0o755)

powershell_join = """param(
    [string]$Output = (Join-Path $PSScriptRoot '__BASE__')
)
$ErrorActionPreference = 'Stop'
$parts = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '__BASE__.part*' |
    Sort-Object Name)
if ($parts.Count -lt __COUNT__) {
    throw "ISO 分卷不完整，请重新下载全部 __COUNT__ 个分卷。"
}

$target = [System.IO.Path]::GetFullPath($Output)
$write = [System.IO.File]::Open(
    $target,
    [System.IO.FileMode]::Create,
    [System.IO.FileAccess]::Write,
    [System.IO.FileShare]::None
)
try {
    foreach ($part in $parts) {
        $read = [System.IO.File]::OpenRead($part.FullName)
        try {
            $read.CopyTo($write)
        }
        finally {
            $read.Dispose()
        }
    }
}
finally {
    $write.Dispose()
}

$actual = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne '__SHA256__') {
    Remove-Item -LiteralPath $target -Force
    throw 'SHA-256 校验失败，请重新下载 ISO 分卷。'
}
Write-Host "已生成并通过校验: $target" -ForegroundColor Green
"""
powershell_join = (
    powershell_join.replace("__BASE__", iso.name)
    .replace("__SHA256__", iso_sha256)
    .replace("__COUNT__", str(count))
)
(iso.parent / "join-iso.ps1").write_text(
    powershell_join, encoding="utf-8-sig", newline="\n"
)
(iso.parent / "JOIN-ISO-WINDOWS.cmd").write_text(
    """@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0join-iso.ps1" %*
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
  echo.
  echo ISO 合并或校验失败，请确认所有分卷均在同一文件夹。
  pause
  exit /b %RESULT%
)
echo.
echo ISO 已生成并通过 SHA-256 校验。
pause
""",
    encoding="utf-8",
    newline="\r\n",
)

print(f"ISO SHA-256: {iso_sha256}")
print(f"ISO split into {count} parts of at most {part_size} bytes")
PY

cat > "$DIR/RELEASE.txt" <<EOF
Ezhou Linux ${EZHOU_VERSION}
Build date: $(date +%Y-%m-%d)
Portal: ${EZHOU_DOMAIN}
File: ${BASE}
Size: $(wc -c < "$ISO") bytes

GitHub Releases limits one asset to 2 GiB, so the ISO is published as
numbered .part files together with checksum and join scripts.

Windows:
  1. Download every ${BASE}.partNN file, JOIN-ISO-WINDOWS.cmd,
     join-iso.ps1, and SHA256SUMS into the same folder.
  2. Double-click JOIN-ISO-WINDOWS.cmd.
  3. Write the generated ${BASE} to a USB drive with Rufus or Ventoy.

Linux:
  sh join-iso-linux.sh
  sha256sum -c SHA256SUMS

Boot the ISO or a USB stick:
  - Live: try the system without changing the disk
  - Install: install Ezhou Linux to the hard disk

Verify download:
  sha256sum -c SHA256SUMS
  sha256sum -c PARTS-SHA256SUMS

Release gate:
  GitHub Actions creates this release as a Draft. Do not distribute it until
  the VM acceptance checklist in the source tree has passed, including a real
  Windows EXE launch and a complete installation to a fresh virtual disk.
EOF

echo "发布文件已生成：$DIR/SHA256SUMS  $DIR/PARTS-SHA256SUMS  $DIR/RELEASE.txt"
