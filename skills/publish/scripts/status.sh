#!/usr/bin/env bash
# Print recent commits + most recent Pages build state for the configured repo.
# Usage: status.sh --repo <owner>/<repo>

set -euo pipefail

REPO=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" ]] || { echo "--repo required" >&2; exit 2; }

echo "=== Recent commits ==="
gh api "repos/$REPO/commits?per_page=5" --jq '.[] | "\(.sha[0:7]) \(.commit.message | split("\n")[0])"'

echo ""
echo "=== Pages builds (latest 3) ==="
gh api "repos/$REPO/pages/builds?per_page=3" --jq '.[] | "\(.status)\t\(.created_at)"' 2>/dev/null \
  || echo "(no pages builds yet — site still initializing or Pages not configured)"
