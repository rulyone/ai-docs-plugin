#!/usr/bin/env bash
# Pre-render mermaid code blocks in a markdown file to inline SVG via mmdc.
# Pure bash + awk + sed: depends only on `npx` (already required for marp-cli)
# — no Python or other runtime tools needed.
#
# Usage: render-mermaid-inline.sh <input.md> <output.md>
#
# Run by build-marp.sh before passing the rewritten markdown to marp-cli, so
# the resulting HTML contains pre-rendered SVGs and needs no client-side JS.
#
# Why build-time, not view-time:
#   Marp wraps fenced code blocks in <pre is="marp-pre"> custom elements with
#   data-auto-scaling. A client-side bootstrap that querySelector'd those
#   blocks and replaced them ended up fighting Marp's bespoke runtime —
#   diagrams didn't render and slide-nav arrows broke. Build-time rendering
#   produces plain inline SVG that Marp passes through with --html.
#
# Cost: first run of mmdc downloads Chromium (~150MB, cached afterwards).
# Acceptable for a doc-generation plugin where decks-with-diagrams is a
# real use case; subsequent renders are fast.
#
# Bash 3.2 compatible.

set -euo pipefail

PROFILE="deck"
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --profile)
      if [ "$#" -lt 2 ]; then
        echo "--profile: missing value (want: deck|report|general)" >&2
        exit 2
      fi
      PROFILE="$2"
      shift 2
      ;;
    --) shift; break ;;
    -*) echo "unknown flag: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done

case "$PROFILE" in
  deck)
    SVG_STYLE='max-width:1100px;max-height:480px;width:auto;height:auto;display:block;margin:auto;'
    ;;
  report|general)
    SVG_STYLE='max-width:100%;height:auto;display:block;margin:1rem auto;'
    ;;
  *)
    echo "--profile: unknown value '$PROFILE' (want: deck|report|general)" >&2
    exit 2
    ;;
esac

INPUT="${1:?usage: render-mermaid-inline.sh [--profile NAME] <input.md> <output.md>}"
OUTPUT="${2:?usage: render-mermaid-inline.sh [--profile NAME] <input.md> <output.md>}"

WORK_DIR="$(mktemp -d -t ai-docs-mmd.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

# First pass: extract each ```mermaid block to <work>/block-N.mmd, replace the
# block in the markdown with a placeholder line. awk does the streaming parse.
PLACEHOLDER_MD="$WORK_DIR/with-placeholders.md"
awk -v dir="$WORK_DIR" '
  BEGIN { in_block = 0; n = 0 }
  /^```mermaid$/ && !in_block {
    in_block = 1
    block_path = dir "/block-" n ".mmd"
    next
  }
  /^```$/ && in_block {
    in_block = 0
    close(block_path)
    print "<!-- AIDOCS_MERMAID_BLOCK_" n " -->"
    n++
    next
  }
  in_block { print > block_path; next }
  { print }
' "$INPUT" > "$PLACEHOLDER_MD"

# Render each extracted block via mmdc, then post-process the SVG.
for BLOCK in "$WORK_DIR"/block-*.mmd; do
  [ -e "$BLOCK" ] || break
  SVG="${BLOCK%.mmd}.svg"
  # mmdc emits its progress / errors on stderr; let it flow through so the
  # caller (and any debugging agent) can see what's happening, especially on
  # the first run when Chromium is being downloaded (~150MB, can take 1-2 min).
  # We pass `-q` to silence noisy success logs, but errors still appear.
  #
  # Note the `-p ... mmdc` form: per the mermaid-cli README, the package name
  # (@mermaid-js/mermaid-cli) and the binary name (mmdc) differ, so the
  # canonical npx invocation is `npx -p @mermaid-js/mermaid-cli mmdc ...`.
  # The shorter `npx -y @mermaid-js/mermaid-cli` happens to work because npx
  # can infer single-bin packages, but that's fragile against npx version
  # changes.
  npx -y -p @mermaid-js/mermaid-cli@latest mmdc -i "$BLOCK" -o "$SVG" -q
  # Strip the XML declaration (Marp inlines this in HTML via --html), strip
  # explicit width/height, and inject a style that scales the SVG to fit the
  # slide.
  #
  # Why pixels and not `vh`/`%`:
  #   Marp renders each slide as <svg viewBox="0 0 1280 720"><foreignObject>
  #   ...HTML content... </foreignObject></svg>. CSS lengths inside the
  #   foreignObject are interpreted in the slide's coordinate space (1280x720
  #   for default 16:9), so `480px` here means 480 slide-units — predictable
  #   regardless of how the slide is scaled in the browser. `vh` was tried
  #   first and didn't work: vh measures the BROWSER viewport, not the slide,
  #   so on a tall window 70vh is far larger than the slide can fit.
  #   480px = slide_height(720) - top_padding(~80) - bottom_padding(~40)
  #         - title_height(~120) — leaves a safe body area for the diagram.
  # Strip mmdc's existing style= attribute from the root <svg> opener BEFORE
  # injecting ours. Skipping this leaves the tag with two style= attributes
  # (HTML5 parse error). The browser drops one per spec, but the cascade
  # misbehaves inside Marp's nested <foreignObject> context — observed
  # symptom: mmdc's embedded <style> block surfaces as visible text on
  # tall/narrow flowchart slides.
  sed -e 's/<?xml[^?]*?>//' \
      -e 's/ width="[^"]*"//' \
      -e 's/ height="[^"]*"//' \
      -e 's/\(<svg [^>]*\) style="[^"]*"/\1/' \
      -e "s/<svg /<svg style=\"${SVG_STYLE}\" /" \
      "$SVG" > "${SVG}.cleaned"
  # Flatten the SVG to a single trimmed line. The second-pass awk wraps it
  # in <div> (which IS in markdown-it's html_block tag list); bare <svg> is
  # not, so any leading whitespace or internal newlines would let markdown-it
  # parse the SVG as inline content and turn `*…*` pairs in mmdc's <style>
  # (e.g. `.start>*{fill:#fff;}.end>*{...}`) into <em> emphasis tags that
  # surface as visible italic CSS text on Marp slides.
  tr '\n' ' ' < "${SVG}.cleaned" \
    | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    > "${SVG}.flat"
  mv "${SVG}.flat" "$SVG"
done

# Second pass: substitute placeholders with the rendered SVG content. Each
# SVG is wrapped in a <div> so markdown-it (used by Marp) treats it as an
# html_block (CommonMark rule 6). Bare <svg> is NOT in the recognized block
# tag list — without the <div> wrapper, markdown-it parses <svg>…</svg> as
# inline content, wraps it in <p>, and processes `*…*` pairs inside as <em>
# emphasis. mmdc's <style> block contains CSS like `.start>*{...}.end>*{...}`
# which is exactly such a pair; the resulting <em> tags surface as visible
# italic CSS text on the slide.
awk -v dir="$WORK_DIR" '
  /^<!-- AIDOCS_MERMAID_BLOCK_[0-9]+ -->$/ {
    match($0, /[0-9]+/)
    n = substr($0, RSTART, RLENGTH)
    svg_path = dir "/block-" n ".svg"
    while ((getline line < svg_path) > 0) print "<div>" line "</div>"
    close(svg_path)
    next
  }
  { print }
' "$PLACEHOLDER_MD" > "$OUTPUT"
