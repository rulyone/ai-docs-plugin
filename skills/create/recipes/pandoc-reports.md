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

## Diagrams (Mermaid)

For sequence diagrams, flowcharts, ER diagrams, state machines, etc., write a Mermaid code block — NOT ASCII art:

````markdown
```mermaid
flowchart TD
  Start --> Decision{Did it work?}
  Decision -->|Yes| Done
  Decision -->|No| Retry
  Retry --> Decision
```
````

`build-pandoc.sh` pre-renders each mermaid block to inline SVG via `mmdc` (`@mermaid-js/mermaid-cli`) BEFORE passing the markdown to pandoc — same build-time approach used for decks. The resulting HTML contains plain `<svg>` elements (no client-side JS) styled with `max-width:100%; height:auto` so the diagram flows with the content column.

**Cost note:** mmdc's first run downloads Chromium (~150MB, cached after that). Subsequent renders are fast.

**Dependency footprint:** `pandoc` plus `npx` (Node 18+). `mmdc` is fetched on demand by `npx -y`; the pre-processor itself is pure bash + awk + sed.

**Themes apply automatically.** The shared `mermaid-overrides.css.tpl` targets `body svg#my-svg` selectors, so themed reports recolour mermaid diagrams without per-diagram tweaking.

## Build prerequisites

- `pandoc` (assumed installed; install with `brew install pandoc` or your package manager)
- `build-pandoc.sh` inlines `report.css` into the rendered `.html` via pandoc's `--include-in-header`, so each report ships as a single `.html` (plus its `.md` source) — the publisher's `.md`+`.html` pair convention holds and there's no third file to ship with each report

## Theming

Visual themes live in the sibling `ai-docs:theme` skill. The `create` orchestrator asks the user to pick one (or "None") before dispatch; the builder applies the choice at Step 6.5 after `build-pandoc.sh` produces `<slug>.html`.

Reports use the same theme files as decks — each theme's `.css` declares `body { background-color: ... }` selectors that pandoc's `<main>` + `<aside id="toc">` layout absorbs. The `report.css` (loaded via `--include-in-header`) and the theme `<style>` block (injected before `</head>`) coexist in the same `<head>`; the theme has higher cascade priority because it comes later. The `.md` source stays untouched.
