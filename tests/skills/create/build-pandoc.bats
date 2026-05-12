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

@test "inlines report.css into rendered html and writes no sibling .css" {
  cat > postmortem.md <<'MD'
# April incident

## Summary
Stuff broke.
MD
  # Stub honors --include-in-header by inlining the file's contents into the output's <head>.
  stub_bin pandoc $'#!/bin/bash\nINCLUDE=""\nOUT=""\nwhile [[ "$#" -gt 0 ]]; do\n  case "$1" in\n    -o) OUT="$2"; shift 2 ;;\n    --include-in-header=*) INCLUDE="${1#--include-in-header=}"; shift ;;\n    --include-in-header) INCLUDE="$2"; shift 2 ;;\n    *) shift ;;\n  esac\ndone\nINCLUDED=""\nif [[ -n "$INCLUDE" && -f "$INCLUDE" ]]; then INCLUDED=$(cat "$INCLUDE"); fi\nprintf \'<html><head><title>April incident</title><link rel="alternate" type="text/markdown" href="postmortem.md">%s</head><body><main><article>Stuff broke.</article></main></body></html>\' "$INCLUDED" > "$OUT"\n'
  run "$SCRIPT" postmortem.md
  [ "$status" -eq 0 ]
  [ -f postmortem.html ]
  # CSS is inlined as a <style> block in the rendered html
  grep -q '<style>' postmortem.html
  # A real selector from report.css ends up inlined
  grep -q 'aside#toc' postmortem.html
  # No sibling report.css file should be written next to the output
  [ ! -f report.css ]
}

@test "fails if input is not .md" {
  run "$SCRIPT" foo.txt
  [ "$status" -ne 0 ]
}

@test "cleans up awk-stage tmpfile if mv to output fails" {
  cat > postmortem.md <<'MD'
# April incident

Notes.
MD
  # The script calls mktemp twice: once for the pandoc header-include (always),
  # and once for the awk-stage tmpfile (only when the template didn't already
  # inject rel=alternate). Stub mktemp to give the awk-stage a known path on
  # its second call so we can verify cleanup deterministically.
  HEADER_TMP="$TMP_TEST_DIR/header.tmp"
  AWK_TMP="$TMP_TEST_DIR/awk-stage.tmp"
  export HEADER_TMP AWK_TMP
  CALL_COUNT_FILE="$TMP_TEST_DIR/mktemp-calls"
  echo "0" > "$CALL_COUNT_FILE"
  export CALL_COUNT_FILE
  stub_bin mktemp '#!/bin/bash
n=$(cat "'"$CALL_COUNT_FILE"'")
n=$((n+1))
echo "$n" > "'"$CALL_COUNT_FILE"'"
if [ "$n" = "1" ]; then
  target="'"$HEADER_TMP"'"
else
  target="'"$AWK_TMP"'"
fi
touch "$target"
echo "$target"
'
  # Stub pandoc to emit HTML WITHOUT the alternate link, forcing the awk-fix branch.
  stub_bin pandoc '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main>x</main></body></html>" > "$OUT"
'
  stub_bin mv '#!/bin/bash
echo "stub mv: refusing" >&2
exit 1
'
  run "$SCRIPT" postmortem.md
  [ "$status" -ne 0 ]
  # Both tmpfiles must be cleaned: the pre-existing HEADER_INCLUDE trap, AND
  # the awk-stage tmpfile that this fix introduces.
  [ ! -f "$HEADER_TMP" ]
  [ ! -f "$AWK_TMP" ]
}
