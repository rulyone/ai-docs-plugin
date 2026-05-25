#!/usr/bin/env bash
# Print the active theme slug of a built ai-docs .html file, or nothing if
# unthemed. Used by the builder on iteration to preserve the active theme
# across rebuilds.
#
# Usage: get-theme.sh <html-path>
# Output: theme slug to stdout (or empty if no marker). Always exits 0
# when the file exists — "no marker" is not an error.
#
# Bash 3.2 compatible.

set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "usage: get-theme.sh <html-path>" >&2
  exit 1
fi

HTML="$1"

if [ ! -f "$HTML" ]; then
  echo "get-theme: file not found: $HTML" >&2
  exit 1
fi

# Extract <slug> from `<!-- ai-docs-theme: <slug> -->`. If absent, print
# nothing and exit 0.
grep -oE '<!--[[:space:]]*ai-docs-theme:[[:space:]]*[A-Za-z0-9_-]+' "$HTML" \
  | head -1 \
  | sed -E 's/.*ai-docs-theme:[[:space:]]*([A-Za-z0-9_-]+).*/\1/' \
  || true
