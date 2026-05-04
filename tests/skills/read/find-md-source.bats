#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/find-md-source.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "extracts md href from <link rel='alternate' type='text/markdown'>" {
  cat > sample.html <<'HTML'
<!doctype html>
<html><head>
  <link rel="alternate" type="text/markdown" href="q2.md">
</head><body><main>Hello</main></body></html>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/decks/2026-05-03/q2.html"
  [ "$status" -eq 0 ]
  [ "$output" = "https://example.com/decks/2026-05-03/q2.md" ]
}

@test "returns 'no-hint' when no alternate link is present" {
  cat > sample.html <<'HTML'
<!doctype html><html><head><title>No hint</title></head><body></body></html>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/foo.html"
  [ "$status" -eq 0 ]
  [ "$output" = "no-hint" ]
}

@test "resolves absolute href verbatim" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="https://other.example.com/x.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "https://other.example.com/x.md" ]
}
