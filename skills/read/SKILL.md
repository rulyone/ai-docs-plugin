---
name: read
description: Use when the user pastes a URL to an ai-docs-published document or repo and asks for its content to be read, summarized, or browsed — fetches the AI-friendly markdown source without loading rendered HTML into the main agent's context. Triggers on URLs declaring `<link rel="alternate" type="text/markdown">` or on `github.com/<owner>/<repo>` URLs where the repo name ends in `ai-docs` (or matches the configured ai-docs repo name).
---

# read

Read AI-friendly content from an ai-docs URL or repo without loading rendered HTML into context.

## When to fire

Trigger this skill when the user's message contains a URL **and** the request is about reading, summarizing, reviewing, or browsing the content at that URL, AND any of the following hold:

- The URL is to an HTML page that declares `<link rel="alternate" type="text/markdown" href="...">` in its `<head>` (the `read` agent verifies this).
- The URL matches `https://<owner>.github.io/<repo>/...` where `<repo>` ends in `ai-docs` (or matches the user's configured repo name from `~/.config/ai-docs/config.json` or `<project>/.ai-docs/config.json`).
- The URL is a `github.com/<owner>/<repo>` URL where `<repo>` ends in `ai-docs` — fires in **browse mode**.

**Examples that should trigger:**
- "summarize this https://teammate.github.io/ai-docs/decks/q3-plan.html"
- "what's in https://github.com/teammate/ai-docs"
- "review this link: https://example.com/some-ai-doc.html"

**Examples that should NOT trigger:**
- "publish this deck" — no URL; belongs to the `publish` skill.
- "create a deck about Q3" — no URL; belongs to the `create` skill.
- "what's the weather" — unrelated.
- "fetch https://example.com/api/users.json" — URL but not an ai-docs document.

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
- A failure note + the original URL (when extraction fails entirely).

## After the agent returns

- For doc mode: read the returned `/tmp/<slug>.md` path with the `Read` tool, answer the user's question (summarize, review, etc.), then stop referencing the path.
- For browse mode: present the listing to the user verbatim and ask which doc they want to read next (which would re-trigger this skill in doc mode).
- For failure: relay the agent's one-line note. Do NOT attempt to load the raw HTML yourself.

## What this skill must NOT do

- Never call `WebFetch` from the main agent on the URL itself.
- Never run `curl` directly from the main agent.
- Never paste the agent's full output (which may include large markdown bodies) back into the conversation — read it via the file path and quote selectively.
