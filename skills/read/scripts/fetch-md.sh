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
curl -fsSL --max-time 30 -o "$OUT" "$URL"
echo "$OUT"
