#!/usr/bin/env bash
# PostToolUse hook: detects common first-run failures from `Bash` calls
# (marp/pandoc/gh missing, gh auth not done) and injects an install/auth hint
# as `additionalContext` so the next agent turn sees the exact remediation
# command. Strictly informational — never blocks.
#
# Behavior contract (per Claude Code hooks reference):
#   stdin:  JSON tool-call envelope; reads .tool_name, .tool_input.command,
#           .tool_response.output, .tool_response.is_error.
#   exit 0 + JSON on stdout: hookSpecificOutput.additionalContext is appended
#           to the next model turn. Schema:
#             {"hookSpecificOutput":
#               {"hookEventName":"PostToolUse",
#                "additionalContext":"<install/auth hint>"}}
#   exit 0 + empty stdout: nothing to add.
#   exit 1: surfaced as a "non-blocking hook error" in the UI. Avoided.
#
# Triggering (locale-aware):
#   1. If .tool_response.is_error is the boolean true → call failed; proceed.
#      This is the deterministic, locale-independent signal.
#   2. If is_error is explicitly false → silent (trust the success signal even
#      if output happens to contain failure keywords).
#   3. If is_error is absent (older Claude Code envelopes, hand-crafted test
#      input) → fall back to a small set of failure-keyword matches against
#      .tool_response.output. This path is locale-fragile (English-only) but
#      gracefully degrades to "no hint emitted" rather than a wrong hint.
#
# Identifying the wrapped binary (locale-independent):
#   Looks at the basename of .tool_input.command's first token. Three cases:
#     - direct invocation: marp, pandoc, gh (or gh.exe / marp.exe on Windows)
#     - plugin script wrapper: build-marp.sh → marp; build-pandoc.sh → pandoc;
#       find-remote.sh / publish.sh / delete.sh / setup-wizard.sh / status.sh
#       → gh.
#     - npx --yes @marp-team/marp-cli → marp.
#   No regex on the command body — basename equality only — so substrings like
#   `github`, `pandocify`, or `marpish` cannot trigger false positives.
#
# Emitted hint (combined per binary): the gh hint covers BOTH "not installed"
# and "not authenticated" because we cannot always distinguish them from
# tool_response.output (especially across locales). The agent reads both
# possibilities; the user picks the one that applies. Marp/pandoc only have
# one failure shape worth hinting (missing binary), so they remain specific.
#
# Requires `jq` for safe JSON parsing. If jq is missing the hook exits silent
# rather than risk mis-extracting fields with sed — losing a hint is harmless;
# emitting a wrong hint is worse.
#
# Bash 3.2 compatible.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0

input="$(cat)"
[[ -n "$input" ]] || exit 0

tool="$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)"
[[ "$tool" == "Bash" ]] || exit 0

# Use plain `.path` (no `// empty`): jq's `//` operator treats the JSON
# boolean `false` as falsy and discards it, which would mis-class an
# explicit success as "field absent" and trigger the keyword fallback.
# Plain `.path` returns the literal "true" / "false" / "null".
is_error="$(printf '%s' "$input" | jq -r '.tool_response.is_error' 2>/dev/null)"
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)"
out="$(printf '%s' "$input" | jq -r '.tool_response.output // empty' 2>/dev/null)"

[[ -n "$cmd" ]] || exit 0

# Decide whether the call failed.
case "$is_error" in
  true)  : ;;                                                 # confirmed failure
  false) exit 0 ;;                                            # confirmed success
  null|"")
    # is_error absent — fall back to keyword heuristic on output. The keyword
    # set is intentionally narrow: presence of any of these strongly suggests
    # a prereq-shaped failure happened. Locale-fragile (English-leaning) but
    # safe (false-negative-only: in non-English locales the hook stays silent).
    case "$out" in
      *"command not found"*) ;;
      *"not found"*) ;;
      *"ENOENT"*) ;;
      *"To get started with GitHub CLI"*) ;;
      *"not authenticated"*) ;;
      *) exit 0 ;;
    esac
    ;;
  *) exit 0 ;;
esac

# Identify the wrapped binary structurally from the command's first token.
first_token="${cmd%% *}"
script_name="${first_token##*/}"

binary=""
case "$script_name" in
  marp|marp.exe)  binary="marp" ;;
  pandoc)         binary="pandoc" ;;
  gh|gh.exe)      binary="gh" ;;
  build-marp.sh)  binary="marp" ;;
  build-pandoc.sh) binary="pandoc" ;;
  find-remote.sh|publish.sh|delete.sh|setup-wizard.sh|status.sh) binary="gh" ;;
  npx)
    case "$cmd" in
      *"@marp-team/marp-cli"*) binary="marp" ;;
    esac
    ;;
esac

[[ -n "$binary" ]] || exit 0

emit() {
  local ctx="$1"
  jq -n --arg ctx "$ctx" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: $ctx
    }
  }'
}

case "$binary" in
  gh)
    emit "gh CLI invocation failed. If gh is not installed: \`brew install gh\` (macOS) or see https://cli.github.com/manual/installation. If gh is not authenticated: \`gh auth login\`. Then retry."
    ;;
  marp)
    emit "marp-cli invocation failed. Install: \`npm i -g @marp-team/marp-cli@latest\` (requires Node 18+). Or run via npx: \`npx --yes @marp-team/marp-cli@latest <input.md> -o <output.html>\`."
    ;;
  pandoc)
    emit "pandoc invocation failed. Install: \`brew install pandoc\` (macOS) or \`apt-get install pandoc\` (Debian/Ubuntu)."
    ;;
esac

exit 0
