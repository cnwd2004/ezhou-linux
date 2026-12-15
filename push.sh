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

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "ERROR: push.sh requires an existing Git worktree; it will not create a new history." >&2
  exit 78
fi

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "ERROR: the worktree has uncommitted changes. Commit them before pushing." >&2
  exit 1
fi

if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$REMOTE"
else
  git remote add origin "$REMOTE"
fi

# The workflow's automatic build listens for v* tag pushes, not ordinary
# branch updates. Automatically following tags also publishes every old
# annotated tag reachable from HEAD. GitHub may suppress workflow events when
# many tags arrive in one push, and unrelated historical versions get queued.
RELEASE_TAGS=()
while IFS= read -r tag; do
  [[ -n "$tag" ]] && RELEASE_TAGS+=("refs/tags/$tag")
done < <(git tag --points-at HEAD --list 'v*')

git push -u origin HEAD
if (( ${#RELEASE_TAGS[@]} > 0 )); then
  git push origin "${RELEASE_TAGS[@]}"
fi

echo "推送完成。指向当前 HEAD 的 v* 标签会触发自动构建；也可以在 Actions 页面手动运行。"
