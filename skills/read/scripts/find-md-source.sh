#!/usr/bin/env bash
# Extract the <link rel="alternate" type="text/markdown" href="..."> from a remote HTML.
# Usage: find-md-source.sh <url>
# Output: one of:
#   - absolute .md URL on stdout (same-origin, safe to fetch)
#   - "no-hint" if the page has no alternate-markdown link
#   - "cross-origin" if the alternate href points to a different origin than the source URL
#     (refused for security: a hostile page could otherwise direct us to fetch an
#     attacker-controlled .md payload that the main agent would then read as trusted content)

set -euo pipefail

URL="${1:?usage: find-md-source.sh <url>}"

# Extract scheme://host[:port] from an http(s) URL. Empty for non-http(s).
origin_of() {
  local u="$1"
  printf '%s' "$u" | sed -nE 's|^(https?://[^/]+).*|\1|p'
}

URL_ORIGIN="$(origin_of "$URL")"
if [[ -z "$URL_ORIGIN" ]]; then
  echo "no-hint"
  exit 0
fi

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

# Resolve relative → absolute against URL, then enforce same-origin.
if [[ "$HREF" =~ ^https?:// ]]; then
  HREF_ORIGIN="$(origin_of "$HREF")"
  if [[ "$URL_ORIGIN" != "$HREF_ORIGIN" ]]; then
    echo "cross-origin"
    exit 0
  fi
  echo "$HREF"
  exit 0
fi

# Protocol-relative (//host/path) — treat as cross-origin unless host matches.
if [[ "$HREF" == //* ]]; then
  HREF_ORIGIN="$(origin_of "https:$HREF")"
  if [[ "$URL_ORIGIN" != "$HREF_ORIGIN" ]]; then
    echo "cross-origin"
    exit 0
  fi
  echo "https:$HREF"
  exit 0
fi

# Root-relative (/path) — resolve against origin; same-origin by construction.
if [[ "$HREF" == /* ]]; then
  echo "${URL_ORIGIN}${HREF}"
  exit 0
fi

# Path-relative (no leading /, no scheme) — resolve against URL's parent path; same-origin.
BASE="${URL%/*}"
echo "${BASE}/${HREF}"
