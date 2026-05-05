# Recipe: pandoc long-form reports

For long-form reports (postmortems, design docs, briefs), render markdown to HTML via pandoc using the sidebar-TOC template at `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/report.html`.

## Workflow

1. Author the report as plain markdown with proper heading outline (h1 → h2 → h3, no gaps).
2. Save as `<slug>.md` in CWD.
3. Run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-pandoc.sh <slug>.md`.
4. The script produces `<slug>.html` + copies `report.css` alongside it. The AI-source link is injected automatically.

## Heading outline

```markdown
# Title (h1, exactly one — pandoc puts this in <title>)

## Section (h2)

### Subsection (h3)

#### Detail (h4 — appears in TOC up to depth 3)
```

The sidebar TOC includes h2 + h3 by default (configurable via `--toc-depth`).

## Front-matter (optional pandoc YAML)

You may add an opening YAML block for metadata pandoc respects:

```yaml
---
title: "April Postmortem"
date: "2026-04-30"
author: "Patrick"
---
```

If absent, the script extracts the first `# H1` for the page title.

## What pandoc emits

- A `<main id="content"><article>...</article></main>` body
- `<aside id="toc">...</aside>` sidebar (sticky, scrollable)
- The `<link rel="alternate" type="text/markdown">` pointing to the paired `.md` source
- A `<style>` block in `<head>` containing `report.css` inlined verbatim (no sibling `.css` file is written)

## Build prerequisites

- `pandoc` (assumed installed; install with `brew install pandoc` or your package manager)
- `build-pandoc.sh` inlines `report.css` into the rendered `.html` via pandoc's `--include-in-header`, so each report ships as a single `.html` (plus its `.md` source) — the publisher's `.md`+`.html` pair convention holds and there's no third file to ship with each report
