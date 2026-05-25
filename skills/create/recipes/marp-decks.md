# Recipe: MARP slide decks

For decks (presentations, slide-style content), use [MARP](https://marp.app/): markdown-driven slides rendered to HTML by `marp-cli`.

## Workflow

1. Start from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/deck.md`.
2. Edit slide content (each `---` separator is a new slide).
3. Save as `<slug>.md` in CWD.
4. Run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-marp.sh <slug>.md`.
5. The script produces `<slug>.html` in the same directory and ensures the `<link rel="alternate" type="text/markdown" href="<slug>.md">` is present.

## MARP frontmatter

Every deck `.md` MUST have:

```yaml
---
marp: true
theme: default     # or: gaia, uncover (built-in MARP themes)
paginate: true     # show slide numbers
---
```

## Authoring guidelines

- One main idea per slide
- 6 bullets max per slide; if you need more, split
- Code blocks render fine; keep them short (10 lines max per slide)
- Speaker notes go after `<!-- _backgroundColor: white -->` HTML comments — they don't render in slides but are searchable in the source

## Diagrams (Mermaid)

For sequence diagrams, flowcharts, ER diagrams, state machines, etc., write a Mermaid code block — NOT ASCII art:

````markdown
```mermaid
sequenceDiagram
  User->>Frontend: submit credentials
  Frontend->>Auth: POST /login
  Auth->>DB: verify password
  DB-->>Auth: ok
  Auth-->>Frontend: JWT
```
````

`build-marp.sh` pre-renders each mermaid block to inline SVG via `mmdc` (`@mermaid-js/mermaid-cli`) BEFORE passing the markdown to marp-cli. This is build-time rendering — the resulting HTML contains plain `<svg>` elements that Marp passes through (with `--html`). View-time rendering via a CDN-loaded mermaid.js was tried first but lost: Marp wraps fenced code blocks in `<pre is="marp-pre">` custom elements with auto-scaling, and a client-side bootstrap that replaced those elements ended up fighting Marp's bespoke runtime — diagrams didn't render and slide-nav arrows broke.

**Cost note:** mmdc's first run downloads Chromium (~150MB, cached after that). Subsequent renders are fast. This is a one-time cost on a developer machine and is acceptable for a doc-generation plugin where decks-with-diagrams is a real use case.

**Dependency footprint:** the only runtime dependency is `npx` (Node 18+) — same as marp-cli. Both `marp-cli` and `mmdc` are fetched on demand by `npx -y`; the pre-processing wrapper itself is pure bash + awk + sed, so end users don't need Python or any other runtime to build a deck with diagrams.

The `ai-docs-builder` subagent (which authors this deck) preloads the `ai-docs:mermaid` skill via its frontmatter `skills:` field, so the agent has the diagram-type index and per-type syntax already in context — no manual file-reads needed for the common types. For the long tail (rarer diagram types like Sankey, requirementDiagram, c4) the agent can still Read `${CLAUDE_PLUGIN_ROOT}/skills/mermaid/references/<type>.md` directly.

**Do not** fall back to ASCII diagrams. They look bad in slides and they're not parseable by anything downstream.

## Slide separator

Use `---` on its own line to separate slides. Don't use `---` inside frontmatter blocks (use `...` to close YAML frontmatter if needed).

## Build prerequisites

- Node 18+ (`marp-cli` requires it)
- No global install needed — `npx --yes @marp-team/marp-cli@latest` runs the latest published version per call

## Theming

Visual themes live in the sibling `ai-docs:theme` skill. The `create` orchestrator asks the user to pick one (or "None") before dispatch; the builder applies the choice at Step 6.5 after `build-marp.sh` produces `<slug>.html`.

How themes interact with this recipe:

- **Marp built-in `theme:` frontmatter** (e.g. `theme: default | gaia | uncover`) still controls Marp's base CSS. Leave it as `default` unless you have a specific reason — visual themes overlay on top of it.
- **Do NOT add a `style:` frontmatter block** to the `.md` to "carry" a theme. Themes write to `.html` only via `apply-theme.sh`; the marker `<!-- ai-docs-theme: <slug> -->` injected before `</head>` is the source of truth, and the builder re-reads it on iteration to preserve the theme across rebuilds.
- **Mermaid diagrams absorb the theme automatically.** The shared `mermaid-overrides.css.tpl` targets every mmdc-emitted selector category (flowchart nodes/edges/labels, sequence actors + message lines, mindmap section--N classes). No per-diagram tweaking needed.
