# ai-docs

A Claude Code plugin for authoring AI-friendly HTML documents (decks, reports, dashboards) and publishing them to GitHub Pages — all via natural-language interactions.

## What it does

| Skill | Triggers on | Result |
|---|---|---|
| `create` | "create a deck about…", "draft a report on…", "edit the X diagram in <slug>" | A paired `<slug>.md` (AI-friendly source) + `<slug>.html` (rendered) in your CWD |
| `publish` | "publish it", "push to GitHub Pages", "update the published version" | One atomic commit to your ai-docs repo via the GitHub Trees API; live at `https://<you>.github.io/ai-docs/<path>` |
| `unpublish` | "delete the deck", "unpublish my Q2 deck" | Atomic delete via the same Trees API; URL 404s after the next Pages build (~1–3 min) |
| `read` | pasted ai-docs URL → "summarize this", "what's in this repo" | Reads the AI-friendly `.md` source directly, never loading the rendered HTML into the main conversation |
| `mermaid` | diagram requests | Mermaid syntax + diagram-type references (vendored from [WH-2099/mermaid-skill](https://github.com/WH-2099/mermaid-skill)) |

## Why a paired `.md` + `.html`?

Generated documents serve two audiences. Humans want a styled, browseable HTML page. AI tools want clean, semantic markdown. This plugin ships both, paired by a `<link rel="alternate" type="text/markdown" href="<slug>.md">` declaration in every HTML's `<head>`. The `read` skill greps for this link to fetch the markdown source — so an AI agent reading your published deck loads ~3 KB of markdown, not the 100 KB rendered HTML.

The conventions that make HTML AI-friendly (semantic tags, structured content, no JS-rendered DOM, sane heading outlines) are the same conventions that make it good HTML. There's no tradeoff.

## Quick start

In any project directory:

```
> create a deck about our Q2 architecture review
```

The `create` skill dispatches a subagent that drafts the markdown, renders it (MARP for decks, pandoc for reports, direct write for general HTML), and saves both files to your CWD. Mermaid diagrams are pre-rendered to inline SVG.

```
> publish it
```

The `publish` skill runs the first-time setup wizard (creates a GitHub Pages repo, persists scope-detected config), then commits the `.md` + `.html` pair as one atomic Trees-API commit. Live URL is surfaced before the commit lands so you can override the destination.

```
> summarize https://alice.github.io/ai-docs/decks/q2-review.html
```

The `read` skill detects an ai-docs URL, fetches the paired `.md`, and feeds *that* to your conversation — not the styled HTML.

## Installation

This plugin is not yet listed on a marketplace. Install manually:

```bash
git clone <repo-url> ~/.claude/plugins/ai-docs
```

Or symlink during development:

```bash
ln -s "$(pwd)" ~/.claude/plugins/ai-docs
```

Then start Claude Code in any directory. The plugin's hooks register on session start.

### Prerequisites

- **`gh` CLI** authenticated (`gh auth login`) — required for `publish` / `unpublish` / `read browse-mode`
- **Node 18+** — required for `marp-cli` (decks). The build script uses `npx --yes @marp-team/marp-cli@latest` so a global install is optional
- **`pandoc`** — required for reports (`brew install pandoc` on macOS, `apt-get install pandoc` on Debian/Ubuntu)
- **`mmdc`** (mermaid-cli) — required for diagram pre-rendering. Auto-fetched via `npx -p @mermaid-js/mermaid-cli mmdc` on first build

If a prerequisite is missing or `gh` isn't authenticated, the `build-error-context` hook will inject the exact install/auth command into the next agent turn.

## Configuration

The setup wizard runs on first publish — no manual config needed. By default, the wizard saves to `~/.config/ai-docs/config.json` and that config applies to every project.

To use a different repo for a specific project, create the marker directory and re-run publish from that project's root:

```bash
mkdir <project>/.ai-docs
```

The wizard re-runs (no config yet at the marker) and saves to `<project>/.ai-docs/config.json` (auto-gitignored). Future publishes from anywhere inside that project read the project-scope config; other projects keep using the user-scope default.

## Architecture

- **Skills** (`skills/<name>/SKILL.md`) — front-door declarations that the orchestrator's skill loader matches on. Each skill dispatches a single agent.
- **Agents** (`agents/*.md`) — own the workflow for a skill. Run inside their own context window so rendered HTML, intermediate edits, and build output stay out of the main conversation.
- **Scripts** (`skills/<name>/scripts/*.sh`) — pure-bash, bats-tested. Every remote mutation goes through `gh api` (no local clone, no per-file commits — single atomic Trees API commits for publish/unpublish).
- **Hooks** (`hooks/*.sh`) — register in `hooks/hooks.json`. Currently four:
  - `auto-allow-plugin-reads.sh` (PreToolUse) — silences permission prompts for plugin-internal Reads.
  - `auto-allow-plugin-scripts.sh` (PreToolUse) — same for plugin-internal Bash, with enriched `permissionDecision: "ask"` previews for destructive scripts (`publish.sh`, `delete.sh`, `setup-wizard.sh`).
  - `build-error-context.sh` (PostToolUse) — install/auth hints for `marp` / `pandoc` / `gh` failures.
  - `no-subagent-redispatch.sh` (PreToolUse Task) — structural deny on subagent re-dispatch after a paused subagent (orchestrator pause-contract enforcement).

For the full design rationale, see the [design spec](docs/superpowers/specs/2026-05-03-ai-docs-creator-design.md). For the implementation breakdown, see the [implementation plan](docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md).

## Testing

```bash
# Shell + hook coverage (147 cases)
bats tests/ -r

# Static integrity drift checks (plugin manifest, agent name resolution, etc.)
bats tests/integrity.bats

# Lint
shellcheck hooks/*.sh skills/*/scripts/*.sh

# Agent SDK evals (vitest + @anthropic-ai/claude-agent-sdk)
npm install
npm run eval
```

The bats and shellcheck commands run hermetically. The SDK evals hit the Anthropic API and cost a few cents per run. See [tests/README.md](tests/README.md) for the full eval-harness contract.

## License

MIT — see [LICENSE](LICENSE).

The vendored `mermaid` skill retains its own MIT license; see [skills/mermaid/LICENSE](skills/mermaid/LICENSE) and [skills/mermaid/NOTICE](skills/mermaid/NOTICE) for attribution.
