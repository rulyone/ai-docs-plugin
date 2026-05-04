---
name: create
description: Use when the user asks to author a new HTML document — a deck/presentation/slides, a report/postmortem/brief, an article, a dashboard, a landing page, or any other static-site content with words like "create", "build", "draft", "write", "make", "generate", followed by a doc framing (HTML, deck, report, etc.). Produces a `.md` (AI-friendly source) + `.html` (rendered) pair in the user's current working directory.
---

# create

Author a new AI-friendly HTML document — paired with a clean markdown source — in the user's current working directory.

## When to fire

Trigger on creative/authoring requests for HTML or static-site content. Examples:

**Should trigger:**
- "create an HTML deck about our Q2 metrics review"
- "build a deck on the new product launch"
- "generate a presentation about our roadmap"
- "write an article on the auth migration"
- "make an HTML page summarizing the postmortem"
- "draft a report on April incidents"
- "/ai-docs:create some-topic"

**Should NOT trigger:**
- "publish my deck" → `publish` skill
- "summarize this URL: ..." → `read` skill
- "make a diagram" → `mermaid` skill

## The dual-purpose principle

Every document this skill produces serves **two audiences equally well**:

1. **AI consumers** (other Claude sessions, indexing agents, retrieval systems) — read the `.md` source. Want clean structured markdown.
2. **Human reviewers** (the people you share the link with) — read the `.html` rendering. Want styled, browseable presentation.

The conventions that make HTML AI-friendly (semantic tags, structured content, no JS-rendered DOM, sane heading outlines) also make it good HTML. There's no tradeoff — they're the same set of choices.

## Static-hosting constraints

This plugin targets GitHub Pages or equivalent static hosting:

- **No server code**, no API endpoints. Everything is pre-rendered.
- **No secrets** — anything in the doc is public.
- **No databases** — data must be inlined or fetched from a public URL at view time.

If the user's request needs server-side logic, surface that constraint and offer to either (a) render a snapshot of the data as a static doc, or (b) suggest a different tool.

## Output convention

The agent writes a pair of files into the user's CWD:

- `./<slug>.md` — the AI-friendly markdown source (always present)
- `./<slug>.html` — the rendered HTML, with `<link rel="alternate" type="text/markdown" href="<slug>.md">` in `<head>`

Slug is short kebab-case derived from the brief (e.g., `q2-metrics-review`, `april-postmortem`).

## Dispatch

Invoke the `ai-docs-builder` agent (defined at `agents/ai-docs-builder.md` within this plugin) with the user's brief. Do NOT write files yourself — the agent handles drafting + the build step (MARP for decks, pandoc for reports, direct write for general HTML), keeping rendered HTML and intermediate template work out of main context.

Use the Task tool, like:

```
description: "Build ai-docs document: <slug>"
subagent_type: "ai-docs:ai-docs-builder"
prompt: |
  BRIEF: <the user's request, verbatim, plus any clarifications gathered>
  DOC_TYPE: deck | report | general  (only if you've already classified)
```

The agent will return a short confirmation message of the form:

> Doc saved: ./<slug>.md (AI source) + ./<slug>.html (rendered). [1-2 line summary]. To publish to GitHub Pages, ask Claude to publish.

## Publishing handoff

After the agent returns, surface its confirmation to the user verbatim. The trailing "ask Claude to publish" line is the handoff signal — it primes the user to invoke the `publish` skill next without you having to volunteer it.

## What this skill must NOT do

- Never write `.md` or `.html` files directly from the main agent — dispatch the builder.
- Never run `npx`, `pandoc`, or `marp-cli` directly from the main agent.
- Never ship JavaScript that fetches data at view time (violates the static-hosting principle).
- Never include secrets, API keys, or unpublished data in any document.
