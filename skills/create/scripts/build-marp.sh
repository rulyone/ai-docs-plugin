#!/usr/bin/env bash
# Render a MARP markdown file to HTML using marp-cli (via npx, no global install).
# Usage: build-marp.sh <slug>.md
# Output: writes <slug>.html in the same directory; prints absolute path.

set -euo pipefail

INPUT="${1:?usage: build-marp.sh <slug>.md}"

case "$INPUT" in
  *.md) ;;
  *) echo "error: input must be a .md file (got: $INPUT)" >&2; exit 1 ;;
esac

OUTPUT="${INPUT%.md}.html"
SLUG="$(basename "${INPUT%.md}")"

npx --yes @marp-team/marp-cli@latest "$INPUT" --html -o "$OUTPUT"

# Ensure the AI-source link is present (marp does not inject this by default).
if ! grep -q 'rel="alternate" type="text/markdown"' "$OUTPUT"; then
  # Insert the link before </head>
  TMP="$(mktemp)"
  awk -v slug="$SLUG" '
    /<\/head>/ { print "<link rel=\"alternate\" type=\"text/markdown\" href=\"" slug ".md\">"; print; next }
    { print }
  ' "$OUTPUT" > "$TMP" && mv "$TMP" "$OUTPUT"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
