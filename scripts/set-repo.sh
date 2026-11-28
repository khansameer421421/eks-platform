#!/usr/bin/env bash
# Point every GitOps reference at your fork: ./scripts/set-repo.sh <github-user>
set -euo pipefail
USER_NAME="${1:?usage: $0 <github-user>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
grep -rl "YOUR_GITHUB_USER" "$ROOT" --exclude-dir=.git --exclude-dir=.terraform \
  | xargs sed -i.bak "s/YOUR_GITHUB_USER/${USER_NAME}/g"
find "$ROOT" -name '*.bak' -delete
echo "Repo URLs now point at github.com/${USER_NAME}/eks-platform"
