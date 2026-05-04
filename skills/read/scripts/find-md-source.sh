#!/usr/bin/env bash
# Extract the <link rel="alternate" type="text/markdown" href="..."> from a remote HTML.
# Usage: find-md-source.sh <url>
# Output: absolute .md URL on stdout, or the literal string "no-hint" if none found.

set -euo pipefail

URL="${1:?usage: find-md-source.sh <url>}"

# Fetch only the first 10 KB — the <head> is invariably within the first few KB.
HTML="$(curl -fsSL --max-time 10 "$URL" | head -c 10000 || true)"

# Match: <link ... rel="alternate" ... type="text/markdown" ... href="VALUE">
# Order of attributes inside <link> isn't guaranteed; permit any order.
HREF="$(printf '%s' "$HTML" \
  | tr -d '\n' \
  | grep -oE '<link[^>]*rel="alternate"[^>]*type="text/markdown"[^>]*href="[^"]+"|<link[^>]*type="text/markdown"[^>]*rel="alternate"[^>]*href="[^"]+"|<link[^>]*href="[^"]+"[^>]*rel="alternate"[^>]*type="text/markdown"' \
  | grep -oE 'href="[^"]+"' \
  | head -1 \
  | sed -E 's/^href="([^"]+)"$/\1/' \
  || true)"

if [[ -z "$HREF" ]]; then
  echo "no-hint"
  exit 0
fi

# Resolve relative → absolute against URL.
if [[ "$HREF" =~ ^https?:// ]]; then
  echo "$HREF"
  exit 0
fi

# Strip the trailing filename from URL, append HREF.
BASE="${URL%/*}"
echo "${BASE}/${HREF}"
