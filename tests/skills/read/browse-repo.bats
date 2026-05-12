#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/browse-repo.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "skips H1 lookups when repo exceeds title cap" {
  # Generate a 30-file tree (cap is 25 by default). Stub the contents branch to
  # fail loudly if hit — the script must NOT call it under the cap.
  stub_bin gh '#!/bin/bash
case "$2" in
  *trees*)
    for i in $(seq 1 30); do
      printf "docs/doc-%02d.md\n" "$i"
    done
    ;;
  *contents*)
    echo "FAIL: contents endpoint should not be called when over cap" >&2
    exit 1
    ;;
esac
'
  run "$SCRIPT" "owner/big-ai-docs"
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipping H1 title lookups"* ]]
  [[ "$output" == *"30"* ]]
  # No titles in parentheses on any of the lines.
  ! echo "$output" | grep -qE '  - .* \('
}

@test "BROWSE_REPO_MAX_TITLES env var raises the cap" {
  # 30 files with cap=100 → should fetch titles for every file (no skip note).
  stub_bin gh '#!/bin/bash
case "$2" in
  *trees*)
    for i in $(seq 1 30); do
      printf "docs/doc-%02d.md\n" "$i"
    done
    ;;
  *contents*)
    echo "IyBUaXRsZQo="
    ;;
esac
'
  BROWSE_REPO_MAX_TITLES=100 run "$SCRIPT" "owner/big-ai-docs"
  [ "$status" -eq 0 ]
  [[ "$output" != *"skipping H1 title lookups"* ]]
  [[ "$output" == *"(Title)"* ]]
}

@test "surfaces gh API failure instead of pretending the repo is empty" {
  # gh fails (auth, 404, network) → must NOT print the empty-repo line and
  # must exit nonzero. Previous behavior swallowed gh's exit + stderr via
  # `|| true`, making auth/network errors indistinguishable from a real
  # empty repo. That made debugging miserable.
  stub_bin gh '#!/bin/bash
echo "gh: HTTP 404: Not Found (https://api.github.com/repos/owner/missing-repo/git/trees/HEAD)" >&2
exit 1
'
  run "$SCRIPT" "owner/missing-repo"
  [ "$status" -ne 0 ]
  [[ "$output" != *"no .md files found"* ]]
  [[ "$output" == *"HTTP 404"* || "$stderr" == *"HTTP 404"* ]]
}

@test "still reports empty for repos that legitimately have no .md files" {
  # gh succeeds but the --jq filter returns nothing (e.g., a repo with no
  # .md files). This is NOT an error — keep emitting the informational line.
  stub_bin gh '#!/bin/bash
exit 0
'
  run "$SCRIPT" "owner/empty-ai-docs"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no .md files found"* ]]
}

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
