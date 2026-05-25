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

# Reject absolute and traversal dest paths. Tree paths must be relative to
# the repo root; `..` segments and leading `/` would write outside the
# intended folder structure (or get rejected later with a confusing error).
for dest in "${DESTS[@]}"; do
  case "$dest" in
    /*|../*|*/../*|*/..)
      echo "invalid dest path (no absolute or .. segments): $dest" >&2
      exit 2
      ;;
  esac
done

# Reject duplicate dest paths client-side. The Trees API accepts duplicate
# entries silently (last-wins) which can produce surprising commits.
i=0; n=${#DESTS[@]}
while (( i < n )); do
  j=$((i+1))
  while (( j < n )); do
    if [[ "${DESTS[i]}" == "${DESTS[j]}" ]]; then
      echo "duplicate --pair dest: ${DESTS[i]}" >&2
      exit 2
    fi
    j=$((j+1))
  done
  i=$((i+1))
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

# 2. Parent commit SHA. A 404 here typically means the branch doesn't exist
# yet (empty repo, no initial commit). Surface a clear, actionable message
# instead of bare gh output.
if ! PARENT_SHA="$(gh api "repos/$REPO/git/ref/heads/$DEFAULT_BRANCH" --jq '.object.sha' 2>/dev/null)" || [[ -z "$PARENT_SHA" ]]; then
  echo "error: $REPO has no commits on $DEFAULT_BRANCH (repo appears empty). Push an initial commit (e.g., a README) before publishing." >&2
  exit 1
fi

# 3. Parent tree SHA.
PARENT_TREE_SHA="$(gh api "repos/$REPO/git/commits/$PARENT_SHA" --jq '.tree.sha')"

# 4. Create a blob per file; collect tree items as JSON.
# Stream base64 to a tempfile rather than through `jq --arg`. Argv has a
# hard cap (macOS ARG_MAX ≈ 1MB for argv+env) and ~789K source files
# overflow it once base64-inflated, surfacing as "Argument list too long".
# `--rawfile` reads from disk and bypasses argv entirely.
TREE_ITEMS_JSON='[]'
TMP_B64="$(mktemp "${TMPDIR:-/tmp}/publish-b64.XXXXXX")"
trap 'rm -f "$TMP_B64"' EXIT
n=${#SRCS[@]}
i=0
while (( i < n )); do
  src="${SRCS[i]}"
  dest="${DESTS[i]}"
  b64_encode_file "$src" > "$TMP_B64"

  BLOB_SHA="$(jq -n --rawfile c "$TMP_B64" '{content:$c, encoding:"base64"}' \
    | gh api "repos/$REPO/git/blobs" -X POST --input - --jq '.sha')"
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

# 6+7. Create the commit and fast-forward the ref. Retry once if the PATCH
# fails — typical cause is another push between our GET (step 2) and PATCH
# (step 7), which leaves the ref non-fast-forward. We re-read the parent
# state, rebuild the tree on the new base (blobs are still valid), and try
# again. One retry only.
if ! commit_and_push; then
  PARENT_SHA="$(gh api "repos/$REPO/git/ref/heads/$DEFAULT_BRANCH" --jq '.object.sha')"
  PARENT_TREE_SHA="$(gh api "repos/$REPO/git/commits/$PARENT_SHA" --jq '.tree.sha')"
  TREE_BODY="$(jq -n --arg base "$PARENT_TREE_SHA" --argjson items "$TREE_ITEMS_JSON" \
    '{base_tree:$base, tree:$items}')"
  NEW_TREE_SHA="$(printf '%s' "$TREE_BODY" | gh api "repos/$REPO/git/trees" -X POST --input - --jq '.sha')"
  [[ -n "$NEW_TREE_SHA" ]] || { echo "tree create failed (retry)" >&2; exit 1; }
  commit_and_push
fi
