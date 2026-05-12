#!/usr/bin/env bash
# Download a remote .md file to /tmp and print its local path.
# Usage: fetch-md.sh <md-url>
# Output: /tmp/<slug>.md path on stdout

set -euo pipefail

URL="${1:?usage: fetch-md.sh <md-url>}"

# Strip query string and fragment before deriving the slug — otherwise URLs like
# https://example.com/q2.md?token=X would produce "/tmp/q2.md?token=X", which
# isn't a valid filename on most filesystems.
CLEAN_URL="${URL%%[\?#]*}"
SLUG="$(basename "$CLEAN_URL")"
case "$SLUG" in
  *.md) ;;
  *) SLUG="${SLUG}.md" ;;
esac

OUT="/tmp/$SLUG"

# Download to a sibling tmpfile and only mv into place on success. Direct
# `curl -o "$OUT"` would leave a partial /tmp/<slug>.md if the transfer
# stalls or fails mid-stream, and a subsequent reader would see truncated
# content. The tmpfile-then-mv pattern keeps "$OUT" either complete or
# unchanged from any prior run.
TMP_DOWNLOAD="$(mktemp -t "ai-docs-fetch.XXXXXX")"
trap 'rm -f "$TMP_DOWNLOAD"' EXIT
curl -fsSL --max-time 30 -o "$TMP_DOWNLOAD" "$URL"
mv "$TMP_DOWNLOAD" "$OUT"
echo "$OUT"
