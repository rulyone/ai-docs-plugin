#!/usr/bin/env bash
# Emit a markdown table listing every theme available in this skill.
#
# One row per `themes/<slug>.md`. Columns: slug, title (H1), palette (every
# hex code found in the .md), and the first bullet under "## Best for".
#
# Used by the `theme` skill's list mode (when a user asks "what themes are
# available?") and by the `create` skill if a user picks "Other" and needs
# a reference of valid slugs.
#
# Bash 3.2 compatible.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
THEMES_DIR="$HERE/../themes"

if [ ! -d "$THEMES_DIR" ]; then
  echo "list-themes: themes directory not found: $THEMES_DIR" >&2
  exit 1
fi

echo "| Slug | Title | Palette | Best for |"
echo "|---|---|---|---|"

for f in "$THEMES_DIR"/*.md; do
  [ -f "$f" ] || continue
  slug="$(basename "$f" .md)"
  title="$(grep -m1 '^# ' "$f" | sed -E 's/^#[[:space:]]+//')"
  palette="$(grep -oE '#[0-9a-fA-F]{6}' "$f" | sort -u | tr '\n' ' ')"
  best="$(awk '
    /^## Best for/ { in_section=1; next }
    in_section && /^## / { exit }
    in_section && /^- / { sub(/^- /, ""); print; exit }
  ' "$f")"
  echo "| $slug | $title | $palette | $best |"
done
