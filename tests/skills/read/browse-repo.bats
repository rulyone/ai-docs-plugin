#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/browse-repo.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "groups md files by top-level folder with H1 titles" {
  # Stub gh: emulate `gh api repos/<o>/<r>/git/trees/HEAD?recursive=1`
  # and `gh api repos/<o>/<r>/contents/<path> --jq .content`.
  # The stub bypasses jq, so it must emit the POST-jq output the script expects:
  #   - trees branch: newline-separated .md paths only (post-`--jq '.tree[]|...|.path'`)
  #   - contents branch: raw base64 string (post-`--jq '.content'`)
  # Note: the body is single-quoted so `$2` reaches the stub literally,
  # and we avoid heredoc-in-`$()` (broken on bash 3.2).
  stub_bin gh '#!/bin/bash
case "$2" in
  *trees*)
    printf "%s\n" "decks/2026-05-03/q2.md" "reports/postmortem-2026-04.md" "docs/onboarding.md"
    ;;
  *contents*)
    case "$2" in
      *q2.md)        echo "IyBRMiBSZXZpZXcK" ;;
      *postmortem*)  echo "IyBBcHJpbCBQb3N0bW9ydGVtCg==" ;;
      *onboarding*)  echo "IyBPbmJvYXJkaW5nIEd1aWRlCg==" ;;
    esac
    ;;
esac
'
  run "$SCRIPT" "owner/some-ai-docs"
  [ "$status" -eq 0 ]
  [[ "$output" == *"decks/"* ]]
  [[ "$output" == *"q2.md"* ]]
  [[ "$output" == *"Q2 Review"* ]]
  [[ "$output" == *"reports/"* ]]
  [[ "$output" == *"April Postmortem"* ]]
  [[ "$output" == *"docs/"* ]]
  [[ "$output" == *"Onboarding Guide"* ]]
}
