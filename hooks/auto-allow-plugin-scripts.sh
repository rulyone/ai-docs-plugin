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
# Why no "ask" carve-out for publish.sh / delete.sh / setup-wizard.sh:
# After the F refactor, the skill orchestrator (publish/SKILL.md Phase D,
# unpublish/SKILL.md Phase B, publish/SKILL.md Phase B for setup) collects
# the user's explicit `Yes` via AskUserQuestion in the main thread BEFORE
# the subagent dispatches the destructive script. The publisher subagent
# refuses STAGE=commit without the matching `PUBLIC_CONFIRMED=yes` /
# `OVERWRITE_CONFIRMED=yes` / `SLUG_CONFIRMED=yes` token. An additional
# hook-level "ask" would be a double-prompt covering the same ground.
# History: an earlier revision of this hook DID emit an enriched "ask"
# decision with live-URL preview for those three scripts; that became
# redundant once the orchestrator owned the confirmation gate.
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

# Extract tool_input.command. Prefer jq for correctness; fall back to a
# best-effort sed match so the hook still works on machines without jq.
if command -v jq >/dev/null 2>&1; then
  command_str="$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)"
else
  command_str="$(
    printf '%s' "$input" \
      | tr '\n' ' ' \
      | sed -nE 's/.*"command"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p'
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

case "$canon_token" in
  "$canon_root"/*)
    # All plugin-internal scripts auto-approve uniformly. publish.sh /
    # delete.sh / setup-wizard.sh used to emit `permissionDecision: "ask"`
    # with an enriched preview as a deterministic destructive-action gate,
    # but that responsibility moved to the skill orchestrator after the F
    # refactor: publish/SKILL.md Phase D and unpublish/SKILL.md Phase B
    # collect explicit `Yes` answers via AskUserQuestion in the main
    # thread, and the publisher subagent refuses STAGE=commit without the
    # corresponding `*_CONFIRMED=yes` token. Keeping the hook's "ask"
    # carve-out would now double-prompt the user.
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"plugin-internal script invocation"}}\n'
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
