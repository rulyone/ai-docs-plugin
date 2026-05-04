#!/usr/bin/env python3
"""Pre-render mermaid code blocks in a markdown file to inline SVG via mmdc.

Reads <input>, replaces every ```mermaid ... ``` block with the SVG output of
@mermaid-js/mermaid-cli (mmdc), and writes the result to <output>. Run by
build-marp.sh before passing the rewritten markdown to marp-cli, so the
rendered HTML contains pre-rendered SVGs and needs no client-side mermaid.js.

Why build-time, not view-time:
  Marp wraps fenced code blocks in <pre is="marp-pre"> custom elements with
  data-auto-scaling. A client-side bootstrap that querySelector'd those
  blocks and replaced them ended up fighting Marp's bespoke runtime —
  diagrams didn't render and slide-nav arrows broke. Build-time rendering
  produces plain inline SVG that Marp treats as raw HTML pass-through (with
  --html), so neither problem occurs.

Cost: first run downloads Chromium via mmdc (~150MB, cached afterwards).
That's acceptable for a doc-generation plugin where decks-with-diagrams
is a real use case; subsequent renders are fast.
"""
from __future__ import annotations

import re
import subprocess
import sys
import tempfile
from pathlib import Path


def render_block(code: str) -> str:
    """Run mmdc on a mermaid source string, return the rendered SVG.

    Strips the XML declaration (Marp doesn't need it inside HTML) and removes
    fixed width/height so the SVG scales with its slide container.
    """
    with tempfile.NamedTemporaryFile(suffix=".mmd", mode="w", delete=False) as f:
        f.write(code)
        mmd_path = f.name
    svg_path = mmd_path[:-4] + ".svg"
    try:
        subprocess.run(
            [
                "npx",
                "-y",
                "@mermaid-js/mermaid-cli@latest",
                "-i", mmd_path,
                "-o", svg_path,
                "-q",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        svg = Path(svg_path).read_text()
    finally:
        Path(mmd_path).unlink(missing_ok=True)
        Path(svg_path).unlink(missing_ok=True)

    # Strip XML decl; Marp will render this inside <body> via --html pass-through.
    svg = re.sub(r"^<\?xml[^>]*\?>\s*", "", svg)
    # Strip explicit width/height attrs and inject a responsive style so the SVG
    # downscales to fit the slide instead of overflowing.
    svg = re.sub(r'\s(width|height)="[^"]*"', "", svg, count=2)
    svg = re.sub(
        r"<svg ",
        '<svg style="max-width:100%;height:auto;display:block;margin:auto;" ',
        svg,
        count=1,
    )
    return svg


def main() -> int:
    if len(sys.argv) != 3:
        print(
            "usage: render-mermaid-inline.py <input.md> <output.md>",
            file=sys.stderr,
        )
        return 1
    input_path, output_path = sys.argv[1], sys.argv[2]
    md = Path(input_path).read_text()

    def replace(match: re.Match) -> str:
        return render_block(match.group(1))

    processed = re.sub(r"```mermaid\n(.*?)\n```", replace, md, flags=re.DOTALL)
    Path(output_path).write_text(processed)
    return 0


if __name__ == "__main__":
    sys.exit(main())
