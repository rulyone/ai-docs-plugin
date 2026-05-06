#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/setup-wizard.sh)"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
}
teardown() { teardown_tmp_test_dir; }

@test "halts when gh is not authenticated" {
  stub_bin gh $'#!/bin/bash\nif [[ "$1" == "auth" && "$2" == "status" ]]; then exit 1; fi\nexit 0\n'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -ne 0 ]
  [[ "$output" == *"gh auth"* || "$output" == *"not authenticated"* ]]
}

@test "creates repo, enables Pages, persists config when authenticated" {
  # Stub bypasses --jq; for the GET README sha call return empty (post-jq output for missing field).
  stub_bin gh $'#!/bin/bash
if [[ "$1" == "auth" && "$2" == "status" ]]; then exit 0; fi
if [[ "$1" == "repo" && "$2" == "create" ]]; then echo "Created"; exit 0; fi
if [[ "$1" == "api" ]]; then
  case "$2" in
    *pages*) echo "{}"; exit 0 ;;
    *contents/README.md*)
      # If --jq is present (GET sha call), emit empty (no sha key); else PUT call, emit {}.
      for a in "$@"; do
        if [[ "$a" == "--jq" ]]; then echo ""; exit 0; fi
      done
      echo "{}"; exit 0
      ;;
  esac
fi
exit 0
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  test -f "$HOME/.config/ai-docs/config.json"
  grep -q '"repo": "alice/ai-docs"' "$HOME/.config/ai-docs/config.json"
}

@test "fails on bad args" {
  # Both required args present is the success path (covered above);
  # missing either should fail with the validation message.
  run "$SCRIPT" --owner alice
  [ "$status" -ne 0 ]
  run "$SCRIPT" --repo ai-docs
  [ "$status" -ne 0 ]
  run "$SCRIPT"
  [ "$status" -ne 0 ]
}
