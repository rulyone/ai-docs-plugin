#!/usr/bin/env bash
# PreToolUse hook: auto-approve `Bash` calls when the command is a direct
# invocation of a script inside this plugin's own root, so end users aren't
# prompted to approve every build-marp.sh / build-pandoc.sh / publish.sh
# invocation the plugin's subagents make.
#
# Scope (intentionally narrow):
#   - The command's FIRST TOKEN must be a path starting with
#     ${CLAUDE_PLUGIN_ROOT}/. So `script.sh arg1 arg2` qualifies; `bash
#     script.sh ...` does not (first token is "bash").
#   - The command must NOT contain ANY shell metacharacters that could
#     chain or rewrap the call: ; && || | & > < ` $(. So `script.sh foo`
#     qualifies; `script.sh && rm -rf /` does not, `script.sh 2>&1` does
#     not, `script.sh > out.log` does not.
#
# Trust model: this matches the same delegation as auto-allow-plugin-reads.sh
# — the user opted into running the plugin's scripts when they installed it.
# Anything outside that exact shape falls through to normal permission
# prompts; users can still approve a one-off `script.sh 2>&1` interactively
# without us widening the auto-approve rule.
#
# Carve-out for publish.sh / delete.sh:
# The skill orchestrator (publish/SKILL.md Phase D, unpublish/SKILL.md
# Phase B) is supposed to collect the user's explicit `Yes` via
# AskUserQuestion in the main thread BEFORE invoking the destructive
# script. A live manual test caught the orchestrator skipping Phase D
# under an "auto / no stop" session directive — the prose-only contract
# was bypassable. Auto-mode Claude Code installs catch this at the
# auto-mode classifier layer; default-mode installs don't, leaving the
# bypass exploitable.
#
# This hook now scans the transcript: if the most recent transcript
# event before the destructive invocation is an `AskUserQuestion`
# `tool_result` containing an affirmative answer (`→ Yes`, `→ Confirm`,
# `→ Publish`, `→ Delete`, `→ Overwrite`, `→ OK`, `→ Proceed`), the
# call auto-allows (no double-prompt — Phase D ran). Otherwise it emits
# `permissionDecision: "ask"` so Claude Code's permission UI prompts
# the user, surfacing the bypass before the destructive call lands.
# History: an earlier revision of this hook emitted an enriched "ask"
# with live-URL preview unconditionally. That version double-prompted
# when Phase D fired. This revision threads the needle: ask ONLY when
# the orchestrator skipped the confirmation ceremony.
#
# Behavior contract (per Claude Code hooks reference):
#   stdin: JSON tool-call envelope; we read .tool_input.command.
#   exit 0 + canonical hookSpecificOutput JSON on stdout: auto-approve.
#   exit 0 + empty stdout: NO DECISION (fall through to normal permission flow).
#     Used whenever our scope-check says "this isn't a plugin-internal script
#     invocation" — the user gets the standard permission prompt.
#   exit 1: SURFACED AS A "non-blocking hook error" in Claude Code's UI even
#     though it doesn't block the tool. We avoid it on purpose — exit 0 with
#     no JSON is the silent fall-through path.
#   exit 2: would BLOCK the tool. We never use this.
#
# Bash 3.2 compatible.

set -uo pipefail

plugin_root="${CLAUDE_PLUGIN_ROOT:-}"
[[ -n "$plugin_root" ]] || exit 0
[[ -d "$plugin_root" ]] || exit 0

input="$(cat)"
[[ -n "$input" ]] || exit 0

# Extract tool_input.command + transcript_path. Prefer jq; sed fallback.
if command -v jq >/dev/null 2>&1; then
  command_str="$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)"
  transcript_path="$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)"
else
  command_str="$(
    printf '%s' "$input" \
      | tr '\n' ' ' \
      | sed -nE 's/.*"command"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p'
  )"
  transcript_path="$(
    printf '%s' "$input" \
      | tr '\n' ' ' \
      | sed -nE 's/.*"transcript_path"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p'
  )"
fi

[[ -n "$command_str" ]] || exit 0

# Reject any command that carries shell metacharacters which could chain a
# second command, redirect output, or substitute a subshell. The list is
# intentionally exhaustive — we'd rather fall through to a user prompt than
# auto-approve a clever embedding.
#
# shellcheck disable=SC2016
# The `$(` and `` ` `` patterns are intentionally LITERAL characters used for
# pattern-match exclusion, NOT command substitution. Single quotes are correct.
case "$command_str" in
  *';'*|*'&&'*|*'||'*|*'|'*|*'&'*|*'>'*|*'<'*|*'`'*|*'$('*|*$'\n'*|*$'\t'*) exit 0 ;;
esac

# First token = the executable path. Bash word-splitting on spaces is fine
# here because we already rejected anything fancier above.
first_token="${command_str%% *}"
[[ -n "$first_token" ]] || exit 0

