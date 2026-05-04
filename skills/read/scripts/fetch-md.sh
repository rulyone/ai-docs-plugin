#!/usr/bin/env bash
# Download a remote .md file to /tmp and print its local path.
# Usage: fetch-md.sh <md-url>
# Output: /tmp/<slug>.md path on stdout

set -euo pipefail

URL="${1:?usage: fetch-md.sh <md-url>}"

SLUG="$(basename "$URL")"
case "$SLUG" in
  *.md) ;;
  *) SLUG="${SLUG}.md" ;;
esac

OUT="/tmp/$SLUG"
curl -fsSL --max-time 30 -o "$OUT" "$URL"
echo "$OUT"
