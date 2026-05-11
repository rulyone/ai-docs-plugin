#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/init-existing.sh)"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
}
teardown() { teardown_tmp_test_dir; }

@test "writes config with public visibility" {
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  [[ "$output" == *"Config saved at: $HOME/.config/ai-docs/config.json"* ]]
  grep -q '"repo": "alice/ai-docs"' "$HOME/.config/ai-docs/config.json"
  grep -q '"visibility": "public"' "$HOME/.config/ai-docs/config.json"
  grep -q '"provider": "github-pages"' "$HOME/.config/ai-docs/config.json"
}

@test "writes config with private visibility" {
  run "$SCRIPT" --owner bob --repo my-docs --visibility private
  [ "$status" -eq 0 ]
  grep -q '"repo": "bob/my-docs"' "$HOME/.config/ai-docs/config.json"
  grep -q '"visibility": "private"' "$HOME/.config/ai-docs/config.json"
}

@test "fails when --owner missing" {
  run "$SCRIPT" --repo ai-docs --visibility public
  [ "$status" -ne 0 ]
  [[ "$output" == *"required"* ]]
}

@test "fails when --repo missing" {
  run "$SCRIPT" --owner alice --visibility public
  [ "$status" -ne 0 ]
  [[ "$output" == *"required"* ]]
}

@test "fails when --visibility missing" {
  run "$SCRIPT" --owner alice --repo ai-docs
  [ "$status" -ne 0 ]
  [[ "$output" == *"required"* ]]
}

@test "rejects invalid --visibility value" {
  run "$SCRIPT" --owner alice --repo ai-docs --visibility internal
  [ "$status" -ne 0 ]
  [[ "$output" == *"public"* ]]
  [[ "$output" == *"private"* ]]
}

@test "rejects unknown flag" {
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public --foo bar
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown arg"* ]]
}

@test "includes default_folders in written config" {
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  grep -q '"deck": "decks"' "$HOME/.config/ai-docs/config.json"
  grep -q '"report": "reports"' "$HOME/.config/ai-docs/config.json"
  grep -q '"general": "docs"' "$HOME/.config/ai-docs/config.json"
}
