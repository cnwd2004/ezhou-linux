#!/usr/bin/env bash
# CI 自适应构建入口：在受限容器里尝试用 user namespace 获得 mount 权限。
# 逻辑：
#   1) 打印环境信息，便于定位权限问题
#   2) 若能创建 user+mount+pid namespace，则在该隔离环境内执行真正的 build.sh；
#      此时进程在 namespace 内是 root 且拥有 CAP_SYS_ADMIN，可正常 chroot/mount。
#   3) 若不能（宿主机禁止 unprivileged userns），退回直接构建，由日志明确暴露原因。
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

echo "===== 构建环境探测 ====="
id || true
uname -a || true
if [[ -r /proc/self/status ]]; then
  grep -E '^(Uid|CapInh|CapPrm|CapEff|CapBnd):' /proc/self/status || true
fi
if command -v capsh >/dev/null 2>&1; then
  capsh --print 2>/dev/null | head -n 8 || true
fi

# 探测能否创建隔离 namespace（同时需要 user/mount/pid 才能给 live-build 用）
if unshare --user --map-root-user --mount --pid --fork --mount-proc true 2>/dev/null; then
  echo "===== 使用 user namespace 提权构建 ====="
  exec unshare --user --map-root-user --mount --pid --fork --mount-proc ./build.sh "$@"
fi

echo "===== user namespace 不可用，直接构建 ====="
exec ./build.sh "$@"
