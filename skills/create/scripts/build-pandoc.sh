#!/usr/bin/env bash
# Render a long-form report .md to .html using pandoc with the sidebar-TOC template.
# Usage: build-pandoc.sh <slug>.md
# Output: writes <slug>.html in the same directory; prints absolute path.

set -euo pipefail

INPUT="${1:?usage: build-pandoc.sh <slug>.md}"

case "$INPUT" in
  *.md) ;;
  *) echo "error: input must be a .md file (got: $INPUT)" >&2; exit 1 ;;
esac

OUTPUT="${INPUT%.md}.html"
SLUG="$(basename "${INPUT%.md}")"

# Resolve template + css next to the script.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TPL="$SCRIPT_DIR/../templates/report.html"
CSS_SRC="$SCRIPT_DIR/../templates/report.css"

# Pandoc renders to OUTPUT using TPL. The template references slug + alternate link.
pandoc "$INPUT" \
  --from markdown --to html5 \
  --standalone \
  --toc --toc-depth=3 \
  --template="$TPL" \
  --metadata "title=$(grep -m1 '^# ' "$INPUT" | sed -E 's/^# +//' || echo "$SLUG")" \
  --metadata "slug=$SLUG" \
  -o "$OUTPUT"

# Copy report.css alongside the output (template references it relatively).
cp "$CSS_SRC" "$(dirname "$OUTPUT")/report.css"

# Defensive: ensure the AI-source link is present even if the template was customized.
if ! grep -q 'rel="alternate" type="text/markdown"' "$OUTPUT"; then
  TMP="$(mktemp)"
  awk -v slug="$SLUG" '
    /<\/head>/ { print "<link rel=\"alternate\" type=\"text/markdown\" href=\"" slug ".md\">"; print; next }
    { print }
  ' "$OUTPUT" > "$TMP" && mv "$TMP" "$OUTPUT"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
