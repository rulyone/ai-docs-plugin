#!/usr/bin/env bats

load ../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script hooks/auto-allow-plugin-reads.sh)"
  # Pretend the tmp dir is the plugin root for these tests, so we don't depend
  # on the real plugin directory layout.
  export CLAUDE_PLUGIN_ROOT="$TMP_TEST_DIR"
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/create/recipes"
  echo "test recipe" > "$CLAUDE_PLUGIN_ROOT/skills/create/recipes/general-html.md"
}
teardown() { teardown_tmp_test_dir; }

@test "approves Read of a file inside CLAUDE_PLUGIN_ROOT" {
  inside="$CLAUDE_PLUGIN_ROOT/skills/create/recipes/general-html.md"
  input="{\"tool_input\":{\"file_path\":\"$inside\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"hookEventName":"PreToolUse"'* ]]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
}

@test "falls through silently (exit 0, empty stdout) for a path outside CLAUDE_PLUGIN_ROOT" {
  outside="/etc/passwd"
  input="{\"tool_input\":{\"file_path\":\"$outside\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when CLAUDE_PLUGIN_ROOT is unset" {
  inside="$CLAUDE_PLUGIN_ROOT/skills/create/recipes/general-html.md"
  input="{\"tool_input\":{\"file_path\":\"$inside\"}}"
  run bash -c "unset CLAUDE_PLUGIN_ROOT; echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when CLAUDE_PLUGIN_ROOT points at a non-existent dir" {
  input="{\"tool_input\":{\"file_path\":\"/some/file.md\"}}"
  run env CLAUDE_PLUGIN_ROOT=/no/such/dir/here bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when stdin has no file_path" {
  input='{"tool_input":{"command":"ls"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when stdin is empty" {
  run bash -c "printf '' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "approves regardless of jq availability (PATH stripped)" {
  inside="$CLAUDE_PLUGIN_ROOT/skills/create/recipes/general-html.md"
  input="{\"tool_input\":{\"file_path\":\"$inside\"}}"
  # Strip PATH so jq is unfindable; sed/grep fallback should still work because
  # /usr/bin and /bin are added back via a minimal fallback PATH.
  run env -i HOME="$HOME" PATH="/usr/bin:/bin" CLAUDE_PLUGIN_ROOT="$CLAUDE_PLUGIN_ROOT" \
    bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"hookEventName":"PreToolUse"'* ]]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
}

@test "does NOT approve a path that contains the plugin root only as a substring" {
  # E.g. /Users/foo/ai-docs-evil/secret.md must not match /Users/foo/ai-docs.
  sibling="${CLAUDE_PLUGIN_ROOT}-evil/secret.md"
  mkdir -p "$(dirname "$sibling")"
  echo "secret" > "$sibling"
  input="{\"tool_input\":{\"file_path\":\"$sibling\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}
