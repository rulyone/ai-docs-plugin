#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/build-marp.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "calls marp-cli via npx and produces .html" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello
MD
  # Stub npx so it produces a fake .html where requested
  stub_bin npx '#!/bin/bash
# Parse the -o argument to find output path
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) shift ;;
  esac
done
echo "<html><head><title>fake</title></head><body><main>fake</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  [ -f q2.html ]
  grep -q "<main>" q2.html
}

@test "injects <link rel='alternate'> if not present in marp output" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello
MD
  stub_bin npx '#!/bin/bash
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main>x</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  grep -q '<link rel="alternate" type="text/markdown" href="q2.md">' q2.html
}

@test "fails if input is not a .md file" {
  run "$SCRIPT" q2.txt
  [ "$status" -ne 0 ]
}

@test "pre-renders mermaid blocks via the python preprocessor when present" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

```mermaid
sequenceDiagram
  A->>B: hi
```
MD
  # Stub python3 to act as render-mermaid-inline.py: replace the mermaid fence
  # with a sentinel that marks "preprocessor was invoked", and write the result
  # to the output path. Argv: <script-path> <input.md> <output.md>.
  stub_bin python3 '#!/bin/bash
sed "s|^\`\`\`mermaid|<svg data-rendered-by-stub=\"true\">|; s|^\`\`\`$|</svg>|" "$2" > "$3"
'
  # Stub npx to echo whatever was passed in as input back out as a fake .html.
  stub_bin npx '#!/bin/bash
INPUT=""
OUT=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) [[ "$1" == *.md ]] && INPUT="$1"; shift ;;
  esac
done
content="$(cat "$INPUT")"
echo "<html><head><title>x</title></head><body><main>${content}</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  # The stub-rendered SVG sentinel must appear in the rendered HTML, proving
  # python3 ran the preprocessor on the .md before marp received it.
  grep -q 'data-rendered-by-stub="true"' q2.html
}

@test "does NOT call the python preprocessor when source has no mermaid blocks" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

Just a plain slide. No diagrams.
MD
  # python3 stub fails loudly if it's invoked — the script should skip the
  # preprocessor entirely when there are no mermaid blocks.
  stub_bin python3 '#!/bin/bash
echo "ERR: python preprocessor invoked for mermaid-free source" >&2
exit 99
'
  stub_bin npx '#!/bin/bash
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main>plain</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  ! grep -q 'rendered-by-stub' q2.html
}
