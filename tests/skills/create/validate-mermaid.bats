#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/validate-mermaid.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "exits 0 with a 'nothing to validate' note when source has no mermaid blocks" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

Just a plain slide. No diagrams.
MD
  # If the script reaches mmdc despite no mermaid blocks, this stub fails.
  stub_bin npx '#!/bin/bash
echo "ERR: mmdc invoked despite no mermaid blocks" >&2
exit 99
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to validate"* ]]
}

@test "exits 0 when every mermaid block renders successfully" {
  cat > q2.md <<'MD'
# Title

```mermaid
sequenceDiagram
  A->>B: hi
```

```mermaid
flowchart LR
  X --> Y
```
MD
  # Stub npx (mmdc) to always succeed by writing a minimal SVG to -o.
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
[ -n "$OUT" ] && echo "<svg></svg>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  [[ "$output" == *"all 2 mermaid block(s)"* ]]
  [[ "$output" == *"rendered successfully"* ]]
}

@test "exits non-zero on the first failing block and surfaces the renderer error" {
  cat > q2.md <<'MD'
```mermaid
sequenceDiagram
  not-a-real-thing
```
MD
  # Stub npx (mmdc) to fail with a recognisable error.
  stub_bin npx '#!/bin/bash
echo "mmdc: parse error: unknown sequence diagram element" >&2
exit 1
'
  run "$SCRIPT" q2.md
  [ "$status" -ne 0 ]
  # The renderer's stderr must be visible to the caller — that error message
  # is exactly what the agent reads to know which diagram to fix.
  [[ "$output" == *"parse error"* || "$stderr" == *"parse error"* ]] || [[ "$output" == *"mmdc"* ]]
}

@test "fails with usage message when no input is given" {
  run "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage:"* ]]
}

@test "fails when input is not a .md file" {
  echo "x" > q2.txt
  run "$SCRIPT" q2.txt
  [ "$status" -ne 0 ]
  [[ "$output" == *".md"* ]]
}
