#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/theme/scripts/apply-theme.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Build a minimal fixture: deck.html (the artifact apply-theme acts on) +
# deck.md (sibling, never touched). The HTML matches the shape a build script
# emits: opening + a <head> + closing tags. The marker/style block goes BEFORE
# </head>, so a working script must position itself there.
make_fixture() {
  cat > deck.html <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Test</title>
<link rel="alternate" type="text/markdown" href="deck.md">
<style>section { background: #fff; }</style>
</head>
<body>
<section><h1>Slide</h1></section>
</body>
</html>
HTML
  cat > deck.md <<'MD'
---
marp: true
---
# Slide
MD
}

# Hash a file's bytes — used to assert .md sibling is byte-for-byte unchanged.
md5_of() {
  md5 -q "$1" 2>/dev/null || md5sum "$1" | awk '{print $1}'
}

@test "applies a theme: writes one marker + one style block, .md untouched" {
  make_fixture
  local md_before; md_before="$(md5_of deck.md)"

  run "$SCRIPT" deck.html forest-canopy
  [ "$status" -eq 0 ]

  # Exactly one marker line.
  [ "$(grep -c '<!-- ai-docs-theme: forest-canopy -->' deck.html)" -eq 1 ]
  # Exactly one style block attributed to this skill.
  [ "$(grep -c '<style data-ai-docs-theme=' deck.html)" -eq 1 ]
  # The style block carries the per-theme CSS (forest-canopy uses #2d4a2b).
  grep -q '#2d4a2b' deck.html
  # And the shared mermaid override template (any sentinel selector).
  grep -q 'svg#my-svg' deck.html

  # .md sibling is byte-for-byte unchanged.
  local md_after; md_after="$(md5_of deck.md)"
  [ "$md_before" = "$md_after" ]
}

@test "idempotent: re-applying the same theme yields one marker + one block" {
  make_fixture
  "$SCRIPT" deck.html forest-canopy
  "$SCRIPT" deck.html forest-canopy

  [ "$(grep -c '<!-- ai-docs-theme: forest-canopy -->' deck.html)" -eq 1 ]
  [ "$(grep -c '<style data-ai-docs-theme=' deck.html)" -eq 1 ]
}

@test "swap: applying a different theme replaces the prior marker + block" {
  make_fixture
  "$SCRIPT" deck.html forest-canopy
  run "$SCRIPT" deck.html midnight-galaxy
  [ "$status" -eq 0 ]

  # Old marker gone.
  [ "$(grep -c '<!-- ai-docs-theme: forest-canopy -->' deck.html)" -eq 0 ]
  # New marker present, exactly once.
  [ "$(grep -c '<!-- ai-docs-theme: midnight-galaxy -->' deck.html)" -eq 1 ]
  # Exactly one style block — for the new theme.
  [ "$(grep -c '<style data-ai-docs-theme=' deck.html)" -eq 1 ]
  grep -q 'data-ai-docs-theme="midnight-galaxy"' deck.html

  # New theme's distinctive color present, old theme's absent.
  grep -q '#0b1026' deck.html
  [ "$(grep -c '#2d4a2b' deck.html)" -eq 0 ]
}

@test "--strip removes the marker and the style block entirely" {
  make_fixture
  "$SCRIPT" deck.html forest-canopy
  run "$SCRIPT" deck.html --strip
  [ "$status" -eq 0 ]

  [ "$(grep -c 'ai-docs-theme:' deck.html)" -eq 0 ]
  [ "$(grep -c 'data-ai-docs-theme=' deck.html)" -eq 0 ]
  # </head> still present — script didn't corrupt the document.
  grep -q '</head>' deck.html
}

@test "--strip on already-clean html is a no-op (exit 0)" {
  make_fixture
  run "$SCRIPT" deck.html --strip
  [ "$status" -eq 0 ]
  # File still parses as html and </head> still present.
  grep -q '</head>' deck.html
}

@test "missing html exits non-zero with stderr message" {
  run "$SCRIPT" /nonexistent.html forest-canopy
  [ "$status" -ne 0 ]
  [[ "$output" == *"not found"* || "$output" == *"no such"* || "$output" == *"missing"* ]]
}

@test "unknown theme slug exits non-zero and lists valid themes in stderr" {
  make_fixture
  run "$SCRIPT" deck.html totally-fake-theme
  [ "$status" -ne 0 ]
  # Stderr should hint at valid themes — at minimum naming the one we have.
  [[ "$output" == *"forest-canopy"* || "$output" == *"unknown theme"* ]]
}

@test "marker and style block sit BEFORE </head>" {
  make_fixture
  "$SCRIPT" deck.html forest-canopy

  local marker_line head_close_line style_line
  marker_line="$(grep -n '<!-- ai-docs-theme:' deck.html | head -1 | cut -d: -f1)"
  style_line="$(grep -n '<style data-ai-docs-theme=' deck.html | head -1 | cut -d: -f1)"
  head_close_line="$(grep -n '</head>' deck.html | head -1 | cut -d: -f1)"

  [ -n "$marker_line" ]
  [ -n "$style_line" ]
  [ -n "$head_close_line" ]
  [ "$marker_line" -lt "$head_close_line" ]
  [ "$style_line" -lt "$head_close_line" ]
}

@test ".md sibling md5 invariant across apply, swap, and strip" {
  make_fixture
  local md_before; md_before="$(md5_of deck.md)"

  "$SCRIPT" deck.html forest-canopy
  [ "$(md5_of deck.md)" = "$md_before" ]
  "$SCRIPT" deck.html midnight-galaxy
  [ "$(md5_of deck.md)" = "$md_before" ]
  "$SCRIPT" deck.html --strip
  [ "$(md5_of deck.md)" = "$md_before" ]
}

@test "rejects html with no </head> (refuses to corrupt)" {
  # An html file without a closing </head> would otherwise force the script
  # to either append at EOF (silently wrong) or write a malformed file.
  # The contract: refuse outright.
  echo "<html><body>no head</body></html>" > broken.html
  run "$SCRIPT" broken.html forest-canopy
  [ "$status" -ne 0 ]
}

@test "fails with usage when args are missing" {
  run "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage"* || "$output" == *"Usage"* ]]

  echo "x" > deck.html
  run "$SCRIPT" deck.html
  [ "$status" -ne 0 ]
}

