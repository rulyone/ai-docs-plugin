#!/usr/bin/env bash
# DELETE one or more files atomically from the user's repo via the Git Trees
# API. Multiple files land in ONE commit → ONE Pages build → ONE 404 timing
# window. Mirrors publish.sh except blobs aren't created — we already hold
# each file's SHA from find-remote.sh upstream.
#
# Usage: delete.sh --repo <owner>/<repo> --message <msg> --target <path>:<sha> [--target ...]
#   --repo     owner/repo string
#   --message  commit message
#   --target   remote-path : current-blob-sha mapping (repeatable). The SHA
#              comes from find-remote.sh (same flow the publisher agent uses
#              to surface candidates). Path and sha are separated by a
#              literal ':'; paths with colons aren't supported (rare).
#
# Flow:
#   1) GET repos/X                           → default_branch
#   2) GET repos/X/git/ref/heads/<branch>    → parent commit SHA
#   3) GET repos/X/git/commits/<sha>         → parent tree SHA
#   4) POST repos/X/git/trees                → new tree SHA (entries' sha:null
#                                              marks them as deletions; other
#                                              files in base_tree pass through)
#   5) POST repos/X/git/commits              → new commit SHA
#   6) PATCH repos/X/git/refs/heads/<branch> → updates ref
#
# All POST/PATCH bodies are constructed via jq -n so JSON stays correct
# regardless of message bytes or path quoting needs.

set -euo pipefail

REPO=""
MSG=""
PATHS=()
SHAS=()

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo)    REPO="$2"; shift 2 ;;
    --message) MSG="$2"; shift 2 ;;
    --target)
      target="$2"
      case "$target" in
        *:*) ;;
        *) echo "invalid --target (expected <path>:<sha>): $target" >&2; exit 2 ;;
      esac
      PATHS+=("${target%%:*}")
      SHAS+=("${target#*:}")
      shift 2
      ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$MSG" && ${#PATHS[@]} -gt 0 ]] \
  || { echo "all of --repo --message and at least one --target required" >&2; exit 2; }

# Reject absolute and traversal paths. Tree paths must be relative to the
# repo root; `..` segments and leading `/` would target paths outside the
# intended subtree (or get rejected later with a confusing error).
for p in "${PATHS[@]}"; do
  case "$p" in
    /*|../*|*/../*|*/..)
      echo "invalid target path (no absolute or .. segments): $p" >&2
      exit 2
      ;;
  esac
done

# Reject duplicate paths client-side. The Trees API would silently accept
# two entries for the same path (last-wins) and produce a confusing diff.
i=0; n=${#PATHS[@]}
while (( i < n )); do
  j=$((i+1))
  while (( j < n )); do
    if [[ "${PATHS[i]}" == "${PATHS[j]}" ]]; then
      echo "duplicate --target path: ${PATHS[i]}" >&2
      exit 2
    fi
    j=$((j+1))
  done
  i=$((i+1))
done

command -v jq >/dev/null 2>&1 || { echo "jq is required for atomic delete" >&2; exit 1; }

# 1. Default branch.
DEFAULT_BRANCH="$(gh api "repos/$REPO" --jq '.default_branch')"
[[ -n "$DEFAULT_BRANCH" ]] || DEFAULT_BRANCH="main"

# 2. Parent commit SHA. A 404 here typically means the branch doesn't exist
# yet (empty repo). Surface a clear, actionable message.
if ! PARENT_SHA="$(gh api "repos/$REPO/git/ref/heads/$DEFAULT_BRANCH" --jq '.object.sha' 2>/dev/null)" || [[ -z "$PARENT_SHA" ]]; then
  echo "error: $REPO has no commits on $DEFAULT_BRANCH (repo appears empty). Nothing to delete." >&2
  exit 1
fi

# 3. Parent tree SHA.
PARENT_TREE_SHA="$(gh api "repos/$REPO/git/commits/$PARENT_SHA" --jq '.tree.sha')"

# 4. Build tree-deletion items: one {path, mode, type, sha:null} per target.
# `sha:null` is the Trees API's deletion marker; entries from base_tree that
# we don't list pass through unchanged.
TREE_ITEMS_JSON='[]'
i=0
while (( i < n )); do
  TREE_ITEMS_JSON="$(jq --arg p "${PATHS[i]}" \
    '. + [{path:$p, mode:"100644", type:"blob", sha:null}]' <<< "$TREE_ITEMS_JSON")"
  i=$((i+1))
done

# 5. Create new tree on top of parent.
TREE_BODY="$(jq -n --arg base "$PARENT_TREE_SHA" --argjson items "$TREE_ITEMS_JSON" \
  '{base_tree:$base, tree:$items}')"
NEW_TREE_SHA="$(printf '%s' "$TREE_BODY" | gh api "repos/$REPO/git/trees" -X POST --input - --jq '.sha')"
[[ -n "$NEW_TREE_SHA" ]] || { echo "tree create failed" >&2; exit 1; }

# Build the new commit + fast-forward the ref. Returns 0 on success, nonzero
# on PATCH failure so the caller can retry once on a ref-moved race.
commit_and_push() {
  COMMIT_BODY="$(jq -n --arg msg "$MSG" --arg tree "$NEW_TREE_SHA" --arg parent "$PARENT_SHA" \
    '{message:$msg, tree:$tree, parents:[$parent]}')"
  NEW_COMMIT_SHA="$(printf '%s' "$COMMIT_BODY" | gh api "repos/$REPO/git/commits" -X POST --input - --jq '.sha')"
  [[ -n "$NEW_COMMIT_SHA" ]] || { echo "commit create failed" >&2; return 1; }

  REF_BODY="$(jq -n --arg sha "$NEW_COMMIT_SHA" '{sha:$sha}')"
  printf '%s' "$REF_BODY" | gh api "repos/$REPO/git/refs/heads/$DEFAULT_BRANCH" -X PATCH --input - >/dev/null
}

# 6. Create the commit and fast-forward the ref. Retry once on PATCH failure
# — typical cause is another push between our GET (step 2) and PATCH which
# leaves the ref non-fast-forward. We re-read the parent state, rebuild the
# tree on the new base, and try again. One retry only.
if ! commit_and_push; then
  PARENT_SHA="$(gh api "repos/$REPO/git/ref/heads/$DEFAULT_BRANCH" --jq '.object.sha')"
  PARENT_TREE_SHA="$(gh api "repos/$REPO/git/commits/$PARENT_SHA" --jq '.tree.sha')"
  TREE_BODY="$(jq -n --arg base "$PARENT_TREE_SHA" --argjson items "$TREE_ITEMS_JSON" \
    '{base_tree:$base, tree:$items}')"
  NEW_TREE_SHA="$(printf '%s' "$TREE_BODY" | gh api "repos/$REPO/git/trees" -X POST --input - --jq '.sha')"
  [[ -n "$NEW_TREE_SHA" ]] || { echo "tree create failed (retry)" >&2; exit 1; }
  commit_and_push
fi
