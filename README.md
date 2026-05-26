# ai-docs

A Claude Code plugin for authoring AI-friendly HTML documents (decks, reports, dashboards) and publishing them to GitHub Pages — all via natural-language interactions.

## How it works

Heavy work (building docs, fetching pages) runs in isolated subagents so your main conversation context stays small. Each document is a paired `.md` (AI-friendly source) + `.html` (rendered for humans); other AI tools read the small `.md` instead of the big `.html`.

```mermaid
sequenceDiagram
    actor You
    box rgb(50,0,100) Main thread — context stays small
        participant Main as Claude
    end
    box rgb(0,50,100) Subagents — own isolated context
        participant Builder as ai-docs-builder
        participant Reader as ai-docs-reader
    end
    participant GitHub
    actor Teammate

    You->>Main: "create a deck about Q2"
    Main->>Builder: dispatch (just the brief)
    Note over Builder: writes q2.md (source for AI)<br/>builds q2.html (for humans)<br/>renders diagrams, applies theme
    Builder-->>Main: "done" (one line)
    Main-->>You: both files saved locally

    You->>Main: "publish it"
    Note over Main: small payload —<br/>no subagent needed
    Main->>GitHub: upload q2.md + q2.html
    GitHub-->>Main: commit SHA
    Main-->>You: live link

    Teammate->>Main: "summarize this link"
    Main->>Reader: dispatch URL
    Reader->>GitHub: fetch q2.html (~100 KB)
    Note over Reader: big HTML stays inside<br/>subagent — never touches<br/>main context
    Reader->>GitHub: fetch q2.md (~3 KB)
    GitHub-->>Reader: markdown
    Reader-->>Main: "/tmp/q2.md" (one line)
    Main->>Main: reads small q2.md
    Main-->>Teammate: summary
```

## What it does

| Skill | Triggers on | Result |
|---|---|---|
| `create` | "create a deck about…", "draft a report on…", "edit the X diagram in <slug>" | A paired `<slug>.md` (AI-friendly source) + `<slug>.html` (rendered) in your CWD |
| `publish` | "publish it", "push to GitHub Pages", "update the published version" | One atomic commit to your ai-docs repo; live at `https://<you>.github.io/<repo>/<path>` after the next Pages build (~1–3 min) |
| `unpublish` | "delete the deck", "unpublish my Q2 deck" | Atomic delete; URL 404s after the next Pages build |
| `read` | pasted ai-docs URL → "summarize this", "what's in this repo" | Reads the AI-friendly `.md` source directly, never loading rendered HTML into the main conversation |
| `theme` | "apply forest-canopy to my deck", "what themes are available?", "remove the theme" | Injects a `<style data-ai-docs-theme="<slug>">` block + marker into the rendered `.html`; `.md` source untouched. 10 themes ship by default. |
| `mermaid` | diagram requests | Mermaid syntax + diagram-type references (vendored from [WH-2099/mermaid-skill](https://github.com/WH-2099/mermaid-skill)) |

## Why a paired `.md` + `.html`?

Generated documents serve two audiences. Humans want a styled, browseable HTML page. AI tools want clean, semantic markdown. This plugin ships both, paired by a `<link rel="alternate" type="text/markdown" href="<slug>.md">` declaration in every HTML's `<head>`. The `read` skill greps for this link to fetch the markdown source — so an AI agent reading your published deck loads ~3 KB of markdown, not the 100 KB rendered HTML.

The conventions that make HTML AI-friendly (semantic tags, structured content, no JS-rendered DOM, sane heading outlines) are the same conventions that make it good HTML. There's no tradeoff.

## Quick start

In any project directory:

```
> create a deck about our Q2 architecture review
```

You get `q2-architecture-review.md` + `q2-architecture-review.html` in CWD. Mermaid diagrams are pre-rendered to inline SVG so the HTML needs no client-side JS.

```
> publish it
```

First run prompts you to pick an existing GitHub repo or create one, then enables Pages and saves config. Subsequent runs go straight to a one-shot atomic commit. You see the live URL before the commit lands — last chance to override the destination.

```
> summarize https://alice.github.io/ai-docs/decks/q2-review.html
```

The plugin fetches the paired `.md` instead of the rendered HTML, so your conversation context stays clean.

```
> what's in https://github.com/alice/ai-docs
```

Browse mode: lists every `.md` in the repo grouped by folder, with H1 titles.

```
> unpublish q2-review
```

Single confirm prompt, then one atomic delete. URL 404s after the next Pages build.

```
> apply midnight-galaxy to my Q2 deck
```

Theme is a post-build CSS injection — the `.md` source stays untouched. A `<!-- ai-docs-theme: midnight-galaxy -->` marker is written into the `.html` so future edits preserve the theme without re-asking. Ask "what themes are available?" for the full list.

## Installation

Add the marketplace, then install the plugin. From inside Claude Code:

```
/plugin marketplace add quantumentangled-dev/quantumentangled-marketplace
/plugin install ai-docs@quantumentangled
```

Or non-interactively:

```bash
claude plugin marketplace add quantumentangled-dev/quantumentangled-marketplace
claude plugin install ai-docs@quantumentangled
```

### Manual install (development)

For plugin development against a local checkout:

```bash
git clone git@github.com:quantumentangled-dev/ai-docs-plugin.git ~/.claude/plugins/ai-docs
```

Or symlink your working tree:

```bash
ln -s "$(pwd)" ~/.claude/plugins/ai-docs
```

Then start Claude Code in any directory. The plugin loads on session start.

### Prerequisites

- **`gh` CLI** authenticated (`gh auth login`) — required for `publish` / `unpublish` / `read browse-mode`
- **Node 18+** — required for `marp-cli` (decks). Auto-fetched via `npx`
- **`pandoc`** — required for reports (`brew install pandoc` on macOS, `apt-get install pandoc` on Debian/Ubuntu)
- **`mmdc`** (mermaid-cli) — required for diagram pre-rendering. Auto-fetched via `npx`

If a prerequisite is missing or `gh` isn't authenticated, the plugin injects the exact install/auth command into the next agent turn.

## Configuration

The setup wizard runs on first publish — no manual config needed. By default, it saves to `~/.config/ai-docs/config.json` and applies to every project.

To use a different repo for a specific project, create the marker directory and re-run publish from that project's root:

```bash
mkdir <project>/.ai-docs
```

The wizard re-runs and saves to `<project>/.ai-docs/config.json` (auto-gitignored). Future publishes from anywhere inside that project use the project-scope config; other projects keep the user-scope default.

## Testing

```bash
bats tests/ -r        # bash + hook coverage
npm install && npm run eval   # SDK evals (hits Anthropic API)
```

See [tests/README.md](tests/README.md) for the full eval-harness contract.

## License

MIT — see [LICENSE](LICENSE).

The vendored `mermaid` skill retains its own MIT license; see [skills/mermaid/LICENSE](skills/mermaid/LICENSE) and [skills/mermaid/NOTICE](skills/mermaid/NOTICE) for attribution.
