# Recipe: MARP slide decks

For decks (presentations, slide-style content), use [MARP](https://marp.app/): markdown-driven slides rendered to HTML by `marp-cli`.

## Workflow

1. Start from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/deck.md`.
2. Edit slide content (each `---` separator is a new slide).
3. Save as `<slug>.md` in CWD.
4. Run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-marp.sh <slug>.md`.
5. The script produces `<slug>.html` in the same directory and ensures the `<link rel="alternate" type="text/markdown" href="<slug>.md">` is present.

## MARP frontmatter

Every deck `.md` MUST have:

```yaml
---
marp: true
theme: default     # or: gaia, uncover (built-in MARP themes)
paginate: true     # show slide numbers
---
```

## Authoring guidelines

- One main idea per slide
- 6 bullets max per slide; if you need more, split
- Code blocks render fine; keep them short (10 lines max per slide)
- Speaker notes go after `<!-- _backgroundColor: white -->` HTML comments — they don't render in slides but are searchable in the source

## Slide separator

Use `---` on its own line to separate slides. Don't use `---` inside frontmatter blocks (use `...` to close YAML frontmatter if needed).

## Build prerequisites

- Node 18+ (`marp-cli` requires it)
- No global install needed — `npx --yes @marp-team/marp-cli@latest` runs the latest published version per call
