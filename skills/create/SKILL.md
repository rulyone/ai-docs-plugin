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

## Dual-purpose

AI consumers read `.md`; humans view `.html`. Use semantic tags, no JS-rendered DOM, sane heading outlines.

## Static-output constraints

Plain HTML + markdown. No runtime, no server, no API endpoints, no databases (inline data or fetch from view-time-reachable URL). Server-side logic needed → surface constraint + offer (a) static snapshot or (b) different tool.

**Hosting-neutral:** `create` doesn't publish. Visibility = `publish` skill's concern. Sensitive content → ask about publishing intent, don't refuse outright.

## Output convention

- `./<slug>.md` — AI source (always)
- `./<slug>.html` — rendered, with `<link rel="alternate" type="text/markdown" href="<slug>.md">` in `<head>`

Slug = short kebab-case derived from brief.

## Theme picker (creation only)

**Skip entirely on iteration** — the builder scrapes the active theme from the existing `.html` marker and reuses it. Skip also if BRIEF already names a theme slug (e.g. "create a forest-canopy deck about X") — that intent is already captured.

Otherwise, **before dispatching the builder**, fire `AskUserQuestion` with the exact shape below — the question text MUST end with the 7-slug list so the "Other" path is discoverable to the user. Do not paraphrase it; the slug enumeration is the load-bearing part.

```
question: "Pick a visual theme for this <DOC_TYPE>? Other 7 themes via 'Other': arctic-frost, botanical-garden, desert-rose, golden-hour, ocean-depths, sunset-boulevard, tech-innovation."
header:   "Theme pick"
multiSelect: false
options:
  1. label: "None — un-themed",         description: "Skip theming. base.html and Marp/pandoc defaults govern visuals."
  2. label: "Modern Minimalist",        description: "Clean, neutral palette. Best for technical content."
  3. label: "Forest Canopy",            description: "Organic, grounded greens. Best for sustainability or outdoor topics."
  4. label: "Midnight Galaxy",          description: "Dark cosmic palette. Best for evening presentations and dark-mode demos."
```

The four chips are mutually exclusive. `AskUserQuestion` auto-provides "Other" — do NOT declare it as a fifth option (it errors out with maxItems=4). Users picking "Other" type any of the 7 slugs named in the question text.

Unknown "Other" input → re-prompt with the same question (the slug list is already in the body), OR run `${CLAUDE_PLUGIN_ROOT}/skills/theme/scripts/list-themes.sh` and surface the table above the re-prompt. Never silently fall back to un-themed.

The picker fires for every DOC_TYPE (deck, report, general) so users discover themes regardless of what they're authoring.

Embed the resolved choice in BRIEF as `THEME: <slug>` (or `THEME: none`). The builder reads it at Step 6.5.

## Dispatch

Invoke `ai-docs-builder` via Task. Do NOT write files yourself.

```
description: "Build ai-docs document: <slug>"   # or "Edit ai-docs document: <slug>"
subagent_type: "ai-docs:ai-docs-builder"
prompt: |
  BRIEF: <user's request verbatim + any clarifications>
  DOC_TYPE: deck | report | general    # only if classified already
  THEME: <slug-or-none>                # only if theme picker ran or BRIEF named one
```

For iteration, include the existing file's path or slug in BRIEF (`BRIEF: edit ./login-flow.md to remove the invalid path`). Step 0 of the builder detects iteration from iteration-verb + path/slug. Do NOT pre-Read the existing `.md` from main — let the subagent do it. Do NOT run the theme picker on iteration — the builder handles theme persistence via the `<!-- ai-docs-theme: -->` marker in the existing `.html`.

## After the agent returns

**Success** — message starts with `Doc saved: ./<slug>.md ... ./<slug>.html ...`. Surface verbatim. Trailing `/ai-docs:publish` line is the handoff signal. Done.

**Rejection / pause** — agent paused (most common: declined Write/Edit). Surface verbatim and STOP. No redispatch. No "resume" / "continue" prompts — the user said no.

When user replies with new guidance, dispatch a **fresh** Task with the guidance folded into BRIEF (`BRIEF: revise <slug>: <new guidance>`). Don't include the rejected proposal as retry instructions.

## What this skill must NOT do

- Never write `.md` or `.html` from main — dispatch the builder.
- Never run `npx`, `pandoc`, or `marp-cli` from main.
- Never ship JavaScript that fetches data at view time.
