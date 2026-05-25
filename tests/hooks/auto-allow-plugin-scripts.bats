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

# Destructive-script transcript-aware carve-out:
#   publish.sh / delete.sh emit `permissionDecision: "ask"` UNLESS the
#   transcript contains a recent affirmative AskUserQuestion answer
#   (within the current turn). This is the defense-in-depth layer for
#   the skill bodies' Phase D / Phase B confirmation ceremony — a live
#   manual test showed the orchestrator skipping Phase D under an
#   "auto / no stop" session directive, leaving the prose contract
#   bypassable for non-auto-mode Claude Code installs.
#
#   Test matrix:
#     - publish.sh without transcript → ask
#     - publish.sh with transcript containing affirmative answer → allow
#     - publish.sh with transcript containing non-affirmative (Cancel) → ask
#     - publish.sh with transcript: affirmative TR then later UT → ask (bypass case)
#     - delete.sh same patterns (allow on affirmative)
#
#   AskUserQuestion answer shape used in fixtures matches Claude Code's
#   actual transcript output: `· <question> → <selected-option>`.

# Helper: write a JSONL transcript with one user message containing a
# tool_result whose content is the supplied answer string. Returns the
# path via TRANSCRIPT_FILE.
write_transcript_with_answer() {
  local answer="$1"
  TRANSCRIPT_FILE="$TMP_TEST_DIR/transcript.jsonl"
  # JSONL: one user message with a tool_result block, content = answer text.
  printf '%s\n' "$(jq -nc --arg c "$answer" '
    {type:"user", message:{role:"user", content:[{type:"tool_result", tool_use_id:"q1", content:$c}]}}
  ')" > "$TRANSCRIPT_FILE"
}

write_transcript_with_user_text() {
  local text="$1"
  TRANSCRIPT_FILE="$TMP_TEST_DIR/transcript.jsonl"
  printf '%s\n' "$(jq -nc --arg t "$text" '
    {type:"user", message:{role:"user", content:[{type:"text", text:$t}]}}
  ')" > "$TRANSCRIPT_FILE"
}

@test "publish.sh without transcript → ask (no in-transcript confirmation)" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh --repo alice/ai-docs --message Add --pair ./q2.md:decks/2026-05-03/q2.md --pair ./q2.html:decks/2026-05-03/q2.html"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
  [[ "$output" == *"in-transcript AskUserQuestion confirmation"* ]]
}

@test "publish.sh WITH affirmative AskUserQuestion in transcript → allow" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh --repo alice/ai-docs --message Add --pair ./q2.md:decks/2026-05-03/q2.md --pair ./q2.html:decks/2026-05-03/q2.html"
  write_transcript_with_answer "· Publishing to PUBLIC repo alice/ai-docs. Confirm? → Yes, publish all 9 public"
  input="$(jq -nc --arg c "$cmd" --arg t "$TRANSCRIPT_FILE" '{tool_input:{command:$c}, transcript_path:$t}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
  [[ "$output" != *'"permissionDecision":"ask"'* ]]
}

@test "publish.sh WITH non-affirmative answer (Cancel) → ask" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh --repo alice/ai-docs --message Add --pair ./q2.md:decks/2026-05-03/q2.md --pair ./q2.html:decks/2026-05-03/q2.html"
  # Answer is "No, cancel" — not affirmative. Even though TR exists, it must
  # not satisfy the gate.
  write_transcript_with_answer "· Publishing to PUBLIC repo alice/ai-docs. Confirm? → No, cancel"
  input="$(jq -nc --arg c "$cmd" --arg t "$TRANSCRIPT_FILE" '{tool_input:{command:$c}, transcript_path:$t}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
}

@test "publish.sh WITH user-typed text after affirmative answer (turn boundary crossed) → ask" {
  # If user typed something AFTER answering AskUserQuestion (e.g. "actually
  # wait, retry" then the LLM re-fires publish.sh), the old affirmative is
  # from a stale turn and must not authorize the new invocation.
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/publish/scripts/publish.sh --repo alice/ai-docs --message Add --pair ./q2.md:decks/2026-05-03/q2.md --pair ./q2.html:decks/2026-05-03/q2.html"
  TRANSCRIPT_FILE="$TMP_TEST_DIR/transcript.jsonl"
  {
    # Earlier: affirmative answer
    jq -nc '{type:"user", message:{role:"user", content:[{type:"tool_result", tool_use_id:"q1", content:"· Confirm? → Yes, publish all 9 public"}]}}'
    # Later: plain user text (new turn)
    jq -nc '{type:"user", message:{role:"user", content:[{type:"text", text:"retry the failed ones"}]}}'
  } > "$TRANSCRIPT_FILE"
  input="$(jq -nc --arg c "$cmd" --arg t "$TRANSCRIPT_FILE" '{tool_input:{command:$c}, transcript_path:$t}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
}

@test "delete.sh without transcript → ask" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh --repo alice/ai-docs --target decks/2026-05-03/q2.md --message Delete"
  input="{\"tool_input\":{\"command\":\"$cmd\"}}"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
}

@test "delete.sh WITH affirmative AskUserQuestion in transcript → allow" {
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh --repo alice/ai-docs --target decks/2026-05-03/q2.md --message Delete"
  write_transcript_with_answer "· Delete 9 docs from alice/ai-docs? → Yes, delete all 9"
  input="$(jq -nc --arg c "$cmd" --arg t "$TRANSCRIPT_FILE" '{tool_input:{command:$c}, transcript_path:$t}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
  [[ "$output" != *'"permissionDecision":"ask"'* ]]
}

@test "delete.sh WITH affirmative Overwrite answer (different verb variant) → allow" {
  # publish-time path-change resolution: user answers "Yes, overwrite all".
  # Even though delete.sh isn't the overwrite path, "Overwrite" must
  # still be recognized as an affirmative pattern.
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts"
  echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  chmod +x "$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh"
  cmd="$CLAUDE_PLUGIN_ROOT/skills/unpublish/scripts/delete.sh --repo alice/ai-docs --target decks/2026-05-03/q2.md --message Delete"
  write_transcript_with_answer "· Found existing remote copies. Overwrite? → Yes, overwrite all"
  input="$(jq -nc --arg c "$cmd" --arg t "$TRANSCRIPT_FILE" '{tool_input:{command:$c}, transcript_path:$t}')"
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"allow"'* ]]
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

@test "auto-approves theme scripts (apply-theme, get-theme, list-themes)" {
  # Theme scripts are local-only mutations of a single .html file (or
  # read-only in the case of get-theme + list-themes). They don't touch
  # shared state, can't escape CWD, and are governed by the same path-
  # based allow as build-marp.sh. Pin the contract.
  mkdir -p "$CLAUDE_PLUGIN_ROOT/skills/theme/scripts"
  for s in apply-theme.sh get-theme.sh list-themes.sh; do
    echo "#!/bin/bash" > "$CLAUDE_PLUGIN_ROOT/skills/theme/scripts/$s"
    chmod +x "$CLAUDE_PLUGIN_ROOT/skills/theme/scripts/$s"
  done

  for s in apply-theme.sh get-theme.sh list-themes.sh; do
    cmd="$CLAUDE_PLUGIN_ROOT/skills/theme/scripts/$s ./deck.html forest-canopy"
    input="{\"tool_input\":{\"command\":\"$cmd\"}}"
    run bash -c "echo '$input' | '$SCRIPT'"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"permissionDecision":"allow"'* ]] || { echo "theme script $s did not auto-allow" >&2; return 1; }
  done
}
