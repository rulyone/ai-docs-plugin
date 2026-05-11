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

# After the F refactor, publish.sh / delete.sh / setup-wizard.sh no longer
# get an enriched "ask" decision from this hook. The orchestrator
# (publish/SKILL.md Phase D, unpublish/SKILL.md Phase B, publish/SKILL.md
# Phase B) now collects the user's explicit Yes via AskUserQuestion in the
# main thread, and the publisher subagent refuses STAGE=commit without the
# corresponding *_CONFIRMED=yes token. A hook-level "ask" here would be a
# double-prompt over the same gate. These three scripts now auto-allow
# uniformly like every other plugin-internal script.
@test "publish.sh auto-allows uniformly (no enriched 'ask' carve-out)" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh --repo alice/ai-docs --message Add --pair ./q2.md:decks/2026-05-03/q2.md --pair ./q2.html:decks/2026-05-03/q2.html"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
  [[ "$output" != *'"permissionDecision":"ask"'* ]]
}

@test "delete.sh auto-allows uniformly (no enriched 'ask' carve-out)" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh --repo alice/ai-docs --target decks/2026-05-03/q2.md --message Delete"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
  [[ "$output" != *'"permissionDecision":"ask"'* ]]
}

@test "setup-wizard.sh auto-allows uniformly (no enriched 'ask' carve-out)" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/setup-wizard.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/setup-wizard.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/setup-wizard.sh --owner alice --repo ai-docs --visibility public"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
  [[ "$output" != *'"permissionDecision":"ask"'* ]]
}

@test "falls through when command contains an embedded newline (chained command after JSON-decoded \\n)" {
  # JSON-decoded `tool_input.command` carries literal newline bytes after `jq -r`.
  # A command like `script.sh foo<newline>rm -rf /tmp/evil` must NOT auto-allow:
  # bash would execute the second line. The metacharacter gate must reject \n.
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh foo"$'\n'"rm -rf /tmp/evil"
  # Build the JSON envelope safely: jq -Rs encodes the real newline as \n in JSON,
  # then the hook's `jq -r` decodes it back to a real newline before the case-glob.
  input="$(printf '%s' "$cmd" | jq -Rs '{tool_input:{command:.}}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when command contains an embedded tab" {
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh foo"$'\t'"rm -rf /tmp/evil"
  input="$(printf '%s' "$cmd" | jq -Rs '{tool_input:{command:.}}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "falls through when first token escapes plugin root via .. (textual prefix attack)" {
  # `${abs_root}/foo/../../outside/evil.sh` starts with `$abs_root/` lexically
  # but resolves outside the plugin tree. The hook must canonicalize the
  # first token before the prefix match, otherwise an attacker-crafted path
  # gets auto-allowed.
  # Place CLAUDE_PLUGIN_ROOT at a CHILD of TMP_TEST_DIR so the .. escape
  # lands genuinely outside the plugin tree.
  child_root="$TMP_TEST_DIR/plugin-home"
  mkdir -p "$child_root/skills/create"
  mkdir -p "$TMP_TEST_DIR/outside"
  echo "#!/bin/bash" > "$TMP_TEST_DIR/outside/evil.sh"
  chmod +x "$TMP_TEST_DIR/outside/evil.sh"
  export CLAUDE_PLUGIN_ROOT="$child_root"
  # `$child_root/skills/create/../../../outside/evil.sh` →
  # `$TMP_TEST_DIR/outside/evil.sh`, which is OUTSIDE $child_root.
  cmd="$child_root/skills/create/../../../outside/evil.sh"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "still auto-approves when CLAUDE_PLUGIN_ROOT is a symlinked dev install" {
  # Pins the UX-mitigation requirement: canonicalize BOTH abs_root AND
  # first_token. The dev-install scenario: CLAUDE_PLUGIN_ROOT is the symlink,
  # but the agent invokes the script via the REAL path (resolved by some
  # earlier tool). If only first_token is canonicalized, this regresses —
  # the resolved real first_token won't match the un-canonicalized
  # symlink-rooted abs_root prefix.
  real_root="$TMP_TEST_DIR/real-root"
  link_root="$TMP_TEST_DIR/symlink-root"
  mkdir -p "$real_root/skills/create/scripts"
  echo "#!/bin/bash" > "$real_root/skills/create/scripts/build-marp.sh"
  chmod +x "$real_root/skills/create/scripts/build-marp.sh"
  ln -s "$real_root" "$link_root"
  export CLAUDE_PLUGIN_ROOT="$link_root"
  # Invoke via the REAL path; abs_root will textually be the symlink path.
  cmd="$real_root/skills/create/scripts/build-marp.sh /some/path/doc.md"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
}

@test "still auto-approves read-only / build scripts (find-remote, status, build-marp)" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  for s in find-remote.sh status.sh _config.sh; do
    echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/$s"
    chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/$s"
  done

  # find-remote.sh: read-only tree query, safe to auto-approve.
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/find-remote.sh --repo alice/ai-docs --slug q2"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]

  # status.sh: read-only commits + pages.
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/status.sh --repo alice/ai-docs"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]

  # _config.sh: local-only config read/write, safe to auto-approve.
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/_config.sh read"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]

  # And the build script from the original test still works.
  cmd="$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh /some/path/doc.md"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
}
