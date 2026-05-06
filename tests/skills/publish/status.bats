#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/status.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Stub bypasses jq, so it emits the post-jq output the script displays.
@test "prints recent commits and pages build state" {
  stub_bin gh $'#!/bin/bash
case "$2" in
  *commits*) printf "abc1234 Add q2\\n"; printf "def5678 Initial README\\n" ;;
  *pages/builds*) printf "built\\t2026-05-03T12:00:00Z\\n" ;;
esac
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs
  [ "$status" -eq 0 ]
  [[ "$output" == *"abc1234"* ]]
  [[ "$output" == *"built"* ]]
}

@test "tolerates a Pages-builds 404 (site still initializing)" {
  stub_bin gh $'#!/bin/bash
case "$2" in
  *commits*) printf "abc1234 first commit\\n" ;;
  *pages/builds*) exit 1 ;;
esac
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs
  [ "$status" -eq 0 ]
  [[ "$output" == *"abc1234"* ]]
  [[ "$output" == *"no pages builds"* ]] || [[ "$output" == *"initializing"* ]]
}

@test "fails on missing args" {
  run "$SCRIPT"
  [ "$status" -ne 0 ]
}
