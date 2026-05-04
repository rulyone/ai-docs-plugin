#!/usr/bin/env bash
# List .md files in an ai-docs repo, grouped by top-level folder, with H1 titles.
# Usage: browse-repo.sh <owner>/<repo>
# Output: structured listing on stdout (one folder per group; one file per line).

set -euo pipefail

REPO="${1:?usage: browse-repo.sh <owner>/<repo>}"

# Single recursive tree fetch — cheap, one API call.
TREE="$(gh api "repos/$REPO/git/trees/HEAD?recursive=1" --jq '.tree[] | select(.type=="blob" and (.path | endswith(".md"))) | .path' 2>/dev/null || true)"

if [[ -z "$TREE" ]]; then
  echo "(no .md files found in $REPO)"
  exit 0
fi

# Group by top-level folder. Sort first so same-folder files cluster, then emit
# a folder header when the prefix changes. Bash 3.2 compatible — no associative
# arrays (macOS ships bash 3.2 by default; we want the script portable there).
current_folder=""
while IFS= read -r path; do
  [[ -z "$path" ]] && continue
  top="${path%%/*}"
  if [[ "$top" != "$current_folder" ]]; then
    echo "$top/"
    current_folder="$top"
  fi
  # Pull H1 (cheap — fetch contents endpoint, decode, grep first H1)
  title="$(gh api "repos/$REPO/contents/$path" --jq '.content' 2>/dev/null \
    | base64 --decode 2>/dev/null \
    | grep -m1 -E '^# ' \
    | sed -E 's/^# +//; s/[[:space:]]+$//' \
    || true)"
  if [[ -n "$title" ]]; then
    echo "  - ${path#"$top"/} ($title)"
  else
    echo "  - ${path#"$top"/}"
  fi
done <<< "$(printf '%s\n' "$TREE" | sort)"
