---
name: create
description: Use for authoring OR editing AI-friendly HTML documents in the user's current working directory — decks/presentations/slides, reports/postmortems/briefs, articles, dashboards, landing pages, any static-site content. Triggers on creation verbs ("create", "build", "draft", "write", "make", "generate", "compose", "author") AND iteration verbs ("edit", "update", "modify", "change", "revise", "fix", "remove", "add", "rename", "tweak", "rewrite") when the target is a doc framing (HTML, deck, report, presentation, page) OR an existing `<slug>.md` / `<slug>.html` pair in CWD (recognise by filename match, e.g. "edit the login deck", "remove the X section from <slug>", "change the title of the foo report"). Produces or updates a paired `.md` (AI-friendly source) + `.html` (rendered).
---

# create

Author a new AI-friendly HTML document — paired with a clean markdown source — in the user's current working directory.

## When to fire

Trigger on authoring OR editing requests for HTML / static-site content (this skill handles both new-creation and iteration on docs that already exist in the user's CWD).

**Should trigger — creation:**
- "create an HTML deck about our Q2 metrics review"
- "build a deck on the new product launch"
- "generate a presentation about our roadmap"
- "write an article on the auth migration"
- "make an HTML page summarizing the postmortem"
- "draft a report on April incidents"
- "/ai-docs:create some-topic"

**Should trigger — iteration on an existing doc:**
- "edit the login diagram to remove the invalid credentials path"
- "update the rollout schedule in auth-migration to a 2-week phased plan"
- "modify slide 3 of the q3-roadmap deck"
- "change the title of the april-postmortem to ..."
- "add a section on monitoring to the foo report"
- "remove the appendix from bar.md"
- "fix the typo in the q2-metrics deck"
- "rewrite the intro of the launch announcement"

The orchestrator should recognise iteration when the user references either a doc *type* (deck, report, page) or a slug-like name that matches an existing `.md` / `.html` file in CWD. Pass the existing path along in the BRIEF (see "Dispatch" below); the agent's iteration workflow takes over from there.

**Should NOT trigger:**
- "publish my deck" → `publish` skill
- "summarize this URL: ..." → `read` skill
- "make a diagram" (with no doc context) → `mermaid` skill

## The dual-purpose principle

Every document this skill produces serves **two audiences equally well**:

1. **AI consumers** (other Claude sessions, indexing agents, retrieval systems) — read the `.md` source. Want clean structured markdown.
2. **Human reviewers** (the people you share the link with) — read the `.html` rendering. Want styled, browseable presentation.

The conventions that make HTML AI-friendly (semantic tags, structured content, no JS-rendered DOM, sane heading outlines) also make it good HTML. There's no tradeoff — they're the same set of choices.

## Static-output constraints

The doc is plain HTML + markdown — no runtime, no server:

- **No server code**, no API endpoints. Everything is pre-rendered.
- **No databases** — data must be inlined or fetched from a URL reachable at view time.

If the user's request needs server-side logic, surface that constraint and offer to either (a) render a snapshot of the data as a static doc, or (b) suggest a different tool.

**Hosting-neutral:** `create` doesn't publish. Visibility (public Pages vs. private/paid Pages, or no publishing at all) is the `publish` skill's concern. If the user mentions sensitive content, ask whether they intend to publish publicly before drafting — don't refuse outright.

## Output convention

The agent writes a pair of files into the user's CWD:

- `./<slug>.md` — the AI-friendly markdown source (always present)
- `./<slug>.html` — the rendered HTML, with `<link rel="alternate" type="text/markdown" href="<slug>.md">` in `<head>`

Slug is short kebab-case derived from the brief (e.g., `q2-metrics-review`, `april-postmortem`).

## Dispatch

Invoke the `ai-docs-builder` agent (defined at `agents/ai-docs-builder.md` within this plugin) with the user's brief. Do NOT write files yourself — the agent handles drafting + the build step (MARP for decks, pandoc for reports, direct write for general HTML), keeping rendered HTML and intermediate template work out of main context.

Use the Task tool, like:

```
description: "Build ai-docs document: <slug>"  (or "Edit ai-docs document: <slug>" for iteration)
subagent_type: "ai-docs:ai-docs-builder"
prompt: |
  BRIEF: <the user's request, verbatim, plus any clarifications gathered>
  DOC_TYPE: deck | report | general  (only if you've already classified)
```

For iteration on an existing doc: include the path or slug of the existing file directly in the BRIEF text (e.g., `BRIEF: edit ./login-flow.md to remove the invalid credentials branch from the sequence diagram`). The subagent's Step 0 detects iteration mode from the combination of an iteration verb and a path/slug reference. Do NOT pre-Read the existing `.md` from the main session — let the subagent do it inside its own context to keep rendered HTML and intermediate edits out of main agent context.

## After the agent returns

The agent's final message tells you which path you're on. Use the **success-shape opener** as your discriminator:

**Success path** — agent's message starts with `Doc saved: ./<slug>.md ... ./<slug>.html ...`. Surface verbatim to the user; the trailing "ask Claude to publish" line is the handoff signal. You're done.

**Anything else** — the agent paused mid-job. The most common cause is that the user declined a Write or Edit during the run. In that case the agent's message will say plainly that the operation was declined/rejected, name the file, and ask what to change. **Surface the agent's message verbatim and STOP — do not redispatch the agent.** Do NOT auto-retry with prompts like "resume", "continue", or "proceed with the edit" — the user already said no, and re-attempting the same edit will just trigger the same prompt and waste their time.

Wait for the user's NEXT message before doing anything else. Once they reply with new guidance ("make it 3 weeks instead", "keep the original dates but rename the phases", etc.), dispatch a **fresh** Task to `ai-docs:ai-docs-builder` with their guidance folded into the BRIEF — e.g. `BRIEF: revise <slug>: <user's new guidance>`. Do not include the original rejected proposal as instructions to retry.

## What this skill must NOT do

- Never write `.md` or `.html` files directly from the main agent — dispatch the builder.
- Never run `npx`, `pandoc`, or `marp-cli` directly from the main agent.
- Never ship JavaScript that fetches data at view time (violates the static-output principle).
