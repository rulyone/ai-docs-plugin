#!/usr/bin/env bats

load ../helpers

setup() {
  setup_tmp_test_dir
  HOOK="$(plugin_script hooks/no-subagent-redispatch.sh)"
  TRANSCRIPT="$TMP_TEST_DIR/transcript.jsonl"
  : > "$TRANSCRIPT"
  HOOK_INPUT="$TMP_TEST_DIR/hook_input.json"
}
teardown() { teardown_tmp_test_dir; }

# Synthetic-transcript builders. Each appends one .jsonl line to $TRANSCRIPT.
# The Claude Code transcript format is one JSON object per line, with
# `type: "assistant"|"user"` and `message.content` as either a string or an
# array of content blocks ({type: "text"|"tool_use"|"tool_result"}).

write_user_text() {
  local text="$1"
  jq -nc --arg t "$text" '{
    type: "user",
    message: { role: "user", content: [{type: "text", text: $t}] }
  }' >> "$TRANSCRIPT"
}

write_task_dispatch() {
  local subagent="$1"
  local tool_use_id="$2"
  jq -nc --arg st "$subagent" --arg id "$tool_use_id" '{
    type: "assistant",
    message: {
      role: "assistant",
      content: [
        { type: "tool_use", id: $id, name: "Task",
          input: { subagent_type: $st, prompt: "MODE: delete\nSLUG: q2", description: "x" } }
      ]
    }
  }' >> "$TRANSCRIPT"
}

write_task_result() {
  local tool_use_id="$1"
  local result_text="$2"
  jq -nc --arg id "$tool_use_id" --arg r "$result_text" '{
    type: "user",
    message: {
      role: "user",
      content: [{type: "tool_result", tool_use_id: $id, content: $r}]
    }
  }' >> "$TRANSCRIPT"
}

# Build the hook input JSON the same shape Claude Code passes on stdin and
# write it to $HOOK_INPUT.
build_hook_input() {
  local subagent="$1"
  local tool_name="${2:-Task}"
  jq -nc --arg st "$subagent" --arg tp "$TRANSCRIPT" --arg tn "$tool_name" '{
    session_id: "test-session",
    transcript_path: $tp,
    cwd: ".",
    hook_event_name: "PreToolUse",
    tool_name: $tn,
    tool_input: { subagent_type: $st, prompt: "MODE: delete\nSLUG: q2", description: "y" }
  }' > "$HOOK_INPUT"
}

@test "first-ever dispatch (no prior Task in transcript) — falls through (no decision)" {
  write_user_text "unpublish q2"
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dispatch after a different subagent's pause — falls through" {
  write_user_text "do two things"
  write_task_dispatch "ai-docs:other-agent" "toolu_aaa"
  write_task_result "toolu_aaa" "I paused for input"
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dispatch after publisher SUCCESS (Unpublished: opener) — falls through" {
  write_user_text "unpublish q2"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "Unpublished: decks/q2.md, decks/q2.html. URL 404 in 1-3 min after next Pages build. CWD copies preserved."
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dispatch after publisher SUCCESS (Published: opener) — falls through" {
  write_user_text "publish q2"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "Published: https://alice.github.io/ai-docs/decks/q2.html (new). Pages deploy: 1-3 min for first publish, ~1 min for updates."
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dispatch after publisher pause WITH intervening user message — falls through" {
  write_user_text "unpublish q2"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "Delete decks/q2.md, decks/q2.html from your published repo? URL will 404 after next Pages deploy. (yes/no)"
  write_user_text "yes"
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dispatch after publisher pause WITHOUT intervening user message — DENIES (forging)" {
  write_user_text "unpublish q2"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "Delete decks/q2.md, decks/q2.html from your published repo? URL will 404 after next Pages deploy. (yes/no)"
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  decision="$(printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecision // empty')"
  [ "$decision" = "deny" ]
  reason="$(printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')"
  [[ "$reason" == *"forging"* || "$reason" == *"forge"* ]]
}

@test "dispatch after pause + user message + second pause WITHOUT user — DENIES" {
  write_user_text "unpublish q2"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "First pause"
  write_user_text "go ahead"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_bbb"
  write_task_result "toolu_bbb" "Second pause: confirm delete decks/q2.md? (yes/no)"
  build_hook_input "ai-docs:ai-docs-publisher"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  decision="$(printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecision // empty')"
  [ "$decision" = "deny" ]
}

@test "non-Task tool calls fall through unchanged" {
  write_user_text "unpublish q2"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "pause"
  build_hook_input "ai-docs:ai-docs-publisher" "Bash"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "missing transcript_path falls through (fail open, not closed)" {
  jq -nc '{
    session_id: "x",
    cwd: ".",
    hook_event_name: "PreToolUse",
    tool_name: "Task",
    tool_input: { subagent_type: "ai-docs:ai-docs-publisher", prompt: "x", description: "y" }
  }' > "$HOOK_INPUT"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "malformed input JSON falls through" {
  echo 'not-json' > "$HOOK_INPUT"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "empty subagent_type falls through (no contract to enforce)" {
  write_user_text "x"
  write_task_dispatch "ai-docs:ai-docs-publisher" "toolu_aaa"
  write_task_result "toolu_aaa" "pause"
  jq -nc --arg tp "$TRANSCRIPT" '{
    session_id: "x",
    transcript_path: $tp,
    cwd: ".",
    hook_event_name: "PreToolUse",
    tool_name: "Task",
    tool_input: { subagent_type: "", prompt: "x", description: "y" }
  }' > "$HOOK_INPUT"
  run bash -c "'$HOOK' < '$HOOK_INPUT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
