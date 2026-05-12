#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/fetch-md.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "downloads .md to /tmp and prints absolute path" {
  cat > server.md <<'MD'
# Q2 plan
hello
MD
  stub_bin curl '#!/bin/bash
# emulate -fsSL -o <output> <url>
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) URL="$1"; shift ;;
  esac
done
cat "'"$TMP_TEST_DIR"'/server.md" > "$OUT"
'
  run "$SCRIPT" "https://example.com/decks/2026-05-03/q2-plan.md"
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^/tmp/.*q2-plan\.md$ ]]
  [ -f "$output" ]
  grep -q "Q2 plan" "$output"
}

@test "fails with nonzero exit if curl fails" {
  stub_bin curl '#!/bin/bash
exit 22
'
  run "$SCRIPT" "https://example.com/missing.md"
  [ "$status" -ne 0 ]
}

@test "does not leave a partial /tmp/<slug>.md when curl fails mid-write" {
  # Pre-clean any leftover from prior runs.
  rm -f /tmp/atomic-test.md
  # Stub curl: write a partial body to the target, THEN fail. Without atomic
  # mv, the partial file remains under /tmp/atomic-test.md and the next reader
  # gets truncated content. With atomic mv, the partial stays in a tmpfile
  # (or is cleaned up) and /tmp/atomic-test.md must not exist.
  stub_bin curl '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) shift ;;
  esac
done
printf "partial body, network died\n" > "$OUT"
exit 18
'
  run "$SCRIPT" "https://example.com/atomic-test.md"
  [ "$status" -ne 0 ]
  [ ! -f /tmp/atomic-test.md ]
}

@test "does not clobber an existing /tmp/<slug>.md when curl fails" {
  printf "OLD CONTENT\n" > /tmp/atomic-keep.md
  stub_bin curl '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) shift ;;
  esac
done
printf "garbage\n" > "$OUT"
exit 7
'
  run "$SCRIPT" "https://example.com/atomic-keep.md"
  [ "$status" -ne 0 ]
  # The pre-existing file's content must be preserved — atomic mv only fires
  # on curl success.
  [ -f /tmp/atomic-keep.md ]
  grep -q '^OLD CONTENT$' /tmp/atomic-keep.md
  rm -f /tmp/atomic-keep.md
}

@test "strips query string from slug" {
  cat > server.md <<'MD'
# Q2
hello
MD
  stub_bin curl '#!/bin/bash
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) URL="$1"; shift ;;
  esac
done
cat "'"$TMP_TEST_DIR"'/server.md" > "$OUT"
'
  run "$SCRIPT" "https://example.com/q2.md?token=abc123"
  [ "$status" -eq 0 ]
  [ "$output" = "/tmp/q2.md" ]
  [ -f "/tmp/q2.md" ]
}

@test "strips fragment from slug" {
  cat > server.md <<'MD'
# Q2
hi
MD
  stub_bin curl '#!/bin/bash
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) URL="$1"; shift ;;
  esac
done
cat "'"$TMP_TEST_DIR"'/server.md" > "$OUT"
'
  run "$SCRIPT" "https://example.com/q2.md#section-2"
  [ "$status" -eq 0 ]
  [ "$output" = "/tmp/q2.md" ]
}
