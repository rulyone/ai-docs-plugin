#!/usr/bin/env bash
# PreToolUse hook on the Task tool: prevents the orchestrator from re-
# dispatching a paused subagent without an intervening user message.
#
# Why: when a subagent emits a non-success message (no success opener like
# `Published:` / `Unpublished:` — historically the publisher's contract,
# now preserved as the canonical success-shape any subagent can emit), the
# contract is to surface verbatim and STOP. Some orchestrator runtimes
# misinterpret the subagent's pause as a question to themselves, fabricate
# an answer (typically "yes" at a destructive-confirmation prompt), and
# re-dispatch the subagent with the synthesized answer in its prompt. That
# silently bypasses any Cardinal Rule the subagent enforces. This hook
# makes the contract structural rather than prose-only.
#
# Post-B3 (publisher subagent removed), the only remaining subagent is
# ai-docs-builder. The hook still applies: builder pauses on its own
# Mermaid-render confirmations etc., and the same forging risk exists.
#
# Algorithm (single pass over the transcript, last 200 lines for perf):
#   For each line, track:
#     - last_matching_task_id: the tool_use_id of the most recent Task
#       dispatch with the same subagent_type as the about-to-fire dispatch
#     - last_matching_was_success: whether that Task's tool_result starts
#       with `Published:` or `Unpublished:`
#   On a real user-text turn (content has a {type:"text"} block, NOT a
#   {type:"tool_result"} block), reset both fields — the user's message is
#   the legitimate "next instruction" the orchestrator was waiting for.
#
#   At end of scan: if last_matching_task_id is non-empty AND it was NOT a
#   success, the about-to-fire dispatch is forging consent → DENY.
#
# Behavior contract (per Claude Code hooks reference):
#   exit 0 + canonical hookSpecificOutput JSON: decision applied
#   exit 0 + empty stdout: NO DECISION (fall through)
#   We never use exit 1/2 — failures fall open (no decision).
#
# Bash 3.2 compatible. Requires jq.

set -uo pipefail

input="$(cat)"
[[ -n "$input" ]] || exit 0

command -v jq >/dev/null 2>&1 || exit 0

# Only fire on the Task tool. Anything else falls through silently.
tool_name="$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)"
[[ "$tool_name" = "Task" ]] || exit 0

# Subagent identity. If the dispatch has no subagent_type, we have no
# contract to enforce — fall through.
current_subagent="$(printf '%s' "$input" | jq -r '.tool_input.subagent_type // empty' 2>/dev/null)"
[[ -n "$current_subagent" ]] || exit 0

# Transcript must exist to scan. Missing/unreadable → fall through (fail
# open). We never want a transcript-IO bug to block the user's tools.
transcript_path="$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)"
[[ -n "$transcript_path" && -f "$transcript_path" ]] || exit 0

# State tracked across the scan.
last_matching_task_id=""
last_matching_was_success="false"

# Walk the last 200 lines. That's plenty for any single turn's worth of
# context and bounds the cost (each line invokes jq up to 3 times).
while IFS= read -r line; do
  [[ -n "$line" ]] || continue

  type="$(printf '%s' "$line" | jq -r '.type // empty' 2>/dev/null)"

  if [[ "$type" = "assistant" ]]; then
    # Look for a Task tool_use with our subagent_type. Capture its id.
    matched_id="$(printf '%s' "$line" | jq -r --arg st "$current_subagent" '
      (.message.content // [])
      | map(select(.type == "tool_use" and .name == "Task" and .input.subagent_type == $st))
      | .[0].id // empty
    ' 2>/dev/null)"
    if [[ -n "$matched_id" ]]; then
      last_matching_task_id="$matched_id"
      last_matching_was_success="false"
    fi
  elif [[ "$type" = "user" ]]; then
    # If this is the tool_result for our last matching Task, classify
    # success vs pause by the opener of its content text.
    if [[ -n "$last_matching_task_id" ]]; then
      result_text="$(printf '%s' "$line" | jq -r --arg id "$last_matching_task_id" '
        (.message.content // [])
        | map(select(.type == "tool_result" and .tool_use_id == $id))
        | .[0].content
        | if type == "string" then .
          elif type == "array" then (map(.text // "") | join("\n"))
          else "" end
      ' 2>/dev/null)"
      if [[ -n "$result_text" && "$result_text" != "null" ]]; then
        case "$result_text" in
          Published:*|Unpublished:*) last_matching_was_success="true" ;;
        esac
      fi
    fi

    # Real user text message? (content array has a {type: "text"} block,
    # NOT just tool_result blocks.) Reset state.
    has_user_text="$(printf '%s' "$line" | jq -r '
      (.message.content // [])
      | map(select(.type == "text"))
      | length > 0
    ' 2>/dev/null)"
    if [[ "$has_user_text" = "true" ]]; then
      last_matching_task_id=""
      last_matching_was_success="false"
    fi
  fi
done < <(tail -n 200 "$transcript_path")

# Decision time.
if [[ -n "$last_matching_task_id" && "$last_matching_was_success" = "false" ]]; then
  reason="Refusing to re-dispatch the ${current_subagent} subagent without user input. The previous dispatch paused (final message did not start with Published: or Unpublished:), which means the agent is awaiting the user next instruction. Re-dispatching now would forge that confirmation. Surface the previous pause message verbatim to the user and wait for their NEXT message before any new dispatch."
  jq -nc --arg reason "$reason" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
fi

# No forging detected — silent fall-through (no decision).
exit 0
