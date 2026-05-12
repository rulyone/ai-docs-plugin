#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/render-mermaid-inline.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Default mmdc stub: writes a fake SVG matching the shape mmdc would produce
# (XML decl + <svg> with explicit width/height + inline style + viewBox), so
# the post-processing assertions exercise the real strip+inject logic.
default_mmdc_stub() {
  stub_bin npx '#!/bin/bash
INPUT=""
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-i" ]; then INPUT="$a"; fi
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
# Echo the source the preprocessor passed in via -i, embedded as a comment so
# tests can verify "the right block content reached mmdc".
SOURCE_MARKER="<!-- mmdc-stub-saw: $(tr "\n" " " < "$INPUT") -->"
cat > "$OUT" <<SVG
<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<svg id="my-svg" xmlns="http://www.w3.org/2000/svg" width="1045" height="771" style="background-color: white;" viewBox="-50 -10 1045 771">
${SOURCE_MARKER}
<g><text>STUB</text></g>
</svg>
SVG
'
}

@test "leaves a mermaid-free file unchanged" {
  cat > in.md <<'MD'
# Hello

Plain content. No diagrams.

```bash
echo "this is not mermaid"
```
MD
  # Stub fails if invoked — preprocessor must skip mmdc entirely.
  stub_bin npx '#!/bin/bash
echo "ERR: mmdc invoked despite no mermaid block" >&2
exit 99
'
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  diff in.md out.md
}

@test "single block: replaces fence with rendered SVG" {
  cat > in.md <<'MD'
# Title

Before.

```mermaid
sequenceDiagram
  A->>B: hi
```

After.
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  # Original prose preserved verbatim.
  grep -q '^# Title$' out.md
  grep -q '^Before\.$' out.md
  grep -q '^After\.$' out.md
  # The mermaid fence is gone.
  ! grep -q '```mermaid' out.md
  # Stub-rendered SVG inlined — and mmdc actually saw the block content.
  grep -q '<svg ' out.md
  grep -q '<g><text>STUB</text></g>' out.md
  grep -q 'mmdc-stub-saw: sequenceDiagram   A->>B: hi' out.md
}

@test "single block: strips XML declaration and explicit width/height" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  ! grep -q '<?xml' out.md
  # The opening <svg ...> tag must NOT carry width=/height= after preprocessing.
  svg_line="$(grep '<svg ' out.md)"
  ! echo "$svg_line" | grep -q ' width="'
  ! echo "$svg_line" | grep -q ' height="'
}

@test "single block: strips mmdc's pre-existing style attribute before injecting ours" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  # default_mmdc_stub emits an <svg ... style="background-color: white;" ...>,
  # mirroring real mmdc output. Without an explicit strip step the preprocessor
  # would inject a second style= attribute, leaving the opening tag with two
  # of them — an HTML5 parse error that can cascade in nested <foreignObject>
  # contexts (e.g. inside Marp slides) and surface the embedded <style> CSS
  # block as visible text.
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  # Exactly one style= attribute on the root <svg>.
  style_count=$(echo "$svg_line" | grep -oE 'style="[^"]*"' | wc -l | tr -d ' ')
  [ "$style_count" = "1" ]
  # The surviving style is ours (Marp-fitting). mmdc's background-color rule
  # was attached to the stripped attribute; verify it's gone.
  echo "$svg_line" | grep -q 'max-width:1100px'
  ! echo "$svg_line" | grep -q 'background-color: white'
}

@test "single block: injects Marp-fitting style on the opening <svg>" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  # The injected style must contain BOTH the slide-coord pixel max-width and
  # max-height — these are tuned to fit Marp's default 16:9 theme. Tightening
  # the assertion (vs just "any style attr") guards against accidental
  # regressions like a future commit dropping max-height back to vh.
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:1100px'
  echo "$svg_line" | grep -q 'max-height:480px'
  echo "$svg_line" | grep -q 'display:block'
}

@test "two blocks: each rendered independently and inlined in order" {
  cat > in.md <<'MD'
First section.

```mermaid
sequenceDiagram
  A->>B: first
```

Middle prose.

```mermaid
flowchart LR
  X --> Y
```

End.
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  # Two SVG opens.
  [ "$(grep -c '<svg ' out.md)" -eq 2 ]
  # No remaining mermaid fences.
  ! grep -q '```mermaid' out.md
  # Both placeholders substituted (no leaked AIDOCS_MERMAID_BLOCK markers).
  ! grep -q 'AIDOCS_MERMAID_BLOCK_' out.md
  # Each block reached mmdc with its OWN content (proving we didn't merge or
  # cross-wire the blocks).
  grep -q 'mmdc-stub-saw: sequenceDiagram   A->>B: first' out.md
  grep -q 'mmdc-stub-saw: flowchart LR   X --> Y' out.md
  # Order preserved: first block before middle prose before second block before end.
  block1_line="$(grep -n 'A->>B: first' out.md | head -1 | cut -d: -f1)"
  middle_line="$(grep -n 'Middle prose' out.md | head -1 | cut -d: -f1)"
  block2_line="$(grep -n 'X --> Y' out.md | head -1 | cut -d: -f1)"
  end_line="$(grep -n 'End\.' out.md | head -1 | cut -d: -f1)"
  [ "$block1_line" -lt "$middle_line" ]
  [ "$middle_line" -lt "$block2_line" ]
  [ "$block2_line" -lt "$end_line" ]
}

