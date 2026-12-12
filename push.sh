#!/usr/bin/env bash
# 把项目推送到你的 GitHub 仓库，随后在 Actions 里触发构建
# 用法: ./push.sh https://github.com/你的账号/你的仓库.git
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

REMOTE="${1:-}"
if [[ -z "$REMOTE" ]]; then
  echo "用法: ./push.sh <git-repo-url>" >&2
  exit 1
fi

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  git init
fi

git add .
git commit -m "Ezhou Linux 1.0.0 with Calamares installer" || true

if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$REMOTE"
else
  git remote add origin "$REMOTE"
fi

git branch -M main
git push -u origin main

echo "推送完成。到 GitHub 仓库的 Actions 页面运行 Build Ezhou Linux ISO，或打 v1.0.0 标签自动构建。"
