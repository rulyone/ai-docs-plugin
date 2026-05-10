#!/usr/bin/env bats

load ../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script hooks/build-error-context.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "marp not found → emits install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"marp deck.md"},"tool_response":{"output":"bash: marp: command not found","interrupted":false}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"marp"* ]]
  [[ "$output" == *"npm i -g @marp-team/marp-cli"* ]]
  [[ "$output" == *'"hookEventName":"PostToolUse"'* ]]
  [[ "$output" == *'"additionalContext"'* ]]
}

@test "npx marp-team/marp-cli failure → emits install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"npx --yes @marp-team/marp-cli x.md"},"tool_response":{"output":"npm ERR! ENOENT"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"marp"* ]]
}

@test "pandoc not found → emits brew install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"pandoc x.md"},"tool_response":{"output":"bash: pandoc: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"pandoc"* ]]
  [[ "$output" == *"brew install"* ]]
}

@test "gh not installed → emits gh install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"gh repo create x"},"tool_response":{"output":"bash: gh: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh"* ]]
  [[ "$output" == *"brew install gh"* ]]
}

@test "gh not authenticated → emits gh auth login hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"gh repo create x"},"tool_response":{"output":"error: To get started with GitHub CLI, please run:  gh auth login"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh auth login"* ]]
}

@test "unrelated bash failure → silent (no output)" {
  input='{"tool_name":"Bash","tool_input":{"command":"ls /nope"},"tool_response":{"output":"ls: /nope: No such file or directory"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "non-Bash tool input → silent" {
  input='{"tool_name":"Read","tool_input":{"file_path":"foo"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "empty stdin → silent" {
  run bash -c "printf '' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Bash success (no error output) → silent" {
  input='{"tool_name":"Bash","tool_input":{"command":"marp deck.md"},"tool_response":{"output":"deck.html","interrupted":false}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "marp substring in unrelated command → does not fire" {
  input='{"tool_name":"Bash","tool_input":{"command":"echo marpish"},"tool_response":{"output":"bash: marpish: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
