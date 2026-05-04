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
