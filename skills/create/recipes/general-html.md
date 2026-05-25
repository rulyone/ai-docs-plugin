# Recipe: general HTML (interactive demos, dashboards, landing pages)

For HTML that doesn't have a natural markdown source (an interactive dashboard, a landing page, a custom layout), the agent must produce BOTH a `.html` and a companion `.md` that captures the content as a structured extract.

## Conventions (AI-friendly AND human-clean)

These rules produce HTML that is easy for AI to extract AND clean for human reading. They are NOT about asceticism — they avoid choices that hurt extraction without much human upside.

- **Semantic tags only** — `<main>`, `<article>`, `<section>`, `<header>`, `<nav>`, `<footer>`, `<aside>`. No `<div>` soup.
- **Structured content in structured tags** — `<table>`, `<dl>`, `<ol>`, `<ul>`, `<pre>`, `<blockquote>`, `<figure>`.
- **All content in DOM** — never JS-rendered. Static-hosting constraint anyway.
- **Class/id attributes carry no semantic load** — they're for styling only.
- **No web fonts, icon fonts, decorative SVGs, animations, hero images** — bandwidth + no extraction signal.
- **Inline CSS minimal, at end of `<head>`**.
- **Strict heading outline** — `h1` → `h2` → `h3` with no gaps.
- **Anti-patterns to avoid**: inline event handlers, lazy-loaded content, modal-only content, content hidden behind interactions, infinite-scroll rendering.

## Required head fragment (every generated `.html`)

```html
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>...</title>
  <link rel="alternate" type="text/markdown" href="<slug>.md">
  <style>...</style>
</head>
```

The `<link rel="alternate">` is mandatory — the read skill greps for it.

## Companion `.md` shape

For each general HTML page, write a paired `<slug>.md` that contains:

- The page's title as `# H1`
- A short prose summary (2-4 sentences)
- Key content as structured markdown (lists, tables, code blocks)
- For dashboards: the data sources/queries summarized as text
- For demos: what the demo shows + how to use it

The `.md` is what AI tools will read — make it self-contained.

## Use the template

Start from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/base.html` and substitute `{{TITLE}}`, `{{SLUG}}`, `{{CONTENT}}`. Then write the companion `.md` directly (no build step needed).

## Theming

Visual themes live in the sibling `ai-docs:theme` skill. The `create` orchestrator asks the user to pick one (or "None") before dispatch; the builder applies the choice at Step 6.5 after the `.html` is written from `base.html`.

For general HTML, themes mostly affect:
- `body` background + text color (the theme `.css` sets both)
- Heading colors + fonts
- Code blocks, blockquotes, tables, list markers
- Any inline `<svg id="my-svg">` you embed (mermaid, custom diagrams) — the shared `mermaid-overrides.css.tpl` uses both `section svg#my-svg` and `body svg#my-svg` selectors so general HTML is covered

The `<style>` block in `base.html` provides sensible defaults; the theme `<style>` block injected before `</head>` overrides them. The `.md` companion stays untouched.

## Diagrams (Mermaid)

Write diagrams as fenced `` ```mermaid `` blocks in the `.md` companion, NOT as raw `<svg>` you author by hand. The builder pre-renders them via `render-mermaid-inline.sh --profile general` to a throwaway temp `.md`, then splices the resulting `<div><svg id="my-svg">…</svg></div>` line into the hand-written `.html` where the diagram belongs.

````markdown
```mermaid
flowchart LR
  Input --> Process --> Output
```
````

This keeps the `.md` companion AI-friendly (fenced source preserved) while the `.html` carries the rendered SVG. Themes apply through `body svg#my-svg` selectors automatically.

The fragment style is `max-width:100%; height:auto; display:block; margin:1rem auto` — the SVG flows with the surrounding container. Don't wrap the spliced `<div>` in additional containers or add CSS overrides; the theme CSS expects the structure unchanged.
