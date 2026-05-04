#!/usr/bin/env bats

load ../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script hooks/auto-allow-plugin-scripts.sh)"
  # Pretend the tmp dir is the plugin root, then stage a fake plugin script
  # inside it for the allow-path tests.
  export CLAUDE_PLUGIN_ROOT="$TMP_TEST_DIR"
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/create/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh"
}
teardown() { teardown_tmp_test_dir; }

@test "approves a direct invocation of a plugin-internal script" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh /some/path/doc.md"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"hookEventName":"PreToolUse"'* ]]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
}

@test "falls through for a script outside CLAUDE_PLUGIN_ROOT" {
  cmd="/usr/local/bin/some-other-script.sh"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through for arbitrary bash commands (e.g. ls, cat)" {
  cmd="ls /tmp"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command chains with &&" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md && rm -rf /"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command uses || " {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md || echo failed"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command uses ;" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md ; echo done"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command uses a pipe" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md | tee log"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command uses a redirect (> or 2>&1)" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md > /tmp/log.out"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]

  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md 2>&1"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command uses backticks or \$( command substitution )" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh \`whoami\`"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]

  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh \$(whoami)"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when wrapped via 'bash <plugin script>' (first token is bash, not the script)" {
  cmd="bash $CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh doc.md"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when CLAUDE_PLUGIN_ROOT is unset" {
  cmd="/some/script.sh foo"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "unset CLAUDE_PLUGIN_ROOT; echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when stdin has no command" {
  input='{"tool_input":{"file_path":"/tmp/x.md"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "does NOT approve a path that contains the plugin root only as a substring" {
  # E.g. /Users/foo/ai-docs-evil/script.sh must not match /Users/foo/ai-docs.
  evil_dir="${CLAUDE_PLUGIN_ROOT}-evil"
  mkdir -p "$evil_dir/scripts"
  echo "#!/bin/bash" > "$evil_dir/scripts/build.sh"
  chmod +x "$evil_dir/scripts/build.sh"
  cmd="$evil_dir/scripts/build.sh doc.md"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}
