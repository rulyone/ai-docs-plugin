#!/usr/bin/env bash
# PUT a single local file to the user's repo via gh api Contents endpoint.
# Auto-detects create vs update by GETting the existing file's SHA first.
# Usage: publish.sh --repo <owner>/<repo> --src <local-path> --dest <remote-path> --message <commit-msg>
# Exits 0 on success.

set -euo pipefail

REPO=""
SRC=""
DEST=""
MSG=""

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --src) SRC="$2"; shift 2 ;;
    --dest) DEST="$2"; shift 2 ;;
    --message) MSG="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$SRC" && -n "$DEST" && -n "$MSG" ]] \
  || { echo "all of --repo --src --dest --message required" >&2; exit 2; }

[[ -f "$SRC" ]] || { echo "src not found: $SRC" >&2; exit 1; }

# base64-encode without line wrapping (BSD vs GNU base64).
case "$(uname)" in
  Darwin) B64="$(base64 < "$SRC" | tr -d '\n')" ;;
  *) B64="$(base64 -w0 < "$SRC")" ;;
esac

# Get the existing SHA (empty if the file doesn't exist; suppress 404 errors).
EXISTING_SHA="$(gh api "repos/$REPO/contents/$DEST" --jq '.sha' 2>/dev/null || true)"

if [[ -n "$EXISTING_SHA" ]]; then
  gh api "repos/$REPO/contents/$DEST" -X PUT \
    -f "message=$MSG" \
    -f "content=$B64" \
    -f "sha=$EXISTING_SHA" >/dev/null
else
  gh api "repos/$REPO/contents/$DEST" -X PUT \
    -f "message=$MSG" \
    -f "content=$B64" >/dev/null
fi
