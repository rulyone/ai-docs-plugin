#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/build-pandoc.sh)"
  TPL_DIR="$(plugin_script skills/create/templates)"
}
teardown() { teardown_tmp_test_dir; }

@test "calls pandoc with template + injects AI-source link" {
  cat > postmortem.md <<'MD'
# April incident

## Summary
Stuff broke.
MD
  stub_bin pandoc '#!/bin/bash
# Find -o output and write a fake html
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>April incident</title><link rel=\"alternate\" type=\"text/markdown\" href=\"postmortem.md\"></head><body><main><article>Stuff broke.</article></main></body></html>" > "$OUT"
'
  run "$SCRIPT" postmortem.md
  [ "$status" -eq 0 ]
  [ -f postmortem.html ]
  grep -q 'rel="alternate"' postmortem.html
}

@test "fails if input is not .md" {
  run "$SCRIPT" foo.txt
  [ "$status" -ne 0 ]
}
