#!/usr/bin/env bats
# End-to-end coverage for the theme pipeline. Apply-theme + per-theme CSS +
# shared mermaid override template all interact in one test; the upstream
# unit tests verify each piece in isolation, this one verifies they compose.

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/theme/scripts/apply-theme.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Build a fixture HTML mirroring the shape build-marp.sh emits in a real run
# (life-deck.html being the canonical example): multiple <svg id="my-svg">
# blocks covering flowchart, sequence, and mindmap shapes. Embedded <style>
# blocks + inline fill= attrs mirror mmdc output and exercise the override
# specificity strategy (section svg#my-svg ...).
make_multi_diagram_fixture() {
  cat > deck.html <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Test Deck</title>
<link rel="alternate" type="text/markdown" href="deck.md">
<style>section { background: #fff; }</style>
</head>
<body>

<section><h1>Flowchart slide</h1>
  <svg id="my-svg" class="flowchart" viewBox="0 0 100 100">
    <style>#my-svg .node rect { fill: #ECECFF; stroke: #9370DB; }
    #my-svg .start>*{fill:#e8f4ff !important;stroke:#3b82f6 !important;}</style>
    <g class="node default start">
      <rect width="50" height="20"/>
      <text class="nodeLabel">A</text>
    </g>
    <path class="edgePath path"/>
    <g class="cluster"><rect/></g>
  </svg>
</section>

<section><h1>Sequence slide</h1>
  <svg id="my-svg" class="sequenceDiagram" viewBox="0 0 100 100">
    <rect fill="#eaeaea" stroke="#666" class="actor actor-top"/>
    <line class="actor-line" stroke="#666"/>
    <line class="messageLine0" stroke="#333"/>
    <text class="messageText">hello</text>
    <text class="noteText">note</text>
  </svg>
</section>

<section><h1>Mindmap slide</h1>
  <svg id="my-svg" class="mindmapDiagram" viewBox="0 0 100 100">
    <style>#my-svg .section--1 rect{fill:hsl(240,100%,76%);}</style>
    <g class="section-0"><rect width="80" height="20"/></g>
    <g class="section--1"><rect width="80" height="20"/></g>
    <g class="section--2"><rect width="80" height="20"/></g>
  </svg>
</section>

</body>
</html>
HTML
  cat > deck.md <<'MD'
---
marp: true
---
# Test
MD
}

@test "every mermaid override category lands in the final HTML" {
  make_multi_diagram_fixture
  run "$SCRIPT" deck.html forest-canopy
  [ "$status" -eq 0 ]

  # Flowchart node fills + strokes
  grep -q 'section svg#my-svg .node rect' deck.html
  grep -q 'section svg#my-svg .node polygon' deck.html

  # Node text
  grep -q 'section svg#my-svg .nodeLabel' deck.html

  # Edges + arrowheads
  grep -q 'section svg#my-svg .edgePath path' deck.html
  grep -q 'section svg#my-svg .marker' deck.html

  # Cluster (subgraph) backgrounds
  grep -q 'section svg#my-svg .cluster rect' deck.html

  # Sequence: actor + line + messageText
  grep -q 'section svg#my-svg rect.actor' deck.html
  grep -q 'section svg#my-svg line.messageLine0' deck.html
  grep -q 'section svg#my-svg .messageText' deck.html
  # Actor LABEL text: must target tspan (mmdc paints actor>tspan black).
  grep -q 'section svg#my-svg text.actor tspan' deck.html
  # Sequence notes (mmdc paints #fff5ad yellow by default).
  grep -q 'section svg#my-svg .note' deck.html
  grep -q 'section svg#my-svg rect.note' deck.html
  # Activation boxes (mmdc paints #f4f4f4).
  grep -q 'section svg#my-svg .activation0' deck.html
  # Arrowhead markers.
  grep -q 'arrowhead' deck.html

  # Mindmap rotating sections — both class shapes (.section-N and .section--N)
  grep -q 'section svg#my-svg .section-0' deck.html
  grep -q 'section svg#my-svg .section--1' deck.html

  # Body-level fallback selectors (general/report HTML)
  grep -q 'body svg#my-svg' deck.html

  # !important on the load-bearing overrides — values are RESOLVED to
  # literal hex (apply-theme.sh inlines var() to sidestep an SVG-fill
  # vs CSS-custom-property quirk inside Marp's <foreignObject>).
  grep -qE 'fill:[[:space:]]*#[a-fA-F0-9]+[[:space:]]*!important' deck.html
  # No raw var() refs should leak into the rendered HTML.
  [ "$(grep -cE 'var\(--theme-(bg|fg|accent|muted|rule|code-bg)\)' deck.html)" -eq 0 ]

  # Theme custom property declarations still appear in the resolved CSS
  # (the apply step leaves the :root { --theme-X: hex; } block in place
  # for human readability, even though all consumers are now resolved).
  grep -q -- '--theme-bg:' deck.html
  grep -q -- '--mermaid-section-1:' deck.html
  grep -q '#2d4a2b' deck.html
}

@test "different themes inject different palettes but the same selector contract" {
  make_multi_diagram_fixture
  "$SCRIPT" deck.html midnight-galaxy

  # Same selectors present regardless of theme.
  grep -q 'section svg#my-svg .node rect' deck.html
  grep -q 'rect.actor' deck.html
  grep -q '.section-0' deck.html
  grep -q '.section--1' deck.html

  # Theme-specific palette swapped.
  grep -q '#0b1026' deck.html
  [ "$(grep -c '#2d4a2b' deck.html)" -eq 0 ]
}

@test "general HTML (no <section>) still receives mermaid overrides via body selectors" {
  cat > page.html <<'HTML'
<!doctype html>
<html><head><title>General</title></head>
<body>
<main>
  <h1>Page</h1>
  <svg id="my-svg" class="flowchart">
    <rect class="actor"/>
  </svg>
</main>
</body></html>
HTML
  run "$SCRIPT" page.html arctic-frost
  [ "$status" -eq 0 ]

  # body-prefixed mermaid overrides land (general/report path).
  grep -q 'body svg#my-svg .node rect' page.html
  grep -q 'body svg#my-svg rect.actor' page.html
}

@test "all 10 themes apply without error and swap cleanly" {
  make_multi_diagram_fixture

  local previous=""
  for slug in arctic-frost botanical-garden desert-rose forest-canopy golden-hour midnight-galaxy modern-minimalist ocean-depths sunset-boulevard tech-innovation; do
    run "$SCRIPT" deck.html "$slug"
    [ "$status" -eq 0 ]
    # Exactly one marker after each swap.
    [ "$(grep -c '<!-- ai-docs-theme:' deck.html)" -eq 1 ]
    # Marker matches the current slug.
    [ "$(grep -c "<!-- ai-docs-theme: $slug -->" deck.html)" -eq 1 ]
    # Previous marker is gone.
    if [ -n "$previous" ]; then
      [ "$(grep -c "<!-- ai-docs-theme: $previous -->" deck.html)" -eq 0 ]
    fi
    previous="$slug"
  done
}
