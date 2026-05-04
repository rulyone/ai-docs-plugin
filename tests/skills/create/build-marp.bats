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

@test "injects mermaid bootstrap when source has a mermaid code block" {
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
  stub_bin npx '#!/bin/bash
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main><pre><code class=\"language-mermaid\">sequenceDiagram</code></pre></main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  grep -q 'cdn.jsdelivr.net/npm/mermaid' q2.html
  grep -q 'mermaid.run()' q2.html
}

@test "does NOT inject mermaid bootstrap when source has no mermaid blocks" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

Just a plain slide. No diagrams.
MD
  stub_bin npx '#!/bin/bash
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main>plain</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  ! grep -q 'cdn.jsdelivr.net/npm/mermaid' q2.html
}
