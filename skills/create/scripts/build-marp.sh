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

# Inject Mermaid client-side rendering if the source contains mermaid code
# blocks. Marp's renderer emits them as <pre><code class="language-mermaid">...
# blocks; mermaid.js loaded from a CDN converts those to rendered SVG at view
# time. CDN load avoids vendoring a 1MB lib for users who don't need it; the
# script is injected only when the source actually uses mermaid.
if grep -q '^```mermaid' "$INPUT"; then
  SCRIPT_TMP="$(mktemp)"
  cat > "$SCRIPT_TMP" <<'JS'
<script type="module">
  import mermaid from "https://cdn.jsdelivr.net/npm/mermaid@10/dist/mermaid.esm.min.mjs";
  document.querySelectorAll("pre code.language-mermaid").forEach((code) => {
    const div = document.createElement("div");
    div.className = "mermaid";
    div.textContent = code.textContent;
    code.closest("pre").replaceWith(div);
  });
  await mermaid.initialize({ startOnLoad: false, theme: "default" });
  await mermaid.run();
</script>
JS
  TMP="$(mktemp)"
  awk -v script_file="$SCRIPT_TMP" '
    /<\/body>/ {
      while ((getline line < script_file) > 0) print line
      close(script_file)
    }
    { print }
  ' "$OUTPUT" > "$TMP" && mv "$TMP" "$OUTPUT"
  rm -f "$SCRIPT_TMP"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
