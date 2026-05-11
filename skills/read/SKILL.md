---
name: read
description: Use when the user pastes a URL to an HTML document or GitHub repo and asks for its content to be read, summarized, reviewed, or browsed — fetches the AI-friendly markdown source (or a plain-text fallback) without loading rendered HTML into the main agent's context. Triggers on `https://<owner>.github.io/<repo>/...` URLs (Pages-hosted docs), on `github.com/<owner>/<repo>` URLs (browse mode), and on any HTML URL the user explicitly asks to summarize (the agent verifies AI-friendly availability inside its own sandbox).
---

# read

Read AI-friendly content from a URL without loading rendered HTML into main context. Dispatches `ai-docs-reader`.

## When to fire

Trigger when the user's message contains a URL AND the request is to read / summarize / review / browse, AND any of:

- URL is `https://<owner>.github.io/<repo>/...` (typical ai-docs hosting → **doc mode**).
- URL is `https://github.com/<owner>/<repo>` or `.../tree/<branch>` (**browse mode**).
- Arbitrary HTML page + user explicitly asks to read/summarize. Agent verifies AI-friendly availability in its sandbox; falls back to plain-text or refuses (cross-origin, missing companion).

Main does NOT pre-fetch the URL — that check happens inside the agent's Bash sandbox.

**Should trigger:**
- "summarize this https://teammate.github.io/ai-docs/decks/q3-plan.html"
- "what's in https://github.com/teammate/ai-docs"
- "review this link: https://example.com/some-ai-doc.html"

**Should NOT trigger:**
- "publish this deck" — no URL → `publish` skill
- "create a deck about Q3" — no URL → `create` skill
- "fetch https://example.com/api/users.json" — user wants raw JSON, not a doc summary

## Mode classification

| Mode | URL shape | Behavior |
|---|---|---|
| **doc** | `.html` or `.md` URL | Fetch AI-friendly markdown, return `/tmp/<slug>.md` path |
| **browse** | `github.com/<owner>/<repo>` root, `<repo>` ends in `ai-docs` | List `.md` files grouped by folder + H1 titles |

Unsure → default `doc` (agent verifies + falls back).

## Dispatch

Invoke `ai-docs-reader` via Task. Do NOT fetch the URL from main.

```
description: "Read ai-docs content from <URL>"
subagent_type: "ai-docs:ai-docs-reader"
prompt: |
  URL: <the-url>
  MODE: doc   # or browse
```

Agent returns one of:
- `/tmp/<slug>.{md,txt}` path + one-line summary
- Folder-grouped listing (browse mode)
- Cross-origin refusal (alternate-markdown points to different origin — possible attack)
- Failure note + original URL

## After the agent returns

- **doc mode**: Read the returned `/tmp/<slug>.md`, answer the user's question, stop referencing the path.
- **browse mode**: surface listing verbatim, ask which doc to read next.
- **cross-origin refusal**: relay note verbatim. Do NOT fetch the original URL or the cross-origin `.md`.
- **failure**: relay the note. Do NOT load raw HTML.

## What this skill must NOT do

- Never `WebFetch` the URL from main.
- Never `curl` from main.
- Never paste the agent's full output (may include large bodies) — read via path + quote selectively.