# Resolve plugin_root to absolute and strip any trailing slash so the prefix
# match below is unambiguous (mirrors auto-allow-plugin-reads.sh).
case "$plugin_root" in
  /*) abs_root="$plugin_root" ;;
  *)  abs_root="$(pwd)/$plugin_root" ;;
esac
abs_root="${abs_root%/}"

# Bash 3.2-compatible canonicalize: resolves `..` and symlinks. Target must
# exist. We canonicalize BOTH abs_root AND first_token before the prefix match
# so an attacker can't smuggle `${abs_root}/foo/../../outside/evil.sh` past a
# textual prefix check, AND so symlinked dev installs (where CLAUDE_PLUGIN_ROOT
# is a symlink but the script is invoked via the resolved real path, or vice
# versa) still auto-approve correctly.
canon() {
  local p="$1"
  if [[ -d "$p" ]]; then
    (cd "$p" && pwd -P)
  elif [[ -e "$p" ]]; then
    local d b
    d="$(cd "$(dirname "$p")" && pwd -P)" || return 1
    b="$(basename "$p")"
    printf '%s/%s\n' "$d" "$b"
  else
    return 1
  fi
}

canon_root="$(canon "$abs_root" 2>/dev/null)" || exit 0
canon_root="${canon_root%/}"
# first_token may legitimately not exist on disk (e.g. tests stage no script);
# fall through to a normal permission prompt rather than ship a noisy error.
canon_token="$(canon "$first_token" 2>/dev/null)" || exit 0

# Transcript-aware confirmation check for destructive scripts. Returns 0
# if the most recent user-message event in the transcript is an
# AskUserQuestion `tool_result` with affirmative content (within the
# current turn — i.e. no plain user-typed text since that answer). Else
# returns nonzero. Fail-closed on any error (treat as not-confirmed) so
# the hook prompts the user via "ask" instead of silently allowing.
has_recent_affirmative_confirm() {
  local transcript="${1:-}"
  [[ -n "$transcript" && -f "$transcript" ]] || return 1
  command -v jq >/dev/null 2>&1 || return 1

  # Last 200 transcript lines is plenty for one turn. Per-line jq emits
  # one token per user-message content block:
  #   TR:<text>  — tool_result content (any tool — we filter by pattern below)
  #   UT:<text>  — user-typed text
  local events
  events="$(tail -n 200 "$transcript" 2>/dev/null | jq -r '
    select(.type == "user")
    | .message.content // []
    | .[]
    | if .type == "tool_result" then
        "TR:" + (
          .content
          | if type == "string" then .
            elif type == "array" then (map(.text? // "") | join(" "))
            else tostring end
        )
      elif .type == "text" then
        "UT:" + .text
      else empty end
  ' 2>/dev/null)"

  [[ -n "$events" ]] || return 1

  # Reverse the chronologically-ordered events into LIFO order via awk
  # (bash 3.2 lacks `tac` and `tail -r` is macOS-only).
  local reversed
  reversed="$(printf '%s\n' "$events" | awk '{a[NR]=$0} END {for(i=NR;i>=1;i--) print a[i]}')"

  # Walk the reversed events: an AskUserQuestion answer's content always
  # carries an arrow `→` (Unicode U+2192) followed by the selected option
  # label. Affirmative options in publish/unpublish SKILL.md start with
  # one of: Yes, Confirm, Approve, Publish, Delete, Overwrite, OK,
  # Proceed (case-insensitive). The first occurrence (most recent event)
  # decides: if it's an affirmative TR, we're good; if it's a plain UT
  # or a non-affirmative TR, the confirmation ceremony was bypassed.
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    case "$line" in
      UT:*)
        # Hit user-typed text before finding an affirmative TR — bypass.
        return 1
        ;;
      TR:*)
        # Match the AskUserQuestion answer shape: `→ <Affirmative...>`.
        # Use case-insensitive grep; bash 3.2 has no [[:lower:]] regex
        # support in [[ ]] for our pattern needs.
        if printf '%s' "${line#TR:}" \
             | grep -qiE '(→|->)[[:space:]]*(yes|confirm|approve|publish|delete|overwrite|proceed|ok)\b'
        then
          return 0
        fi
        # Non-affirmative tool_result. Keep scanning backward — the
        # actual confirmation might be earlier in the same turn (rare
        # but possible if the orchestrator fires multiple AskUserQuestion
        # rounds for overwrite resolution etc.).
        ;;
    esac
  done <<< "$reversed"

  return 1
}

case "$canon_token" in
  "$canon_root"/skills/publish/scripts/publish.sh|"$canon_root"/skills/unpublish/scripts/delete.sh)
    # Destructive — gate on transcript-visible AskUserQuestion confirm.
    if has_recent_affirmative_confirm "$transcript_path"; then
      printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"destructive script auto-approved: in-transcript AskUserQuestion affirmative answer found"}}\n'
    else
      printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Destructive script invocation without an in-transcript AskUserQuestion confirmation. Expected the skill body (publish/SKILL.md Phase D, unpublish/SKILL.md Phase B) to fire an explicit Yes/No prompt first. Allowing this without that ceremony bypasses the skill contract."}}\n'
    fi
    exit 0
    ;;
  "$canon_root"/*)
    # Non-destructive plugin-internal script: auto-allow.
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"plugin-internal script invocation"}}\n'
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
