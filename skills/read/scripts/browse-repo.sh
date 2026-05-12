#!/usr/bin/env bash
# List .md files in an ai-docs repo, grouped by top-level folder, with H1 titles.
# Usage: browse-repo.sh <owner>/<repo>
# Output: structured listing on stdout (one folder per group; one file per line).

set -euo pipefail

REPO="${1:?usage: browse-repo.sh <owner>/<repo>}"

# Cap on per-file H1 lookups. Above this, we skip the per-file gh api calls
# and emit only paths (one tree call vs. N contents calls). Avoids API thrash
# on large repos and keeps browse mode interactively snappy.
MAX_TITLES="${BROWSE_REPO_MAX_TITLES:-25}"

# Single recursive tree fetch — cheap, one API call. Capture gh's stderr so a
# real failure (auth, 404, network) is distinguishable from a legitimately
# empty repo. Swallowing the error and emitting "(no .md files found)" makes
# debugging miserable.
GH_STDERR="$(mktemp)"
trap 'rm -f "$GH_STDERR"' EXIT
if ! TREE="$(gh api "repos/$REPO/git/trees/HEAD?recursive=1" --jq '.tree[] | select(.type=="blob" and (.path | endswith(".md"))) | .path' 2>"$GH_STDERR")"; then
  echo "browse-repo: gh api failed for $REPO" >&2
  cat "$GH_STDERR" >&2
  exit 1
fi

if [[ -z "$TREE" ]]; then
  echo "(no .md files found in $REPO)"
  exit 0
fi

SORTED="$(printf '%s\n' "$TREE" | sort)"
COUNT="$(printf '%s\n' "$SORTED" | grep -c '.' || true)"

SKIP_TITLES=0
if [[ "$COUNT" -gt "$MAX_TITLES" ]]; then
  SKIP_TITLES=1
  echo "(repo has $COUNT .md files; skipping H1 title lookups — limit is $MAX_TITLES. Set BROWSE_REPO_MAX_TITLES to override.)"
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
  if [[ "$SKIP_TITLES" -eq 1 ]]; then
    echo "  - ${path#"$top"/}"
    continue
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
done <<< "$SORTED"
