#!/usr/bin/env bash
# PUT one or more files atomically to the user's repo via the Git Trees
# API. Multiple files land in ONE commit → ONE Pages build → ONE permission
# prompt. Single-file or multi-file flows use the same code path.
#
# Usage: publish.sh --repo <owner>/<repo> --message <msg> --pair <src>:<dest> [--pair <src>:<dest> ...]
#   --repo     owner/repo string
#   --message  commit message
#   --pair     local-source : remote-dest mapping (repeatable). Source and
#              dest are separated by a literal ':'; dests with colons in
#              the path aren't supported (rare).
#
# Flow:
#   1) GET repos/X                           → default_branch
#   2) GET repos/X/git/ref/heads/<branch>    → parent commit SHA
#   3) GET repos/X/git/commits/<sha>         → parent tree SHA
#   4) POST repos/X/git/blobs (per file)     → blob SHAs
#   5) POST repos/X/git/trees                → new tree SHA (base_tree = parent)
#   6) POST repos/X/git/commits              → new commit SHA
#   7) PATCH repos/X/git/refs/heads/<branch> → updates ref to new commit
#
# All POST/PATCH bodies are constructed via jq -n to keep JSON correct
# regardless of the file content's bytes.

set -euo pipefail

REPO=""
MSG=""
SRCS=()
DESTS=()

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo)    REPO="$2"; shift 2 ;;
    --message) MSG="$2"; shift 2 ;;
    --pair)
      pair="$2"
      SRCS+=("${pair%%:*}")
      DESTS+=("${pair#*:}")
      shift 2
      ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$MSG" && ${#SRCS[@]} -gt 0 ]] \
  || { echo "all of --repo --message and at least one --pair required" >&2; exit 2; }

for src in "${SRCS[@]}"; do
  [[ -f "$src" ]] || { echo "src not found: $src" >&2; exit 1; }
done

command -v jq >/dev/null 2>&1 || { echo "jq is required for atomic publish" >&2; exit 1; }

# base64 without line wrapping (BSD vs GNU).
b64_encode_file() {
  case "$(uname)" in
    Darwin) base64 < "$1" | tr -d '\n' ;;
    *) base64 -w0 < "$1" ;;
  esac
}

# 1. Default branch.
DEFAULT_BRANCH="$(gh api "repos/$REPO" --jq '.default_branch')"
[[ -n "$DEFAULT_BRANCH" ]] || DEFAULT_BRANCH="main"

# 2. Parent commit SHA.
PARENT_SHA="$(gh api "repos/$REPO/git/ref/heads/$DEFAULT_BRANCH" --jq '.object.sha')"

# 3. Parent tree SHA.
PARENT_TREE_SHA="$(gh api "repos/$REPO/git/commits/$PARENT_SHA" --jq '.tree.sha')"

# 4. Create a blob per file; collect tree items as JSON.
TREE_ITEMS_JSON='[]'
n=${#SRCS[@]}
i=0
while (( i < n )); do
  src="${SRCS[i]}"
  dest="${DESTS[i]}"
  B64="$(b64_encode_file "$src")"

  BLOB_BODY="$(jq -n --arg c "$B64" '{content:$c, encoding:"base64"}')"
  BLOB_SHA="$(printf '%s' "$BLOB_BODY" | gh api "repos/$REPO/git/blobs" -X POST --input - --jq '.sha')"
  [[ -n "$BLOB_SHA" ]] || { echo "blob create failed for $src" >&2; exit 1; }

  TREE_ITEMS_JSON="$(jq --arg p "$dest" --arg s "$BLOB_SHA" \
    '. + [{path:$p, mode:"100644", type:"blob", sha:$s}]' <<< "$TREE_ITEMS_JSON")"
  i=$((i+1))
done

# 5. Create new tree on top of parent.
TREE_BODY="$(jq -n --arg base "$PARENT_TREE_SHA" --argjson items "$TREE_ITEMS_JSON" \
  '{base_tree:$base, tree:$items}')"
NEW_TREE_SHA="$(printf '%s' "$TREE_BODY" | gh api "repos/$REPO/git/trees" -X POST --input - --jq '.sha')"
[[ -n "$NEW_TREE_SHA" ]] || { echo "tree create failed" >&2; exit 1; }

# 6. Create new commit pointed at the new tree, parented on the old commit.
COMMIT_BODY="$(jq -n --arg msg "$MSG" --arg tree "$NEW_TREE_SHA" --arg parent "$PARENT_SHA" \
  '{message:$msg, tree:$tree, parents:[$parent]}')"
NEW_COMMIT_SHA="$(printf '%s' "$COMMIT_BODY" | gh api "repos/$REPO/git/commits" -X POST --input - --jq '.sha')"
[[ -n "$NEW_COMMIT_SHA" ]] || { echo "commit create failed" >&2; exit 1; }

# 7. Fast-forward the branch ref.
REF_BODY="$(jq -n --arg sha "$NEW_COMMIT_SHA" '{sha:$sha}')"
printf '%s' "$REF_BODY" | gh api "repos/$REPO/git/refs/heads/$DEFAULT_BRANCH" -X PATCH --input - >/dev/null
