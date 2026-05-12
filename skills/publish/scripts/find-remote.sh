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

# Single recursive tree fetch. Matches basenames that start with `<slug>.`
# (e.g. q2.html, q2.md). The earlier `<slug>-` arm (for sibling discovery
# like q2-followup) was dropped because (a) no caller used it, and (b) it
# created a false-positive when one slug is a prefix of another with `-`
# separator: slug `q2` matched `q2-summary.{md,html}`, slug
# `architecture-of-a-day` matched `architecture-of-a-day-minimal.{md,html}`,
# etc. The classification rule in unpublish/SKILL.md ("3+ hits → ambiguous")
# would then trip the prompt-disambiguation path even though the prefix-
# matched files belong to a different doc entirely. Reintroduce the
# `<slug>-` arm only when a real sibling-discovery use case lands, and
# gate it behind an explicit flag (`--include-siblings`).
# Pass slug via `jq --arg` (not string interpolation) so slugs containing `"` or
# `\` don't break the jq filter. `gh api ... --jq` doesn't support --arg, so we
# pipe through jq locally instead. set -o pipefail (top of script) preserves
# gh's exit status across the pipe.
gh api "repos/$REPO/git/trees/HEAD?recursive=1" \
  | jq -r --arg slug "$SLUG" '
      .tree[]
      | select(.type == "blob")
      | select(.path | split("/") | last | startswith($slug + "."))
      | [.path, .sha]
      | @tsv
    '
