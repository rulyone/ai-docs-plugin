#!/usr/bin/env bash
# Validate Mermaid blocks in a markdown file.
#
# Runs the same `mmdc` render that build-marp.sh would, but in isolation: as
# soon as ANY mermaid block fails, exits non-zero with the renderer's error
# on stderr — surfacing the diagnostic without first investing in marp-cli /
# pandoc / SVG-injection / AI-source-link bookkeeping. The agent uses this
# as a fast-feedback gate before running the full build script: fix the
# diagram first, then build with confidence.
#
# This is intentionally a thin wrapper around render-mermaid-inline.sh
# (which already extracts blocks and runs mmdc): the renderer is the only
# thing that catches the semantic class of failures we care about (e.g.
# "Trying to inactivate an inactive participant (X)"). A pure-JS parser
# would be lighter but only catches grammar errors, not these.
#
# Usage: validate-mermaid.sh <input.md>
# Exit:  0  — all mermaid blocks rendered (or there were none to validate).
#        non-zero — first block to fail; renderer's stderr surfaced.
#
# Bash 3.2 compatible. Only runtime dependency is `npx` (Node 18+) — same
# as the rest of the build pipeline.

set -euo pipefail

INPUT="${1:?usage: validate-mermaid.sh <input.md>}"

case "$INPUT" in
  *.md) ;;
  *) echo "error: input must be a .md file (got: $INPUT)" >&2; exit 1 ;;
esac

# Nothing to do if there are no mermaid blocks.
if ! grep -q '^```mermaid' "$INPUT"; then
  echo "validate-mermaid.sh: no mermaid blocks in $INPUT — nothing to validate."
  exit 0
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
DUMP="$(mktemp -t ai-docs-validate.XXXXXX).md"
trap 'rm -f "$DUMP"' EXIT

# render-mermaid-inline.sh exits non-zero (via `set -euo pipefail`) on the
# first mmdc failure, which propagates through us. Stdout from the renderer
# is the rewritten .md — discard it; the caller wants the exit code only.
# stderr (mmdc's actual error message) flows through unchanged.
"$HERE/render-mermaid-inline.sh" "$INPUT" "$DUMP" >/dev/null

# Count the blocks for the success message — handy for the agent's log.
BLOCK_COUNT="$(grep -c '^```mermaid' "$INPUT")"
echo "validate-mermaid.sh: all $BLOCK_COUNT mermaid block(s) in $INPUT rendered successfully."
