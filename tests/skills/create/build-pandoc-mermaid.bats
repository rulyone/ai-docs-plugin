#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/build-pandoc.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "pre-renders mermaid blocks to inline SVG when present" {
  cat > report.md <<'MD'
# April incident

```mermaid
flowchart LR
  A --> B
```

End.
MD
  # Stub npx (mmdc) to emit a fake SVG with a sentinel attribute.
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
cat > "$OUT" <<SVG
<?xml version="1.0"?>
<svg id="my-svg" xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100"><text data-rendered-by-stub="true">STUB</text></svg>
SVG
'
  # Stub pandoc to copy its input .md verbatim into the .html.
  stub_bin pandoc '#!/bin/bash
INPUT=""
OUT=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    --include-in-header=*) shift ;;
    --include-in-header) shift 2 ;;
    --metadata) shift 2 ;;
    --template=*|--toc-depth=*) shift ;;
    --from|--to) shift 2 ;;
    --standalone|--toc) shift ;;
    -*) shift ;;
    *) INPUT="$1"; shift ;;
  esac
done
{
  echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main><article>"
  cat "$INPUT"
  echo "</article></main></body></html>"
} > "$OUT"
'
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  [ -f report.html ]
  grep -q 'data-rendered-by-stub="true"' report.html
  ! grep -q '```mermaid' report.html
  grep -q 'max-width:100%' report.html
  ! grep -q 'max-width:1100px' report.html
}

@test "skips preprocessor when source has no mermaid blocks" {
  cat > report.md <<'MD'
# April incident

Just prose. No diagrams.
MD
  stub_bin npx '#!/bin/bash
for a in "$@"; do
  if [ "$a" = "-i" ]; then
    echo "ERR: mmdc invoked for mermaid-free source" >&2
    exit 99
  fi
done
exit 0
'
  stub_bin pandoc '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main>x</main></body></html>" > "$OUT"
'
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  [ -f report.html ]
}

@test "two consecutive invocations don't collide on the mermaid tempfile" {
  cat > report.md <<'MD'
# Hi

```mermaid
flowchart LR
  X --> Y
```
MD
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
echo "<svg id=\"my-svg\"><text>x</text></svg>" > "$OUT"
'
  stub_bin pandoc '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main>x</main></body></html>" > "$OUT"
'
  export TMPDIR="$TMP_TEST_DIR"
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
}

@test "cleans up the pre-render temp .md on success" {
  cat > report.md <<'MD'
# Hi

```mermaid
flowchart LR
  X --> Y
```
MD
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
echo "<svg id=\"my-svg\"><text>x</text></svg>" > "$OUT"
'
  stub_bin pandoc '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main>x</main></body></html>" > "$OUT"
'
  # Pin TMPDIR to the per-test sandbox so the count is over a directory
  # this test fully owns. Avoids races/false-passes from other processes
  # writing ai-docs-pandoc.* files in /tmp.
  export TMPDIR="$TMP_TEST_DIR"
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  # No ai-docs-pandoc.* file should remain under the test's TMPDIR.
  remaining="$(ls "$TMP_TEST_DIR" 2>/dev/null | grep -c '^ai-docs-pandoc\.' || true)"
  [ "$remaining" = "0" ]
}
