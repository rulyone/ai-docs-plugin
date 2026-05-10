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
# Carve-out for remote-mutating scripts: publish.sh, delete.sh, and
# setup-wizard.sh emit `permissionDecision: "ask"` with a rich
# `permissionDecisionReason` that previews the proposed action (live URL
# for publish, full path for delete, repo name + visibility for setup) AND
# tells the user how to change the destination ("DENY and tell the agent
# your preferred folder/name"). Claude Code surfaces the reason in the
# permission prompt, so the user sees what's about to happen and has a
# clear path to override the default before it's applied. This is the
# deterministic gate; prompt-level "ask before publish" instructions alone
# can't enforce it (see the Phase 4 manual-smoke debrief).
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
    # Carve-out: scripts that mutate remote state get an enriched "ask"
    # decision so the user sees the resolved arguments + what they can do
    # to change them. Other plugin-internal scripts auto-approve.
    script_name="${first_token##*/}"
    case "$script_name" in
      publish.sh|delete.sh|setup-wizard.sh)
        # Parse args to build a script-specific preview. The publisher quotes
        # multi-word arguments (e.g. --message "Add q2", --pair "./a:b"), so a
        # naive IFS split keeps surrounding " glued to tokens and corrupts the
        # extracted dest. Use eval into a sandboxed function so quotes are
        # honored. Safe because the metacharacter filter above already
        # rejected ;, &&, ||, |, &, >, <, `, $(, \n, \t — eval can only see
        # word chars, spaces, dots, dashes, slashes, equals, colons, and
        # single/double quotes.
        # shellcheck disable=SC2329
        # __set_argv is invoked indirectly via the `eval` below.
        __set_argv() { _args=("$@"); }
        # Defense in depth: re-check the filter holds before the eval. Single
        # quotes are intentional — these are LITERAL characters used for
        # pattern-match exclusion, NOT command substitution.
        # shellcheck disable=SC2016
        case "$command_str" in
          *';'*|*'&&'*|*'||'*|*'|'*|*'&'*|*'>'*|*'<'*|*'`'*|*'$('*|*$'\n'*|*$'\t'*) exit 0 ;;
        esac
        eval "__set_argv $command_str" 2>/dev/null || exit 0
        repo=""; rpath=""; owner=""; vis=""
        pair_dests=""
        i=1
        while (( i < ${#_args[@]} )); do
          case "${_args[i]:-}" in
            --repo)        repo="${_args[i+1]:-}";  i=$((i+2)) ;;
            --pair)
              # publish.sh: --pair <src>:<dest>. We display the dest only.
              p="${_args[i+1]:-}"
              if [[ -n "$p" ]]; then
                if [[ -z "$pair_dests" ]]; then
                  pair_dests="${p#*:}"
                else
                  pair_dests="$pair_dests"$'\n  - '"${p#*:}"
                fi
              fi
              i=$((i+2))
              ;;
            --path)        rpath="${_args[i+1]:-}"; i=$((i+2)) ;;
            --owner)       owner="${_args[i+1]:-}"; i=$((i+2)) ;;
            --visibility)  vis="${_args[i+1]:-}";   i=$((i+2)) ;;
            *) i=$((i+1)) ;;
          esac
        done

        reason=""
        case "$script_name" in
          publish.sh)
            if [[ -n "$repo" && -n "$pair_dests" ]]; then
              owner_part="${repo%%/*}"
              repo_part="${repo##*/}"
              # Live URL preview: prefer the .html dest (what the user sees
              # in a browser) over the .md source. If neither, use the
              # first dest as written.
              url_dest=""
              while IFS= read -r line; do
                line="${line#  - }"  # strip optional bullet prefix
                if [[ "$line" == *.html ]]; then
                  url_dest="$line"
                  break
                fi
              done <<< "$pair_dests"
              if [[ -z "$url_dest" ]]; then
                url_dest="${pair_dests%%$'\n'*}"
              fi
              # If multiple pairs, render them as a bullet list; otherwise
              # just show the single dest inline.
              if [[ "$pair_dests" == *$'\n'* ]]; then
                paths_block="  - $pair_dests"
              else
                paths_block="$pair_dests"
              fi
              reason="About to PUBLISH to $repo (one atomic commit):"$'\n'"$paths_block"$'\n\n'"Live URL after deploy: https://$owner_part.github.io/$repo_part/$url_dest"$'\n\n'"Want a different folder? DENY this prompt and tell the agent your preferred destination (e.g. \"clients/acme/\" or \"archive/\")."
            fi
            ;;
          delete.sh)
            if [[ -n "$repo" && -n "$rpath" ]]; then
              reason="About to DELETE from: $repo/$rpath"$'\n\n'"The published URL will 404 after the next Pages build (~1–3 min). Git history preserves the file — recoverable."$'\n\n'"DENY to cancel."
            fi
            ;;
          setup-wizard.sh)
            if [[ -n "$owner" && -n "$repo" ]]; then
              reason="About to CREATE a new ${vis:-public} repo: $owner/$repo"$'\n\n'"GitHub Pages will be enabled on it. This is a real GitHub action."$'\n\n'"Want a different name or visibility? DENY and tell the agent your preference."
            fi
            ;;
        esac

        if [[ -z "$reason" ]] || ! command -v jq >/dev/null 2>&1; then
          # No reason built (couldn't parse args) or no jq for safe JSON
          # escaping. Fall through → user gets the default permission prompt
          # without our hint. They still see the command line.
          exit 0
        fi

        # JSON-escape the reason via jq -Rs (raw-stdin → JSON-encoded string).
        escaped="$(printf '%s' "$reason" | jq -Rs '.')"
        printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":%s}}\n' "$escaped"
        exit 0
        ;;
    esac
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"plugin-internal script invocation"}}\n'
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