@test "apply resolves var(--theme-*) refs to literal hex (no var() leakage)" {
  # Why: SVG `fill` across Marp's <foreignObject> boundary does not reliably
  # consume CSS custom properties — observed live, the mermaid nodes rendered
  # with their default fill (browser fallback to black/currentColor) even
  # though the override selector won on specificity. Baking the literal hex
  # at apply time sidesteps the issue entirely. Theme files keep var()
  # syntax for human maintainability; resolution happens here.
  make_fixture
  run "$SCRIPT" deck.html forest-canopy
  [ "$status" -eq 0 ]

  # No theme var() references should leak into the injected block — they
  # would resolve invalidly inside the SVG and the mermaid fill goes black.
  [ "$(grep -cE 'var\(--theme-(bg|fg|accent|muted|rule|code-bg)\)' deck.html)" -eq 0 ]
  # mermaid-section-N tokens also get resolved.
  [ "$(grep -cE 'var\(--mermaid-section-[0-9]+\)' deck.html)" -eq 0 ]

  # Literal forest-canopy hex must land at the resolved positions.
  grep -q 'fill: #faf9f6 !important' deck.html
  grep -q 'stroke: #2d4a2b !important' deck.html
}

@test "resolved var values use the swapped theme's palette after a swap" {
  make_fixture
  "$SCRIPT" deck.html forest-canopy
  "$SCRIPT" deck.html midnight-galaxy
  # No forest-canopy palette residue.
  [ "$(grep -c '#faf9f6' deck.html)" -eq 0 ]
  [ "$(grep -c '#2d4a2b' deck.html)" -eq 0 ]
  # Midnight-galaxy palette is resolved.
  grep -q 'fill: #0b1026 !important' deck.html
  grep -q 'stroke: #e8eaf6 !important' deck.html
}

@test "apply strips mmdc classDef-derived inline styles so theme drives color" {
  # mmdc compiles user-authored `classDef X fill:#hex` directives into BOTH
  # an embedded <style> rule scoped to #my-svg AND an inline style attribute
  # on each rect/circle/path with !important on the fill/stroke. Inline
  # !important is the apex of CSS specificity — beats every theme override
  # regardless of selector. Result: classDef-styled nodes keep the user's
  # palette while the rest of the deck recolors, producing visible-text-on-
  # near-invisible-box contrast failures (observed live, midnight-galaxy
  # theme + life-deck slide 10 "Tensions we live inside"). Stripping the
  # inline form lets the theme own the palette uniformly; the embedded CSS
  # rule loses to our higher-specificity override (section svg#my-svg ...)
  # so it stays.
  cat > deck.html <<'HTML'
<!doctype html><html><head><title>x</title></head><body>
<section>
<svg id="my-svg" class="flowchart">
  <g class="node default pole">
    <rect class="basic label-container" style="fill:#f9fafb !important;stroke:#6b7280 !important;stroke-width:2px !important" x="0" y="0" width="50" height="20"/>
  </g>
  <g class="node default start">
    <rect class="basic label-container" style="fill:#e8f4ff !important;stroke:#3b82f6 !important;stroke-width:2px !important" x="0" y="0" width="50" height="20"/>
  </g>
</svg>
</section>
</body></html>
HTML
  run "$SCRIPT" deck.html forest-canopy
  [ "$status" -eq 0 ]
  # Inline fill/stroke !important attrs gone. Note: `! grep` bypasses
  # set -e — use the count-eq-0 form so the assert actually fires.
  [ "$(grep -c 'style="fill:#f9fafb' deck.html)" -eq 0 ]
  [ "$(grep -c 'style="fill:#e8f4ff' deck.html)" -eq 0 ]
  # Rects themselves preserved (we strip the style attr, not the rect).
  [ "$(grep -c '<rect class="basic label-container"' deck.html)" -eq 2 ]
}

@test "inline style strip does NOT touch non-fill !important style attributes" {
  # Some Marp / mmdc inline styles set stroke-width or stroke-dasharray
  # without a fill — those are presentational and orthogonal to theme color.
  # Make sure we only strip fill-bearing inline !important blocks.
  cat > deck.html <<'HTML'
<!doctype html><html><head><title>x</title></head><body>
<section>
<svg id="my-svg">
  <line class="actor-line" style="stroke-width: 1; stroke-dasharray: 1, 0;"/>
</svg>
</section>
</body></html>
HTML
  "$SCRIPT" deck.html forest-canopy
  [ "$(grep -c 'stroke-width: 1' deck.html)" -ge 1 ]
  [ "$(grep -c 'stroke-dasharray: 1' deck.html)" -ge 1 ]
}
