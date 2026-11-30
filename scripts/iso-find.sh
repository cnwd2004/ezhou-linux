#!/bin/sh
set -eu

ISO=${1:?ISO path required}
NAME=${2:?file name required}

if ! command -v xorriso >/dev/null 2>&1; then
  echo "缺少 ISO 校验工具: xorriso" >&2
  exit 127
fi

# xorriso 的 -find 输出因 ISO 名字空间而异:
#   - RockRidge: /live/filesystem.squashfs
#   - ISO9660  : /LIVE/FILESYSTEM.SQUASHFS;1   (大写 + 版本后缀)
# 因此不能用 case "$path" in */"$NAME") 做精确结尾匹配 —— 带 ";1" 时
# 永远匹配不上。改用大小写不敏感的子串匹配 (等价于 v1.6.4 已验证有效的
# grep -E 'filesystem\.squashfs' 写法), 兼容两种输出。
# 关键: xorriso "-exec echo --" 的输出带单引号 (如 '/live/filesystem.squashfs'),
# 必须去掉前后引号, 否则 verify.sh 传给 -extract 的路径无效 (退出码 5)。
normalize() {
  tr -d '\r' \
    | grep -iF -m1 -- "$NAME" \
    | sed -E "s/^[[:space:]]+//; s/^'//; s/'$//" || true
}
find_path() {
  xorriso -indev "$ISO" -find / -type f -exec echo -- 2>/dev/null | normalize
}

path=$(find_path)

# 兜底: 部分旧版 xorriso 不识别 -exec echo --, 退回 v1.6.4 的 -find 写法。
if [ -z "$path" ]; then
  path=$(xorriso -indev "$ISO" -find -type f 2>/dev/null | normalize)
fi

[ -n "$path" ] || exit 1
printf '%s\n' "$path"
