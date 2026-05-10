#!/usr/bin/env bash
# Search the user's repo for files whose basename starts with <slug>. Print path<TAB>sha per line.
# Usage: find-remote.sh --repo <owner>/<repo> --slug <slug>

set -euo pipefail

REPO=""
SLUG=""

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --slug) SLUG="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$SLUG" ]] || { echo "--repo and --slug required" >&2; exit 2; }

# Single recursive tree fetch. Matches `<slug>.` (e.g. q2.html, q2.md) and `<slug>-`
# (e.g. q2-followup.md) so callers can find both the canonical pair and any siblings.
# Pass slug via `jq --arg` (not string interpolation) so slugs containing `"` or
# `\` don't break the jq filter. `gh api ... --jq` doesn't support --arg, so we
# pipe through jq locally instead. set -o pipefail (top of script) preserves
# gh's exit status across the pipe.
gh api "repos/$REPO/git/trees/HEAD?recursive=1" \
  | jq -r --arg slug "$SLUG" '
      .tree[]
      | select(.type == "blob")
      | select(
          (.path | split("/") | last | startswith($slug + "."))
          or (.path | split("/") | last | startswith($slug + "-"))
        )
      | [.path, .sha]
      | @tsv
    '
