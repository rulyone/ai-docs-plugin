#!/usr/bin/env bash
# Apply (or strip) a visual theme on a built ai-docs .html file. Writes ONLY
# to the .html; never touches the sibling .md (which is source-of-truth).
#
# Usage:
#   apply-theme.sh <html-path> <theme-slug>   # apply theme
#   apply-theme.sh <html-path> --strip        # remove any theme
#
# Behavior:
#   - Idempotent: re-applying the same theme yields one marker + one style block.
#   - Swap: applying a different theme cleanly replaces the prior marker + block.
#   - Strip: removes both with no replacement.
#   - Refuses to act on an .html without a </head> tag (would otherwise force
#     us to either append at EOF or silently corrupt the document).
#
# Sidecar contract — two artefacts injected immediately before </head>:
#   <!-- ai-docs-theme: <slug> -->
#   <style data-ai-docs-theme="<slug>">… per-theme + mermaid overrides …</style>
# The builder (agents/ai-docs-builder.md) scrapes the marker on iteration so a
# rebuild preserves the active theme without re-asking the user.
#
# Bash 3.2 compatible.

set -euo pipefail

usage() {
  echo "usage: apply-theme.sh <html-path> <theme-slug|--strip>" >&2
}

if [ "$#" -lt 2 ]; then
  usage
  exit 1
fi

HTML="$1"
SLUG="$2"

HERE="$(cd "$(dirname "$0")" && pwd)"
THEMES_DIR="$HERE/../themes"
TEMPLATES_DIR="$HERE/../templates"
MERMAID_TPL="$TEMPLATES_DIR/mermaid-overrides.css.tpl"

# Validate HTML exists.
if [ ! -f "$HTML" ]; then
  echo "apply-theme: file not found: $HTML" >&2
  exit 1
fi

# Refuse files with no </head> — we'd have no safe injection point.
if ! grep -q '</head>' "$HTML"; then
  echo "apply-theme: $HTML has no </head> tag — refusing to inject (would corrupt the document)" >&2
  exit 1
fi

# Allocate tmpfiles up front so a single trap handles cleanup.
TMP_STRIP="$(mktemp -t ai-docs-theme.XXXXXX)"
PAYLOAD="$(mktemp -t ai-docs-theme.XXXXXX)"
TMP_INJECT="$(mktemp -t ai-docs-theme.XXXXXX)"
SED_SCRIPT="$(mktemp -t ai-docs-theme.XXXXXX)"
RESOLVED_CSS="$(mktemp -t ai-docs-theme.XXXXXX)"
trap 'rm -f "$TMP_STRIP" "$PAYLOAD" "$TMP_INJECT" "$SED_SCRIPT" "$RESOLVED_CSS"' EXIT

# Step 1 — strip prior marker + style block (runs on every invocation, including
# --strip and the apply path; keeps the script idempotent and swap-safe).
awk '
  BEGIN { in_block = 0 }
  in_block && /<\/style>/ { in_block = 0; next }
  in_block { next }
  /<!-- ai-docs-theme: [A-Za-z0-9_-]+ -->/ { next }
  /<style data-ai-docs-theme=/ { in_block = 1; next }
  { print }
' "$HTML" > "$TMP_STRIP" && mv "$TMP_STRIP" "$HTML"

# --strip path stops here.
if [ "$SLUG" = "--strip" ]; then
  exit 0
fi

# Strip mmdc classDef-derived inline style attrs from SVG shape tags. mmdc
# compiles user-authored `classDef NAME fill:#hex` directives into BOTH an
# embedded <style> rule scoped to #my-svg AND an inline style="..." attr
# with !important on each rect/circle/path. Inline !important sits at the
# apex of the CSS cascade — beats every selector our theme can write. The
# embedded CSS rule still loses to our higher-specificity override and is
# left alone; stripping just the inline form lets the theme own the palette
# uniformly. Trade-off: --strip (later) can't restore the inline styles, so
# fully un-theming a deck requires a fresh build from .md (which the
# builder does naturally on iteration). Runs ONLY on apply, not on --strip,
# so a no-op un-theme doesn't destroy user-authored inline styling.
sed -E -e 's/ style="[^"]*fill:[^"]*!important[^"]*"//g' \
       -e 's/ style="[^"]*!important[^"]*fill:[^"]*"//g' \
       "$HTML" > "$TMP_INJECT" && mv "$TMP_INJECT" "$HTML"

# Apply path: validate theme.
THEME_CSS="$THEMES_DIR/$SLUG.css"
if [ ! -f "$THEME_CSS" ]; then
  echo "apply-theme: unknown theme: $SLUG" >&2
  echo "valid themes:" >&2
  for f in "$THEMES_DIR"/*.css; do
    [ -f "$f" ] || continue
    echo "  - $(basename "$f" .css)" >&2
  done
  exit 1
fi

if [ ! -f "$MERMAID_TPL" ]; then
  echo "apply-theme: missing mermaid override template: $MERMAID_TPL" >&2
  exit 1
fi

# Resolve every var(--NAME) reference to its literal value from theme.css.
# Reason: SVG `fill` and `stroke` inside Marp's <foreignObject> boundary
# does not consume CSS custom properties reliably — the mermaid nodes ship
# with their default (browser-fallback) fill even when our override
# selector wins on specificity. Baking the literal hex here sidesteps the
# var() resolution layer entirely. Theme files keep var() in their source
# for maintainability.
#
# Build a sed script: one `s/var(--NAME)/VALUE/g` line per declaration in
# theme.css. Then pipe theme.css + mermaid template through it. Values are
# hex codes / rgba(...) — none contain sed metachars beyond `&`, which we
# escape defensively.
sed -nE 's@^[[:space:]]*--([a-zA-Z0-9_-]+)[[:space:]]*:[[:space:]]*([^;]+);.*@\1|\2@p' \
  "$THEME_CSS" \
  | while IFS='|' read -r name value; do
      # Trim trailing whitespace from value.
      value="${value%"${value##*[![:space:]]}"}"
      # Escape sed replacement metachars: \, &, and the @ delimiter.
      esc="$(printf '%s' "$value" | sed -e 's/\\/\\\\/g' -e 's/&/\\&/g' -e 's/@/\\@/g')"
      printf 's@var(--%s)@%s@g\n' "$name" "$esc"
    done > "$SED_SCRIPT"

# Apply the substitutions to theme.css + mermaid template in one stream.
{
  cat "$THEME_CSS"
  cat "$MERMAID_TPL"
} | sed -f "$SED_SCRIPT" > "$RESOLVED_CSS"

# Build the injection payload.
{
  echo "<!-- ai-docs-theme: $SLUG -->"
  echo "<style data-ai-docs-theme=\"$SLUG\">"
  cat "$RESOLVED_CSS"
  echo "</style>"
} > "$PAYLOAD"

# Step 2 — inject before </head>.
awk -v payload="$PAYLOAD" '
  /<\/head>/ && !injected {
    while ((getline line < payload) > 0) print line
    close(payload)
    injected = 1
  }
  { print }
' "$HTML" > "$TMP_INJECT" && mv "$TMP_INJECT" "$HTML"
