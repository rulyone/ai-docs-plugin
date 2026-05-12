#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/find-remote.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Stubs emit a raw JSON tree object on stdout (the shape `gh api .../trees/HEAD`
# returns). The script pipes that through `jq -r --arg slug ...` locally to
# extract `<path>\t<sha>` per matching blob.

@test "0 hits prints empty + exits 0" {
  stub_bin gh $'#!/bin/bash\nprintf \'{"tree":[]}\'\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "1 hit prints path + sha (tab-separated)" {
  stub_bin gh $'#!/bin/bash\ncat <<\'JSON\'\n{"tree":[{"path":"decks/2026-05-03/q2.html","sha":"abc123","type":"blob"},{"path":"decks/2026-05-03/q2.md","sha":"def456","type":"blob"}]}\nJSON\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [[ "$output" == *$'decks/2026-05-03/q2.html\tabc123'* ]]
  [[ "$output" == *$'decks/2026-05-03/q2.md\tdef456'* ]]
}

@test "multiple slug matches print all" {
  stub_bin gh $'#!/bin/bash\ncat <<\'JSON\'\n{"tree":[{"path":"decks/2026-01-15/q2.html","sha":"a1","type":"blob"},{"path":"decks/2026-04-01/q2.html","sha":"a2","type":"blob"}]}\nJSON\nexit 0\n'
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

@test "does not match prefix-siblings (slug 'q2' must not match q2-followup)" {
  # Why: an earlier revision matched `<slug>.` OR `<slug>-` to support
  # sibling discovery (q2-followup, q2-summary). No caller used the
  # sibling arm, and it created a false positive: searching for slug
  # `architecture-of-a-day` would return 4 hits because
  # `architecture-of-a-day-minimal.{md,html}` ALSO starts with
  # `architecture-of-a-day-`. The unpublish skill's "3+ hits → ambiguous"
  # rule would then trip on doc-pair counts that aren't actually
  # ambiguous (each slug owns its own exact pair). The `<slug>-` arm
  # was dropped; this test pins the new behavior so a well-meaning
  # revert doesn't silently re-break the unpublish flow.
  stub_bin gh $'#!/bin/bash\ncat <<\'JSON\'\n{"tree":[{"path":"decks/2026-05-03/q2.html","sha":"a1","type":"blob"},{"path":"decks/2026-05-03/q2.md","sha":"a2","type":"blob"},{"path":"decks/2026-05-03/q2-followup.html","sha":"b1","type":"blob"},{"path":"decks/2026-05-03/q2-followup.md","sha":"b2","type":"blob"}]}\nJSON\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  # Exactly 2 lines: the canonical q2 pair. q2-followup is a different doc.
  [ "${#lines[@]}" -eq 2 ]
  [[ "$output" == *"q2.html"* ]]
  [[ "$output" == *"q2.md"* ]]
  [[ "$output" != *"q2-followup"* ]]
}

@test "tolerates slug with special chars (no jq injection)" {
  # Slug contains `"`. Pre-fix that breaks the interpolated jq filter (syntax
  # error). Post-fix `jq --arg slug "$SLUG"` passes it safely as a string.
  stub_bin gh $'#!/bin/bash\ncat <<\'JSON\'\n{"tree":[{"path":"decks/2026-05-03/q\\"2.html","sha":"abc","type":"blob"}]}\nJSON\nexit 0\n'
  run "$SCRIPT" --repo alice/ai-docs --slug 'q"2'
  [ "$status" -eq 0 ]
  [[ "$output" == *'q"2.html'* ]]
  [[ "$output" == *'abc'* ]]
}
