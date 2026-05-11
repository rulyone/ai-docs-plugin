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

@test "resolves same-origin absolute href verbatim" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="https://example.com/decks/x.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "https://example.com/decks/x.md" ]
}

@test "refuses cross-origin absolute href" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="https://evil.example.com/payload.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "cross-origin" ]
}

@test "refuses cross-origin via protocol-relative href" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="//evil.example.com/payload.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "cross-origin" ]
}

@test "resolves root-relative href against origin" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="/decks/x.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/decks/2026-05-03/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "https://example.com/decks/x.md" ]
}

@test "refuses cross-origin even when scheme matches" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="https://example.com.evil.com/x.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "cross-origin" ]
}

@test "refuses when source URL has no recognizable origin" {
  stub_bin curl '#!/bin/bash
exit 0
'
  run "$SCRIPT" "file:///etc/passwd"
  [ "$status" -eq 0 ]
  [ "$output" = "no-hint" ]
}
