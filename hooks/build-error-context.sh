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
# Scope is intentionally narrow: only fires on Bash failures matching one of
# four well-known prerequisites. Any other failure falls through silently.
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

# No command or no output → nothing to diagnose.
[[ -n "$cmd" && -n "$out" ]] || exit 0

emit() {
  local ctx="$1"
  jq -n --arg ctx "$ctx" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: $ctx
    }
  }'
}

# Word-boundary match on the command's leading token using space-boundary regex
# (bash 3.2 lacks \b). `(^| )foo( |$)` matches foo as its own whitespace-delimited
# token, so `marp deck.md` matches but `echo marpish` does not.
matches_marp_invocation() {
  [[ "$cmd" =~ (^|[[:space:]])marp([[:space:]]|$) ]] || \
  [[ "$cmd" == *"marp-team/marp-cli"* ]]
}

matches_pandoc_invocation() {
  [[ "$cmd" =~ (^|[[:space:]])pandoc([[:space:]]|$) ]]
}

matches_gh_invocation() {
  [[ "$cmd" =~ (^|[[:space:]])gh([[:space:]]|$) ]]
}

# marp missing or npx-fetch failed
if matches_marp_invocation && \
   { [[ "$out" == *"command not found"* ]] || [[ "$out" == *"ENOENT"* ]]; }; then
  emit "marp-cli not installed. Install: \`npm i -g @marp-team/marp-cli@latest\` (requires Node 18+). Or run via npx: \`npx --yes @marp-team/marp-cli@latest <input.md> -o <output.html>\`."
  exit 0
fi

# pandoc missing
if matches_pandoc_invocation && \
   { [[ "$out" == *"command not found"* ]] || [[ "$out" == *"pandoc: not found"* ]]; }; then
  emit "pandoc not installed. Install: \`brew install pandoc\` (macOS) or \`apt-get install pandoc\` (Debian/Ubuntu)."
  exit 0
fi

# gh missing
if matches_gh_invocation && [[ "$out" == *"command not found"* ]]; then
  emit "gh CLI not installed. Install: \`brew install gh\` (macOS) or see https://cli.github.com/manual/installation."
  exit 0
fi

# gh installed but not authenticated. The CLI's auth-error wording varies
# ("not authenticated", "To get started", an explicit "gh auth login" hint),
# so we match any of them.
if matches_gh_invocation && \
   { [[ "$out" == *"not authenticated"* ]] || \
     [[ "$out" == *"To get started"* ]] || \
     [[ "$out" == *"gh auth login"* ]]; }; then
  emit "gh CLI is not authenticated. Run: \`gh auth login\`. Then retry."
  exit 0
fi

# No pattern matched.
exit 0
