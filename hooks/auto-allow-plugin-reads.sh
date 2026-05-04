#!/usr/bin/env bash
# PreToolUse hook: auto-approve `Read` calls when the target file lives inside
# this plugin's own root, so end users aren't prompted to approve every recipe
# or template lookup the plugin's subagents need to do their job.
#
# Behavior contract (per Claude Code hooks reference):
#   stdin: JSON tool-call envelope; we read .tool_input.file_path.
#   exit 0 + canonical JSON on stdout: auto-approve. The schema is
#     {"hookSpecificOutput": {"hookEventName": "PreToolUse",
#                             "permissionDecision": "allow",
#                             "permissionDecisionReason": "..."}}
#     The legacy {"decision":"allow"} form is silently ignored by current
#     Claude Code, so do NOT use it.
#   exit 0 + empty stdout: NO DECISION. Claude Code falls through to the
#     normal permission flow exactly as if no hook had run. This is what we
#     return whenever our scope-check says "this isn't a plugin-internal
#     file" — the user's own deny rules still apply, and prompts still
#     appear for paths outside the plugin.
#   exit 1 (or any non-2 non-zero): SURFACED AS A "non-blocking hook error"
#     in Claude Code's UI even though it's functionally identical to exit 0
#     with empty stdout. We avoid it on purpose — exit 0 is the silent path.
#   exit 2: would BLOCK the tool. We never use this.
#
# Scope is intentionally narrow: only Read, only paths under ${CLAUDE_PLUGIN_ROOT}.
# Bash 3.2 compatible (no `declare -A`, no `mapfile`).

set -uo pipefail

plugin_root="${CLAUDE_PLUGIN_ROOT:-}"
[[ -n "$plugin_root" ]] || exit 0
[[ -d "$plugin_root" ]] || exit 0

input="$(cat)"
[[ -n "$input" ]] || exit 0

# Extract tool_input.file_path. Prefer jq for correctness; fall back to a
# best-effort sed match so the hook still works on machines without jq.
if command -v jq >/dev/null 2>&1; then
  file_path="$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"
else
  file_path="$(
    printf '%s' "$input" \
      | tr '\n' ' ' \
      | sed -nE 's/.*"file_path"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p'
  )"
fi

[[ -n "$file_path" ]] || exit 0

# Resolve to absolute paths for prefix comparison. We accept absolute file_paths
# verbatim (Claude Code passes absolute paths in tool_input.file_path) and only
# do lexical resolution for the rare relative case. We DO NOT canonicalise
# symlinks or `..` segments — naive prefix-match is intentionally conservative:
# a path containing `..` that escapes the plugin root won't prefix-match, so it
# correctly falls through to the user's normal permission flow rather than
# being silently approved.
case "$file_path" in
  /*) abs_file="$file_path" ;;
  *)  abs_file="$(pwd)/$file_path" ;;
esac
case "$plugin_root" in
  /*) abs_root="$plugin_root" ;;
  *)  abs_root="$(pwd)/$plugin_root" ;;
esac

# Strip any trailing slash from the root so the prefix match is unambiguous.
abs_root="${abs_root%/}"

case "$abs_file" in
  "$abs_root"/*)
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"path is inside CLAUDE_PLUGIN_ROOT"}}\n'
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
