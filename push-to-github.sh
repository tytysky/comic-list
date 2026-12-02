#!/usr/bin/env bash
# 把 comic-list 推到 GitHub（在一台能访问 github.com 的机器上运行）
# 用法：
#   GH_USER=你的用户名 GH_REPO=comic-list ./push-to-github.sh
#   GH_TOKEN=ghp_xxx GH_USER=... GH_REPO=... ./push-to-github.sh   # 用 token 免交互
#   GIT_REMOTE=git@github.com:user/repo.git ./push-to-github.sh    # 已有仓库/SSH
set -euo pipefail

GH_USER="${GH_USER:-}"
GH_REPO="${GH_REPO:-comic-list}"
GIT_REMOTE="${GIT_REMOTE:-}"
GH_TOKEN="${GH_TOKEN:-}"

cd "$(dirname "$0")"

if [ -z "$GIT_REMOTE" ]; then
    if [ -z "$GH_USER" ]; then
        read -rp "GitHub 用户名: " GH_USER
    fi
    GIT_REMOTE="https://github.com/${GH_USER}/${GH_REPO}.git"
fi

if [ -n "$GH_TOKEN" ]; then
    push_url="https://x-access-token:${GH_TOKEN}@github.com/${GH_USER}/${GH_REPO}.git"
else
    push_url="$GIT_REMOTE"
fi

echo "==> 目标仓库：$GIT_REMOTE"
git remote remove origin 2>/dev/null || true
git remote add origin "$push_url"
git branch -M main

echo "==> 推送（如果远端仓库还没建，会失败并提示下一步）"
if git push -u origin main; then
    echo "==> 完成：$GIT_REMOTE"
    exit 0
fi

cat >&2 <<'EOF'

推送失败。最常见的原因：GitHub 上还没建这个仓库。

方式 A：网页创建
  1. 打开 https://github.com/new
  2. 仓库名填 comic-list，不要勾选 README / .gitignore / license
  3. Create repository，然后重新运行本脚本

方式 B：GitHub CLI（已登录 gh 时）
  gh repo create comic-list --public --source=. --remote=origin --push
EOF
exit 1
