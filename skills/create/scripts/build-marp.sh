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
HERE="$(cd "$(dirname "$0")" && pwd)"

# If the source contains mermaid code blocks, pre-render them to inline SVG via
# mmdc (mermaid-cli) before passing the markdown to marp-cli. This is build-
# time rendering — the resulting HTML contains plain <svg>...</svg> elements
# that Marp passes through (with --html). View-time rendering was tried first
# but lost: Marp wraps fenced code blocks in <pre is="marp-pre"> custom
# elements with auto-scaling, and a client-side bootstrap that replaced those
# elements ended up fighting Marp's bespoke runtime — diagrams didn't render
# and slide-nav arrows broke. mmdc's first run downloads Chromium (~150MB,
# cached after); subsequent renders are fast.
SOURCE_FOR_MARP="$INPUT"
TMP_PROCESSED=""
# Register cleanup BEFORE invoking render-mermaid-inline.sh — under set -e
# an mmdc/preprocess failure would otherwise exit before any trap was set.
trap 'rm -f "$TMP_PROCESSED"' EXIT
if grep -q '^```mermaid' "$INPUT"; then
  # BSD mktemp only substitutes the X-block when it's at the end of the
  # template — `prefix.XXXXXX.md` would return the literal name on
  # macOS and silently collide on the next invocation. Create the file
  # with X's at the end, then rename to add the .md suffix that marp-cli
  # wants (it sniffs file extension to choose the parser).
  TMP_PROCESSED_RAW="$(mktemp "${TMPDIR:-/tmp}/ai-docs-marp.XXXXXX")"
  TMP_PROCESSED="${TMP_PROCESSED_RAW}.md"
  mv "$TMP_PROCESSED_RAW" "$TMP_PROCESSED"
  "$HERE/render-mermaid-inline.sh" --profile deck "$INPUT" "$TMP_PROCESSED"
  SOURCE_FOR_MARP="$TMP_PROCESSED"
fi

npx --yes @marp-team/marp-cli@latest "$SOURCE_FOR_MARP" --html -o "$OUTPUT"

# Ensure the AI-source link is present (marp does not inject this by default).
if ! grep -q 'rel="alternate" type="text/markdown"' "$OUTPUT"; then
  # Insert the link before </head>. Trap guarantees the staging tmpfile is
  # removed even if awk or mv fails — otherwise a failed run leaves a stray
  # tmpfile under the system temp dir.
  TMP="$(mktemp)"
  trap 'rm -f "$TMP" "$TMP_PROCESSED"' EXIT
  awk -v slug="$SLUG" '
    /<\/head>/ { print "<link rel=\"alternate\" type=\"text/markdown\" href=\"" slug ".md\">"; print; next }
    { print }
  ' "$OUTPUT" > "$TMP" && mv "$TMP" "$OUTPUT"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
