---
name: theme
description: Use when the user wants to apply, change, switch, restyle, or remove a visual theme on an ai-docs document — injects per-theme CSS into the rendered `.html` (never touches the `.md` source). Triggers on theme verbs ("theme", "restyle", "apply theme", "change theme", "switch theme", "use the X look", "remove theme", "unstyle") AND on theme slug names: arctic-frost, botanical-garden, desert-rose, forest-canopy, golden-hour, midnight-galaxy, modern-minimalist, ocean-depths, sunset-boulevard, tech-innovation. Also handles listing available themes ("what themes are available?", "/ai-docs:theme list").
---

# theme

Apply, change, or remove a visual theme on a built ai-docs `.html`. Theme is a post-build CSS injection — the `.md` source stays untouched.

## How themes are stored

Each theme is two files under `${CLAUDE_PLUGIN_ROOT}/skills/theme/themes/<slug>.{md,css}`:

- `.md` — palette, typography, "best for" guidance (human + LLM reading)
- `.css` — slide chrome + CSS custom-property declarations consumed by the shared `templates/mermaid-overrides.css.tpl`

The `.css` + the shared mermaid override template are concatenated into a single `<style data-ai-docs-theme="<slug>">…</style>` block injected immediately before `</head>`, preceded by a `<!-- ai-docs-theme: <slug> -->` marker line. The marker is the source-of-truth for "what theme is on this doc"; the builder reads it on rebuild so theme persists across edits.

## Available themes

10 themes ship with the plugin. To see them all with palette swatches, run **list mode** (below).

| Slug | Vibe |
|---|---|
| `arctic-frost` | cool / crystalline |
| `botanical-garden` | verdant / lush |
| `desert-rose` | warm / earthy |
| `forest-canopy` | organic / grounded |
| `golden-hour` | warm / optimistic |
| `midnight-galaxy` | dark / cosmic |
| `modern-minimalist` | clean / neutral |
| `ocean-depths` | deep / oceanic |
| `sunset-boulevard` | vibrant / cinematic |
| `tech-innovation` | sharp / technical |

## When to fire

**Should trigger — apply:**
- "apply forest-canopy to login-deck"
- "theme the q2 report with midnight-galaxy"
- "use the desert-rose look on my deck"
- "switch the theme to modern-minimalist"
- "/ai-docs:theme tech-innovation"

**Should trigger — list:**
- "what themes are available?"
- "show me the themes"
- "/ai-docs:theme list"

**Should trigger — remove:**
- "remove the theme from login-deck"
- "unstyle my deck"
- "/ai-docs:theme none login-deck"

**Should NOT trigger:**
- "create a forest-canopy deck about X" → `create` skill (theme is picked at creation time)
- "publish the themed deck" → `publish` skill
- "what does my deck look like?" → not a theme operation; offer to open `.html`

## Orchestration (main thread)

### Mode A — list

User asks "what themes are available?", "list themes", "show themes":

```
${CLAUDE_PLUGIN_ROOT}/skills/theme/scripts/list-themes.sh
```

Surface the markdown table verbatim. Done.

### Mode B — apply

1. Resolve the target doc:
   - BRIEF names a slug whose `<slug>.md` exists in CWD → use it.
   - BRIEF gives an explicit path → use it.
   - Else `ls *.md` in CWD: 1 match → use it; 2+ matches → `AskUserQuestion` to disambiguate; 0 matches → surface "no `.md` doc in CWD" and STOP.

2. Validate the theme slug. Unknown slug → emit list-themes output and ask the user to pick a valid one (`AskUserQuestion` with the 10 valid slugs as the options is fine; 'Other' input is constrained by the validation re-check). Never proceed with an unknown slug.

3. Dispatch `ai-docs-builder` (iteration mode):

```
description: "Apply <theme> theme to <slug>"
subagent_type: "ai-docs:ai-docs-builder"
prompt: |
  BRIEF: apply <theme> theme to ./<slug>.md
  THEME: <theme>
```

Builder reads existing `.md` (no edits needed for a pure theme swap), rebuilds the `.html`, then runs `apply-theme.sh` at Step 6.5.

4. After return, surface builder's success line verbatim.

### Mode C — remove

Same as Mode B but `THEME: none`. The builder's Step 6.5 detects `none` and runs `apply-theme.sh --strip`.

## Multi-doc cardinality

If the user asks to theme multiple docs in one request ("apply forest-canopy to both decks"), dispatch one builder call per doc, sequentially. Themes don't bundle (each is a separate iteration; rebuilds are independent).

## What this skill must NOT do

- Never edit `.md` source. Themes live in `.html` only.
- Never hand-write theme CSS into a built `.html` — always go through `apply-theme.sh` so the marker + style block stay consistent.
- Never dispatch a custom theme. v1 ships 10 fixed themes; custom-theme generation is future work.
- Never theme a document that isn't already built. If `<slug>.html` doesn't exist, the user needs to `create` first (the create flow has its own theme picker — that's the right path for a new doc).

## Output contract

**Success — apply or change:**

> Themed `<slug>` with `<theme>`. Reload `./<slug>.html` to see it.

**Success — remove:**

> Theme removed from `<slug>`. Reload `./<slug>.html` to see the un-themed render.

**Success — list:**

> (markdown table from list-themes.sh, verbatim)
