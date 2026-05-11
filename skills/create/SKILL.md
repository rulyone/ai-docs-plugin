---
name: create
description: Use for authoring OR editing AI-friendly HTML documents in the user's current working directory — decks/presentations/slides, reports/postmortems/briefs, articles, dashboards, landing pages, any static-site content. Triggers on creation verbs ("create", "build", "draft", "write", "make", "generate", "compose", "author") AND iteration verbs ("edit", "update", "modify", "change", "revise", "fix", "remove", "add", "rename", "tweak", "rewrite") when the target is a doc framing (HTML, deck, report, presentation, page) OR an existing `<slug>.md` / `<slug>.html` pair in CWD (recognise by filename match, e.g. "edit the login deck", "remove the X section from <slug>", "change the title of the foo report"). Produces or updates a paired `.md` (AI-friendly source) + `.html` (rendered).
---

# create

Author or edit a paired `.md` + `.html` in CWD. Dispatches `ai-docs-builder`; main thread doesn't write files or run build scripts.

## When to fire

**Should trigger — creation:** "create an HTML deck about ...", "build a presentation on ...", "draft a report on ...", "/ai-docs:create some-topic", etc.

**Should trigger — iteration:** "edit the login diagram ...", "update the rollout in auth-migration ...", "modify slide 3 of q3-roadmap deck", "remove the appendix from bar.md", "fix the typo in q2-metrics deck", etc.

The orchestrator recognizes iteration when the user references a doc *type* (deck, report, page) or a slug-like name matching an existing `.md`/`.html` in CWD. Pass the existing path in BRIEF; the builder's iteration workflow takes over.

**Should NOT trigger:**
- "publish my deck" → `publish` skill
- "summarize this URL" → `read` skill
- "make a diagram" (no doc context) → `mermaid` skill

## Dual-purpose principle

Every doc serves two audiences: AI consumers read the `.md` (clean structured markdown), human reviewers read the `.html` (styled rendering). Conventions that make HTML AI-friendly (semantic tags, no JS-rendered DOM, sane heading outlines) also make it good HTML — no tradeoff.

## Static-output constraints

Plain HTML + markdown. No runtime, no server, no API endpoints (pre-rendered), no databases (inline data or fetch from a URL reachable at view time). If the request needs server-side logic, surface the constraint + offer (a) snapshot as static doc or (b) different tool.

**Hosting-neutral:** `create` doesn't publish. Visibility is the `publish` skill's concern. If sensitive content comes up, ask about publishing intent — don't refuse outright.

## Output convention

- `./<slug>.md` — AI source (always)
- `./<slug>.html` — rendered, with `<link rel="alternate" type="text/markdown" href="<slug>.md">` in `<head>`

Slug = short kebab-case derived from brief.

## Dispatch

Invoke `ai-docs-builder` via Task. Do NOT write files yourself.

```
description: "Build ai-docs document: <slug>"   # or "Edit ai-docs document: <slug>"
subagent_type: "ai-docs:ai-docs-builder"
prompt: |
  BRIEF: <user's request verbatim + any clarifications>
  DOC_TYPE: deck | report | general    # only if classified already
```

For iteration, include the existing file's path or slug in BRIEF (`BRIEF: edit ./login-flow.md to remove the invalid path`). Step 0 of the builder detects iteration from iteration-verb + path/slug. Do NOT pre-Read the existing `.md` from main — let the subagent do it.

## After the agent returns

**Success** — message starts with `Doc saved: ./<slug>.md ... ./<slug>.html ...`. Surface verbatim. Trailing `/ai-docs:publish` line is the handoff signal. Done.

**Rejection / pause** — agent paused (most common: declined Write/Edit). Surface verbatim and STOP. No redispatch. No "resume" / "continue" prompts — the user said no.

When user replies with new guidance, dispatch a **fresh** Task with the guidance folded into BRIEF (`BRIEF: revise <slug>: <new guidance>`). Don't include the rejected proposal as retry instructions.

## What this skill must NOT do

- Never write `.md` or `.html` from main — dispatch the builder.
- Never run `npx`, `pandoc`, or `marp-cli` from main.
- Never ship JavaScript that fetches data at view time.
