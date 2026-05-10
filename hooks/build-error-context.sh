#!/usr/bin/env bash
# PostToolUse hook: detects common first-run failures from `Bash` calls
# (marp/pandoc/gh missing, gh auth not done) and injects an install/auth hint
# as `additionalContext` so the next agent turn sees the exact remediation
# command. Strictly informational — never blocks.
#
# Behavior contract (per Claude Code hooks reference):
#   stdin:  JSON tool-call envelope; reads .tool_name, .tool_input.command,
#           .tool_response.output.
#   exit 0 + JSON on stdout: hookSpecificOutput.additionalContext is appended
#           to the next model turn. Schema:
#             {"hookSpecificOutput":
#               {"hookEventName":"PostToolUse",
#                "additionalContext":"<install or auth hint>"}}
#   exit 0 + empty stdout: no pattern matched — nothing to add.
#   exit 1: surfaced as a "non-blocking hook error" in the UI. Avoided.
#
# Matching strategy: OUTPUT-driven, not command-driven. The plugin's scripts
# (find-remote.sh, publish.sh, delete.sh, build-marp.sh, build-pandoc.sh) wrap
# gh/marp/pandoc internally, so the agent-visible command is always the script
# path — `gh`, `marp`, `pandoc` never appear as tokens in `tool_input.command`
# under the realistic plugin failure mode. We key on highly-specific failure
# strings in `tool_response.output` instead. The patterns are colon-bounded
# (`marp:`, `gh:`, `pandoc:`) to act as a word boundary against substring
# false-positives — `bash: marpish: command not found` does NOT contain
# `marp:` and so does not fire the marp hint. The gh-auth case keys on the
# CLI's own welcome banner ("To get started with GitHub CLI") which is
# specific enough that it cannot occur outside an actual gh-auth failure.
#
# Requires `jq` for safe JSON parsing. If jq is missing the hook exits silent
# rather than risk mis-extracting fields with sed — losing a hint is harmless;
# emitting a wrong hint is worse than emitting none.
#
# Bash 3.2 compatible.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0

input="$(cat)"
[[ -n "$input" ]] || exit 0

tool="$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)"
[[ "$tool" == "Bash" ]] || exit 0

cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)"
out="$(printf '%s' "$input" | jq -r '.tool_response.output // empty' 2>/dev/null)"
[[ -n "$out" ]] || exit 0

emit() {
  local ctx="$1"
  jq -n --arg ctx "$ctx" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: $ctx
    }
  }'
}

# gh: not authenticated — ordered before "command not found" because the auth
# error carries gh's CLI welcome banner, not a shell-not-found message.
if [[ "$out" == *"To get started with GitHub CLI"* ]] || \
   [[ "$out" == *"gh: not authenticated"* ]]; then
  emit "gh CLI is not authenticated. Run: \`gh auth login\`. Then retry."
  exit 0
fi

# gh: missing
if [[ "$out" == *"gh: command not found"* ]]; then
  emit "gh CLI not installed. Install: \`brew install gh\` (macOS) or see https://cli.github.com/manual/installation."
  exit 0
fi

# marp: missing (colon-bounded so `marpish` does not match)
if [[ "$out" == *"marp: command not found"* ]]; then
  emit "marp-cli not installed. Install: \`npm i -g @marp-team/marp-cli@latest\` (requires Node 18+). Or run via npx: \`npx --yes @marp-team/marp-cli@latest <input.md> -o <output.html>\`."
  exit 0
fi

# pandoc: missing (two phrasings — bash and dash differ)
if [[ "$out" == *"pandoc: command not found"* ]] || \
   [[ "$out" == *"pandoc: not found"* ]]; then
  emit "pandoc not installed. Install: \`brew install pandoc\` (macOS) or \`apt-get install pandoc\` (Debian/Ubuntu)."
  exit 0
fi

# npx-wrapped marp failure: `npx --yes @marp-team/marp-cli ...` can fail with
# npm registry / cache errors that don't include the literal "marp:" boundary
# in the output. The command line is the only signal in that case.
if [[ "$cmd" == *"marp-team/marp-cli"* ]] && \
   { [[ "$out" == *"ENOENT"* ]] || [[ "$out" == *"command not found"* ]]; }; then
  emit "marp-cli not installed. Install: \`npm i -g @marp-team/marp-cli@latest\` (requires Node 18+). Or run via npx: \`npx --yes @marp-team/marp-cli@latest <input.md> -o <output.html>\`."
  exit 0
fi

exit 0
