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

@test "cleans up awk-stage tmpfile if mv to output fails" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello
MD
  # Pin the awk-stage tmpfile to a known location by stubbing mktemp. The
  # script's no-mermaid happy path only calls mktemp once (for the awk fix),
  # so a single canned response is sufficient.
  AWK_TMP="$TMP_TEST_DIR/awk-stage.tmp"
  export AWK_TMP
  stub_bin mktemp '#!/bin/bash
echo "'"$AWK_TMP"'"
touch "'"$AWK_TMP"'"
'
  # Stub npx to produce HTML WITHOUT rel="alternate" so the awk-fix branch
  # fires and a tmpfile is created.
  stub_bin npx '#!/bin/bash
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main>x</main></body></html>" > "$OUT"
'
  # Stub mv to fail, so the awk → mv chain leaves the tmpfile behind unless
  # the script registers a trap-based cleanup.
  stub_bin mv '#!/bin/bash
echo "stub mv: refusing" >&2
exit 1
'
  run "$SCRIPT" q2.md
  [ "$status" -ne 0 ]
  [ ! -f "$AWK_TMP" ]
}

@test "pre-renders mermaid blocks to inline SVG via mmdc when present" {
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
  # The script invokes npx for two different tools: marp-cli (with --html and
  # an .md input) and mmdc (with `-i input.mmd -o output.svg`). This stub
  # branches on whether `-i` is present to differentiate.
  stub_bin npx '#!/bin/bash
INPUT=""
OUT=""
HAS_INPUT_FLAG=false
prev=""
for a in "$@"; do
  case "$a" in
    -i) HAS_INPUT_FLAG=true ;;
  esac
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  if [ "$prev" = "-i" ]; then INPUT="$a"; fi
  prev="$a"
done
if $HAS_INPUT_FLAG; then
  # mmdc invocation: produce a stub SVG with a sentinel attribute.
  cat > "$OUT" <<SVG
<?xml version="1.0"?>
<svg width="200" height="100"><text data-rendered-by-stub="true">STUB</text></svg>
SVG
else
  # marp invocation: find the input .md and embed its content into a fake .html
  # so we can assert the preprocessor ran by checking for the stub SVG in the
  # final HTML.
  for a in "$@"; do
    case "$a" in *.md) INPUT="$a"; break ;; esac
  done
  {
    echo "<html><head><title>x</title></head><body><main>"
    cat "$INPUT"
    echo "</main></body></html>"
  } > "$OUT"
fi
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  # The stub SVG must appear in the rendered HTML, proving the preprocessor
  # extracted the mermaid block, ran mmdc, and substituted the result back
  # into the .md before marp received it.
  grep -q 'data-rendered-by-stub="true"' q2.html
}

@test "passes --profile deck so deck-tuned SVG style ends up in the rendered HTML" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

```mermaid
flowchart LR
  X --> Y
```
MD
  # Stub npx for both mmdc (has `-i`) and marp (no `-i`).
  stub_bin npx '#!/bin/bash
INPUT=""
OUT=""
HAS_INPUT_FLAG=false
prev=""
for a in "$@"; do
  case "$a" in -i) HAS_INPUT_FLAG=true ;; esac
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  if [ "$prev" = "-i" ]; then INPUT="$a"; fi
  prev="$a"
done
if $HAS_INPUT_FLAG; then
  cat > "$OUT" <<SVG
<?xml version="1.0"?>
<svg id="my-svg" width="200" height="100" viewBox="0 0 200 100"><g/></svg>
SVG
else
  for a in "$@"; do
    case "$a" in *.md) INPUT="$a"; break ;; esac
  done
  {
    echo "<html><head><title>x</title></head><body><main>"
    cat "$INPUT"
    echo "</main></body></html>"
  } > "$OUT"
fi
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  # Deck-tuned style must end up in the rendered HTML. We pin the
  # behaviour (not the literal flag) so render-mermaid-inline.sh
  # changing its default value can'\''t silently break deck rendering.
  grep -q 'max-width:1100px' q2.html
  grep -q 'max-height:480px' q2.html
}

@test "two consecutive invocations don't collide on the mermaid tempfile" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

```mermaid
flowchart LR
  X --> Y
```
MD
  stub_bin npx '#!/bin/bash
INPUT=""
OUT=""
HAS_INPUT_FLAG=false
prev=""
for a in "$@"; do
  case "$a" in -i) HAS_INPUT_FLAG=true ;; esac
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  if [ "$prev" = "-i" ]; then INPUT="$a"; fi
  prev="$a"
done
if $HAS_INPUT_FLAG; then
  echo "<svg id=\"my-svg\"><text>x</text></svg>" > "$OUT"
else
  for a in "$@"; do
    case "$a" in *.md) INPUT="$a"; break ;; esac
  done
  {
    echo "<html><head><title>x</title></head><body><main>"
    cat "$INPUT"
    echo "</main></body></html>"
  } > "$OUT"
fi
'
  export TMPDIR="$TMP_TEST_DIR"
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
}

@test "does NOT invoke mmdc when source has no mermaid blocks" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

Just a plain slide. No diagrams.
MD
  # Stub fails loudly if it sees `-i` (the mmdc-distinguishing flag) — the
  # script should skip the preprocessor entirely when there are no mermaid
  # blocks, so npx should only ever be called for marp.
  stub_bin npx '#!/bin/bash
for a in "$@"; do
  if [ "$a" = "-i" ]; then
    echo "ERR: mmdc invoked for mermaid-free source" >&2
    exit 99
  fi
done
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
echo "<html><head><title>x</title></head><body><main>plain</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  ! grep -q 'rendered-by-stub' q2.html
}
