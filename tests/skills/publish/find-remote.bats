#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/find-remote.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Stubs bypass jq, so they emit the POST-jq output the script expects:
# one line per matching blob in the form `<path>\t<sha>` (TSV via @tsv).

@test "0 hits prints empty + exits 0" {
  stub_bin gh $'#!/bin/bash\n# No matches → empty output post-jq\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "1 hit prints path + sha (tab-separated)" {
  stub_bin gh $'#!/bin/bash\nprintf "decks/2026-05-03/q2.html\\tabc123\\n"\nprintf "decks/2026-05-03/q2.md\\tdef456\\n"\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [[ "$output" == *$'decks/2026-05-03/q2.html\tabc123'* ]]
  [[ "$output" == *$'decks/2026-05-03/q2.md\tdef456'* ]]
}

@test "multiple slug matches print all" {
  stub_bin gh $'#!/bin/bash\nprintf "decks/2026-01-15/q2.html\\ta1\\n"\nprintf "decks/2026-04-01/q2.html\\ta2\\n"\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  # Two non-empty lines via ${#lines[@]} (bats splits $output on newlines).
  [ "${#lines[@]}" -eq 2 ]
  [[ "$output" == *"2026-01-15"* ]]
  [[ "$output" == *"2026-04-01"* ]]
}

@test "fails on missing args" {
  run "$SCRIPT" --repo alice/ai-docs
  [ "$status" -ne 0 ]
}
