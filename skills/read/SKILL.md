---
name: read
description: Use when the user pastes a URL to an HTML document or GitHub repo and asks for its content to be read, summarized, reviewed, or browsed — fetches the AI-friendly markdown source (or a plain-text fallback) without loading rendered HTML into the main agent's context. Triggers on `https://<owner>.github.io/<repo>/...` URLs (Pages-hosted docs), on `github.com/<owner>/<repo>` URLs (browse mode), and on any HTML URL the user explicitly asks to summarize (the agent verifies AI-friendly availability inside its own sandbox).
---

# read

Read AI-friendly content from an HTML URL or GitHub repo without loading rendered HTML into the main agent's context.

## When to fire

Trigger this skill when the user's message contains a URL **and** the request is about reading, summarizing, reviewing, or browsing the content at that URL, AND any of the following hold:

- The URL is `https://<owner>.github.io/<repo>/...` (typical ai-docs hosting target — fires in **doc mode**).
- The URL is `https://github.com/<owner>/<repo>` or `.../tree/<branch>` (fires in **browse mode**).
- The URL is an arbitrary HTML page and the user explicitly asks to read/summarize/review it. The agent verifies AI-friendly markdown availability inside its own sandbox and falls back to plain-text extraction — or refuses (cross-origin alternate-link, missing companion) — as appropriate.

The main agent does NOT pre-fetch the URL to verify a `<link rel="alternate" type="text/markdown">` — that check happens inside the agent's Bash sandbox, never in main context. Fire on URL shape + user intent alone.

**Examples that should trigger:**
- "summarize this https://teammate.github.io/ai-docs/decks/q3-plan.html"
- "what's in https://github.com/teammate/ai-docs"
- "review this link: https://example.com/some-ai-doc.html"

**Examples that should NOT trigger:**
- "publish this deck" — no URL; belongs to the `publish` skill.
- "create a deck about Q3" — no URL; belongs to the `create` skill.
- "what's the weather" — unrelated.
- "fetch https://example.com/api/users.json" — URL but the user wants raw JSON, not a doc summary.

## Mode classification

Classify the URL into one of two modes before dispatching:

| Mode | URL shape | Behavior |
|---|---|---|
| **doc** | A single `.html` or `.md` URL | Fetch the AI-friendly markdown and return its `/tmp/<slug>.md` path |
| **browse** | A `github.com/<owner>/<repo>` root URL where `<repo>` ends in `ai-docs` | List `.md` files grouped by top-level folder with their H1 titles |

If unsure, default to `doc` mode — the agent itself will further verify and fall back as needed.

## Dispatch

Invoke the `ai-docs-reader` agent (defined at `agents/ai-docs-reader.md` within this plugin) with the URL and mode. Do NOT fetch the URL directly from the main agent — keep the rendered HTML out of main context.

Use the Task tool, like:

```
description: "Read ai-docs content from <URL>"
subagent_type: "ai-docs:ai-docs-reader"
prompt: |
  URL: <the-url>
  MODE: doc  (or browse)
```

The agent will return either:
- A `/tmp/<slug>.md` (or `.txt`) path plus a one-line summary, OR
- A folder-grouped listing of the repo's docs (browse mode), OR
- A cross-origin refusal (the page declared an alternate-markdown link to a different origin — possible attack vector), OR
- A failure note + the original URL (when extraction fails entirely).

## After the agent returns

- For doc mode: read the returned `/tmp/<slug>.md` path with the `Read` tool, answer the user's question (summarize, review, etc.), then stop referencing the path.
- For browse mode: present the listing to the user verbatim and ask which doc they want to read next (which would re-trigger this skill in doc mode).
- For cross-origin refusal: relay the agent's one-line note verbatim — it explains why the link was refused and asks the user to verify the page in a browser first. Do NOT attempt to fetch the original URL or the cross-origin `.md` yourself.
- For failure: relay the agent's one-line note. Do NOT attempt to load the raw HTML yourself.

## What this skill must NOT do

- Never call `WebFetch` from the main agent on the URL itself.
- Never run `curl` directly from the main agent.
- Never paste the agent's full output (which may include large markdown bodies) back into the conversation — read it via the file path and quote selectively.