@test "uses canonical npx -p ... mmdc invocation form" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  # Capture every npx invocation's argv to a log file, then write a fake SVG
  # so the rest of the pipeline can complete.
  CALLS_LOG="$TMP_TEST_DIR/npx-calls.log"
  export CALLS_LOG
  stub_bin npx '#!/bin/bash
printf "%s\n" "$@" >> "$CALLS_LOG"
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
echo "<svg></svg>" > "$OUT"
'
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  # The mermaid-cli docs explicitly call for: npx -p @mermaid-js/mermaid-cli mmdc ...
  # because the package name and bin name differ. Asserting on each piece guards
  # against regressions to the bare-package shorthand (which works today but
  # is fragile across npx versions).
  grep -qx -- '-p' "$CALLS_LOG"
  grep -q  '@mermaid-js/mermaid-cli' "$CALLS_LOG"
  grep -qx 'mmdc' "$CALLS_LOG"
  grep -qx -- '-i' "$CALLS_LOG"
  grep -qx -- '-o' "$CALLS_LOG"
}

@test "wraps SVG in <div> so markdown-it recognizes it as html_block" {
  cat > in.md <<'MD'
```mermaid
flowchart TD
  A:::start --> B
```
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  # CommonMark html_block rule 6 recognizes a small fixed list of block tags
  # (div, figure, section, etc.). Bare <svg> is NOT in that list. Without a
  # recognized wrapper, markdown-it treats <svg>...</svg> on a line as inline
  # content and wraps it in <p>…</p>, which lets `*…*` pairs inside the SVG's
  # <style> block (e.g. CSS like `.start>*{...}.end>*{...}`) become <em>
  # emphasis. <div> IS in the list — wrapping every flattened SVG in <div>
  # keeps the whole element in html_block mode.
  grep -qE '^<div><svg .+</svg></div>$' out.md
}

@test "flattens SVG to a single line so Marp keeps it as one html_block" {
  cat > in.md <<'MD'
```mermaid
flowchart TD
  A:::start --> B
  classDef start fill:#fff,stroke:#000
```
MD
  # Stub mmdc with a MULTI-LINE SVG whose <style> block contains CSS asterisk
  # selectors (`.start>*`, `.end>*`). If render-mermaid-inline.sh embeds the
  # SVG with newlines into the markdown, markdown-it (used by Marp) can fall
  # out of html_block mode on internal blank/structure lines and parse `*...*`
  # pairs as emphasis — wrapping CSS in <em> tags. In Marp's nested
  # foreignObject + XHTML slide context, those <em> tags render as visible
  # italic CSS text on the slide. Observed live on a flowchart with classDef
  # rules.
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
cat > "$OUT" <<SVG
<?xml version="1.0"?>
<svg id="my-svg" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
<style>#my-svg .start>*{fill:#fff;}#my-svg .end>*{fill:#000;}</style>
<g><text>X</text></g>
</svg>
SVG
'
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  # The whole SVG (opener through close) must be on a single line.
  grep -qE '<svg .+</svg>' out.md
}

@test "fails loudly if mmdc itself fails" {
  cat > in.md <<'MD'
```mermaid
not-a-real-diagram-type
  ???
```
MD
  stub_bin npx '#!/bin/bash
echo "mmdc: parse error: unknown diagram type" >&2
exit 1
'
  run "$SCRIPT" in.md out.md
  # `set -euo pipefail` in the script must propagate the failure — we never
  # want a silent build that produces a half-rendered deck with placeholder
  # comments still present in the output markdown.
  [ "$status" -ne 0 ]
}

@test "fails with usage message when args are missing" {
  run "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage:"* ]]

  echo "x" > in.md
  run "$SCRIPT" in.md
  [ "$status" -ne 0 ]
}

@test "default profile (no flag) keeps deck-tuned style for backward compat" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:1100px'
  echo "$svg_line" | grep -q 'max-height:480px'
}

@test "--profile deck injects deck-tuned style (1100×480 caps)" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile deck in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:1100px'
  echo "$svg_line" | grep -q 'max-height:480px'
}

@test "--profile report uses container-flowing style (max-width:100%, no fixed height)" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile report in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:100%'
  echo "$svg_line" | grep -q 'height:auto'
  ! echo "$svg_line" | grep -q 'max-height:480px'
}

@test "--profile general uses the same container-flowing style as report" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile general in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:100%'
  echo "$svg_line" | grep -q 'height:auto'
}

@test "--profile rejects unknown name" {
  cat > in.md <<'MD'
no mermaid here
MD
  run "$SCRIPT" --profile bogus in.md out.md
  [ "$status" -ne 0 ]
}

@test "--profile flag tolerated before positionals" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile report in.md out.md
  [ "$status" -eq 0 ]
}
