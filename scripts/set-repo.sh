#!/usr/bin/env bash
# Point every GitOps reference at a GitHub account: ./scripts/set-repo.sh <github-user>
# Replaces whatever account the repo URLs currently use.
set -euo pipefail
USER_NAME="${1:?usage: $0 <github-user>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
grep -rlE "github.com/[A-Za-z0-9_-]+/eks-platform" "$ROOT" \
  --exclude-dir=.git --exclude-dir=.terraform --exclude=set-repo.sh \
  | xargs sed -i.bak -E "s#github.com/[A-Za-z0-9_-]+/eks-platform#github.com/${USER_NAME}/eks-platform#g"
find "$ROOT" -name '*.bak' -delete
echo "Repo URLs now point at github.com/${USER_NAME}/eks-platform"
