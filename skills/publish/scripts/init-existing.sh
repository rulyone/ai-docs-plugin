#!/usr/bin/env bash
# Write a config.json for an existing GitHub repo (no repo create, no Pages enable).
# Caller is responsible for verifying the repo is reachable + detecting visibility
# via `gh api` before invoking this script.
#
# Usage: init-existing.sh --owner <owner> --repo <name> --visibility public|private
# Writes to the path resolved by _config.sh. Exits 0 on success.

set -euo pipefail

OWNER=""
REPO=""
VISIBILITY=""
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --owner) OWNER="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --visibility) VISIBILITY="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$OWNER" && -n "$REPO" && -n "$VISIBILITY" ]] \
  || { echo "--owner, --repo, --visibility all required" >&2; exit 2; }

case "$VISIBILITY" in
  public|private) ;;
  *) echo "--visibility must be 'public' or 'private' (got: $VISIBILITY)" >&2; exit 2 ;;
esac

CONFIG_JSON="$(cat <<JSON
{
  "provider": "github-pages",
  "repo": "$OWNER/$REPO",
  "visibility": "$VISIBILITY",
  "default_folders": {
    "deck": "decks",
    "report": "reports",
    "general": "docs"
  }
}
JSON
)"

echo "$CONFIG_JSON" | "$SCRIPT_DIR/_config.sh" write
echo "Config saved at: $("$SCRIPT_DIR/_config.sh" path)"
