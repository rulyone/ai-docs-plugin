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

# If the source contains mermaid code blocks, pre-render them to inline SVG
# via mmdc (mermaid-cli) before passing the markdown to pandoc. Same pattern
# as build-marp.sh — keeps the build pipeline mermaid-aware for every doc
# type. `--profile report` flows the SVG to the content column instead of
# clipping it to Marp's slide dimensions.
SOURCE_FOR_PANDOC="$INPUT"
PRE_RENDERED=""
# Register cleanup BEFORE invoking render-mermaid-inline.sh — under set -e
# an mmdc/preprocess failure would otherwise exit before any trap was set.
trap 'rm -f "$PRE_RENDERED"' EXIT
if grep -q '^```mermaid' "$INPUT"; then
  # BSD mktemp only substitutes the X-block when it's at the end of the
  # template — `prefix.XXXXXX.md` would return the literal name on
  # macOS and silently collide on the next invocation. Create the file
  # with X's at the end, then rename to add the .md suffix.
  PRE_RENDERED_TMP="$(mktemp "${TMPDIR:-/tmp}/ai-docs-pandoc.XXXXXX")"
  PRE_RENDERED="${PRE_RENDERED_TMP}.md"
  mv "$PRE_RENDERED_TMP" "$PRE_RENDERED"
  "$SCRIPT_DIR/render-mermaid-inline.sh" --profile report "$INPUT" "$PRE_RENDERED"
  SOURCE_FOR_PANDOC="$PRE_RENDERED"
fi

# Inline report.css as a <style> block via pandoc's --include-in-header so the
# rendered .html is fully self-contained (no sibling .css file). Keeps the
# .md+.html pair convention that the publisher relies on, and matches the
# spec's "Inline CSS minimal, at end of <head>" rule for AI-first docs.
HEADER_INCLUDE="$(mktemp)"
LINK_INJECT_TMP=""
trap 'rm -f "$HEADER_INCLUDE" "$LINK_INJECT_TMP" "$PRE_RENDERED"' EXIT
{ printf '<style>\n'; cat "$CSS_SRC"; printf '\n</style>\n'; } > "$HEADER_INCLUDE"

# Pandoc renders to OUTPUT using TPL. The template references slug + alternate link.
pandoc "$SOURCE_FOR_PANDOC" \
  --from markdown --to html5 \
  --standalone \
  --toc --toc-depth=3 \
  --template="$TPL" \
  --include-in-header="$HEADER_INCLUDE" \
  --metadata "title=$(grep -m1 '^# ' "$INPUT" | sed -E 's/^# +//' || echo "$SLUG")" \
  --metadata "slug=$SLUG" \
  -o "$OUTPUT"

# Defensive: ensure the AI-source link is present even if the template was customized.
if ! grep -q 'rel="alternate" type="text/markdown"' "$OUTPUT"; then
  # Assign to LINK_INJECT_TMP so the EXIT trap (set above) cleans it up on
  # awk/mv failure. Otherwise a failed run leaves a stray tmpfile in the
  # system temp dir.
  LINK_INJECT_TMP="$(mktemp)"
  awk -v slug="$SLUG" '
    /<\/head>/ { print "<link rel=\"alternate\" type=\"text/markdown\" href=\"" slug ".md\">"; print; next }
    { print }
  ' "$OUTPUT" > "$LINK_INJECT_TMP" && mv "$LINK_INJECT_TMP" "$OUTPUT"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
