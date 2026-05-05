# `ai-docs` — Plugin Design Spec

**Status:** Draft, design phase
**Date:** 2026-05-03
**Author:** Brainstormed with the user via the superpowers brainstorming skill

## Problem statement

LLM users increasingly prefer authoring documents in HTML rather than PDF, Word, or PowerPoint for two reinforcing reasons:

**HTML is easy for AI tools to consume:**

- HTML carries semantic structure already — headings, lists, tables, sections — without needing format-specific extractors
- Stripping non-content tags is straightforward; converting PDF/Word to clean text is not
- Markdown sources can be paired alongside the rendered HTML for even cleaner extraction
- No proprietary tooling required

**HTML is fast for AI to produce, and rich for humans to review:**

- LLMs can generate dynamic, interactive HTML (decks, dashboards, demos, reports) quickly
- Hosted on free platforms like GitHub Pages, the result is a live URL humans can share, click, and review immediately
- No conversion step between "AI output" and "human-shareable artifact"

The combination is the unique advantage: PDF/Word are human-friendly but AI-hostile; raw markdown is AI-friendly but visually bare. HTML serves both audiences well — and a paired `.md` source ensures the AI consumption path stays trivially clean even as the HTML grows richer.

Today, an LLM user who wants to publish an HTML doc still has to: set up a GitHub repo, configure GitHub Pages, push files, and remember the conventions that keep the result AI-readable. That's a lot of friction for what should be "let's create an HTML deck about Q2 metrics."

## Goal

Ship a Claude Code plugin (`ai-docs`) that turns this multi-step process into natural-language interactions:

> User: "create an HTML deck about Q2 metrics"
> Claude: [drafts the deck, writes .md and .html locally]
> User: "publish it"
> Claude: [first-time only: walks through repo + Pages setup; thereafter: pushes the doc, surfaces the URL]

A second persona — the **reader** — should be able to paste an ai-docs URL and have Claude consume it efficiently, *without* loading the entire rendered HTML into the main conversation context.

## Design principles

1. **Dual-purpose by construction.** Generated documents are equally serviceable for AI consumption and human review. The AI-friendly conventions (semantic tags, content in DOM, structured markup, no decorative cruft) are also good HTML practice — they produce clean, readable, human-pleasant output. We're not trading one audience for the other. Where richer human-facing affordances make sense (sidebar TOC for reports, MARP themes for decks), we add them when they don't degrade extractability.
2. **Markdown source preserved alongside HTML.** Every doc ships as a `.md` + `.html` pair. The `.md` is the AI-ideal source; the `.html` is the human-ideal rendering. Both are first-class.
3. **Lean MVP.** Every feature must justify its complexity. Defer index pages, multi-host support, doc lifecycle ops, and similar to v2.
4. **Progressive disclosure.** A reader-only user shouldn't load create/publish infrastructure. An author shouldn't load publish until they actually want to publish. Skills are scoped to their workflow.
5. **Standards over invention.** Use `<link rel="alternate" type="text/markdown">` (a real web standard) rather than custom meta tags. Don't invent conventions where standards exist.
6. **Honest scope.** The plugin solves context-pollution-free reading for *plugin users*. It does not promise to solve it for arbitrary AI tools that fetch HTML naively.

## Architecture

### Two repositories

- **Plugin repo** (folder name `ai-docs-plugin/`, plugin name `ai-docs` in `plugin.json`): the Claude Code plugin source. Holds skills, agents, hooks, scripts, templates, references, and licensing.
- **User content repo** (`ai-docs` by default, configurable): created at runtime by the publish skill on first publish. Holds the user's generated `.md`+`.html` documents and is served by GitHub Pages. **Managed entirely via `gh api` — no local clone is created or maintained.**

These are distinct. The plugin code lives in one. The user's docs live in another.

### Plugin layout

```
ai-docs-plugin/
├── .claude-plugin/
│   └── plugin.json                    # plugin manifest
├── agents/
│   ├── ai-docs-builder.md             # owns build workflow
│   ├── ai-docs-publisher.md           # owns publish workflow
│   └── ai-docs-reader.md              # owns read workflow
├── hooks/
│   ├── hooks.json                     # hook registrations (A and C)
│   ├── build-error-context.sh         # Hook A script
│   └── validate-doc.sh                # Hook C script
├── skills/
│   ├── create/
│   │   ├── SKILL.md                   # front door + AI-first principle + dispatch
│   │   ├── recipes/
│   │   │   ├── general-html.md        # AI-first conventions for arbitrary HTML
│   │   │   ├── pandoc-reports.md      # long-form reports → pandoc with sidebar TOC
│   │   │   └── marp-decks.md          # slide decks → marp-cli
│   │   ├── templates/
│   │   │   ├── base.html              # minimal AI-first HTML5 starter
│   │   │   ├── deck.md                # MARP front-matter starter
│   │   │   ├── report.html            # pandoc template with sticky sidebar TOC
│   │   │   └── report.css             # report styling
│   │   └── scripts/
│   │       ├── build-marp.sh          # wraps `npx @marp-team/marp-cli@latest`
│   │       └── build-pandoc.sh        # wraps pandoc + injects AI-source link
│   ├── publish/
│   │   ├── SKILL.md                   # front door + dispatch (new + update via overwrite)
│   │   ├── adapters/
│   │   │   └── github-pages.md        # adapter for GH Pages (the only one in v1)
│   │   ├── scripts/
│   │   │   ├── setup-wizard.sh        # gh auth check, gh repo create (no clone), Pages enable
│   │   │   ├── publish.sh             # gh api PUT contents (create or update via SHA)
│   │   │   ├── find-remote.sh         # gh api search user's repo for slug → 0/1/N paths + SHAs
│   │   │   ├── status.sh              # gh api commits + pages/builds
│   │   │   └── _config.sh             # resolves config path from install scope, read/write
│   │   └── templates/
│   │       └── repo-init/
│   │           └── README.md          # PUT to user's new ai-docs repo via gh api
│   ├── unpublish/
│   │   ├── SKILL.md                   # front door + dispatch (delete flow)
│   │   └── scripts/
│   │       └── delete.sh              # gh api DELETE contents (after confirmation)
│   ├── read/
│   │   ├── SKILL.md                   # front door + dispatch
│   │   ├── scripts/
│   │   │   ├── find-md-source.sh      # curl + head + grep → returns .md URL (doc mode)
│   │   │   ├── fetch-md.sh            # downloads .md to /tmp, returns local path
│   │   │   └── browse-repo.sh         # gh api repos/<o>/<r>/contents → structured listing (browse mode)
│   │   └── references/
│   │       └── fallback-extraction.md # when AI-source link is missing
│   └── mermaid/                       # vendored from WH-2099/mermaid-skill
│       ├── SKILL.md
│       ├── LICENSE                    # upstream MIT preserved
│       ├── NOTICE                     # attribution
│       └── ...                        # rest of upstream content
├── README.md
├── LICENSE
└── CHANGELOG.md
```

### Roles in the architecture

| Unit | What it does | When it fires |
|---|---|---|
| **Skill** (e.g., `create`) | Auto-trigger front door with `description`, `when_to_use`, `allowed-tools`. Tells Claude when to dispatch the agent. User-invocable as `/ai-docs:<skill>`. | Natural language match OR explicit slash invocation |
| **Agent** (e.g., `ai-docs-builder`) | Owns the multi-step workflow with isolated context and a tool allowlist. Reads recipes/templates from its skill folder. | Dispatched by the skill |
| **Script** (e.g., `build-marp.sh`) | Mechanical operation invoked by the agent via Bash | Agent runs it |
| **Hook** (e.g., `build-error-context.sh`) | Out-of-band enforcement / context injection at lifecycle events | Fired by harness on Bash failure or matching Write |
| **Recipe / Template / Reference** | Static reference content the agent reads on demand | Agent reads when relevant to the current task |

## The five skills

### `create`

**Purpose:** Generate single self-contained HTML documents (with `.md` companions) — articles, reports, decks, dashboards.

**Trigger:** auto-fires on "create an HTML doc," "build a deck," "generate a presentation," "write an article," "make an HTML page," "draft a report," etc. Also `/ai-docs:create [topic]`.

**SKILL.md contents:**
1. The dual-purpose principle (elevated to the top): documents serve AI consumers and human reviewers equally well. AI-friendly conventions are also good HTML practice; richer human-facing affordances (sidebar TOC, MARP themes) are added when they don't degrade extractability.
2. Static-hosting constraints: no server code, no secrets, no DB. Workarounds: client-side fetch to public APIs, prerendered data baked into the file, static asset references.
3. Output convention: write to current working directory with a slug-based filename. Always produce a `.md` + `.html` pair.
4. Dispatch instruction: invoke the `ai-docs-builder` agent with the user's brief or the file to modify.
5. Publishing handoff: after the agent returns, surface this verbatim to the user:
   > "Doc saved to ./<filename>.html (and ./<filename>.md). To publish to GitHub Pages, just ask — that loads the publish skill."

**Frontmatter:**
- `description`: triggers on natural HTML/deck/report creation requests
- `when_to_use`: when the user wants to author a new HTML document of any kind
- `allowed-tools`: `Read`, `Write`, `Edit`, `Bash`, `Agent`

### `publish`

**Purpose:** Push generated docs to the user's GitHub Pages site via `gh api` — handles new publishes and in-place updates (overwrite at same path).

**Trigger:** auto-fires on "publish it," "push to GitHub Pages," "make this live," "update the published version," "republish," "push the changes." Also `/ai-docs:publish [path]`.

**Repo boundary:** publishes only to the user's configured repo (read from `config.json` at runtime). Never writes to anyone else's repo — even if the user references a teammate's URL in conversation, publish targets remain bounded to the user's own repo. Reading other ai-docs repos is the read skill's job.

**SKILL.md contents:**
1. Workflow overview (dispatch the agent; agent handles setup wizard, new-publish, and update branching — all via `gh api`, no local clone).
2. Path resolution & collision detection: agent runs `find-remote.sh` against the user's repo to slug-match — 0 hits = new publish at default `<doc-type>/<YYYY-MM-DD>/<slug>` path; 1 hit = "overwrite at existing path?" prompt; 2+ hits = disambiguate.
3. Update mechanics: `gh api GET /contents/<path>` returns SHA when the file exists; PUT with that SHA = update commit, PUT without SHA = create commit. The Contents API handles both.
4. Provider-agnostic framing — defers to the active adapter (`github-pages.md` in v1).
5. Adapter contract (rubric form): `init(config) → repo`, `publish(local_files, dest_path) → url`, `delete(dest_path) → ok`, `status(target) → status`.
6. Visibility note: free Pages requires public repo; surface in setup wizard.
7. **Iteration tip** for SKILL.md: "Updating the published version of a doc? Either accept the prompt to overwrite the existing path, or republish to a new path (different date subfolder or slug) to keep both versions live."

**Frontmatter:**
- `description`: triggers on publish/push/deploy/update/republish requests for ai-docs documents
- `when_to_use`: when the user has a generated doc and wants it on a live URL, or wants to update a previously-published doc
- `allowed-tools`: `Read`, `Bash`, `Agent`

### `unpublish`

**Purpose:** Remove a previously-published doc from the user's GitHub Pages site via `gh api DELETE` (the URL will 404 after the next deploy). Git history preserves the file.

**Trigger:** auto-fires on "unpublish it," "delete the published deck," "remove the postmortem from the site," "take down Q2." Also `/ai-docs:unpublish [slug]`.

**Repo boundary:** same as `publish` — operates only on the user's configured repo.

**SKILL.md contents:**
1. Workflow overview (dispatch the publisher agent in `mode=delete`).
2. Search → confirm → delete flow: agent runs `find-remote.sh` against the user's repo to locate the doc and capture its SHA; surfaces the resolved path(s); requires explicit user confirmation that includes the URL-will-404 warning before destructive action.
3. CWD policy: leaves CWD copies alone by default; asks once whether to remove them too (default no).
4. Recovery note: file remains in git history of the remote repo (recoverable via the GitHub UI or `git clone` + `git checkout <sha> -- <path>` if needed).

**Frontmatter:**
- `description`: triggers on unpublish/delete/remove/takedown requests for previously-published ai-docs documents
- `when_to_use`: when the user wants a published doc removed from the live URL
- `allowed-tools`: `Read`, `Bash`, `Agent`

### `read`

**Purpose:** Consume ai-docs URLs efficiently — fetch the markdown source instead of loading rendered HTML into main context.

**Trigger:** auto-fires when a user pastes a URL that:
- Declares `<link rel="alternate" type="text/markdown">` in its `<head>`, OR
- Matches a GitHub Pages path `<owner>.github.io/<repo>/...` where `<repo>` ends in `ai-docs` (or matches the user's configured repo name), OR
- Is a GitHub repo URL `github.com/<owner>/<repo>` where `<repo>` ends in `ai-docs` — this is *browse mode* (list available docs rather than read one)

Also `/ai-docs:read <url>`.

**SKILL.md contents:**
1. URL classification (the agent decides):
   - **Doc URL** (Pages or direct file): fetch + extract flow
   - **Repo root URL** (`github.com/<owner>/ai-docs`): browse flow — list available docs
2. The fetch + extract technique: dispatch the `ai-docs-reader` agent. The agent runs `find-md-source.sh` (curl + head -c + grep for the alternate link), then `fetch-md.sh` (downloads to /tmp), and returns the .md content or path.
3. The browse technique: agent runs `gh api repos/<owner>/<repo>/contents/<path>` recursively (or shallow per-folder) to list `.md` files; returns a structured listing organized by folder (`decks/`, `reports/`, `docs/`); main agent presents the list and asks which doc to read.
4. Main agent reads the small clean .md (or browses the listing) and answers the user's question.
5. Cleanup: temp file deleted at end of conversation.

**Frontmatter:**
- `description`: triggers on requests to read/summarize/query AI-friendly HTML docs OR browse an ai-docs repo
- `when_to_use`: when the user pastes a URL that looks like an ai-docs document or repository and wants its content
- `allowed-tools`: `Bash`, `Read`, `Agent`

### `mermaid`

**Purpose:** Diagram generation — vendored from `WH-2099/mermaid-skill` under MIT license.

**Trigger:** auto-fires on diagram requests (flowchart, sequence, class diagram, etc.). Also `/ai-docs:mermaid`.

**Status:** standalone, no agent. Direct-invocation skill that any workflow (e.g., `create`) can compose with.

**Attribution:** upstream `LICENSE` file preserved verbatim; `NOTICE` file added with attribution to original author.

## The three agents

Each agent is a single `.md` file in `agents/` with frontmatter (name, description, tools, model) and a detailed prompt that references into its companion skill's `recipes/`, `templates/`, and `scripts/`.

### `ai-docs-builder`

**Tools:** `Read`, `Write`, `Edit`, `Bash`

**Workflow:**
1. Receive brief or file path from main.
2. Determine doc type (deck, report, general HTML) from the brief.
3. Read the appropriate recipe (`marp-decks.md`, `pandoc-reports.md`, or `general-html.md`).
4. Draft the markdown source (or edit existing if a file path was given).
5. Write `.md` to CWD.
6. Run the build script (`build-marp.sh` or `build-pandoc.sh`) to produce the `.html`.
7. For "general HTML" type without a natural source, write both `.md` (abstract/extract) and `.html` directly.
8. Verify the resulting `.html` includes `<link rel="alternate" type="text/markdown" href="<slug>.md">`.
9. Return brief confirmation: file paths + 2-line summary.

**Iteration:** subsequent edits ("make slide 3 more concise") are fresh agent dispatches with the file path + instruction. The `.md` on disk is the persistent state.

**Implementation note (2026-05-04):** the shipped `agents/ai-docs-builder.md` extends this skeleton with three hardened rules and a mode-detection step that emerged from eval testing — see the live file for the authoritative workflow. In summary: (1) `.md` is source of truth, `.html` is always regenerated never hand-edited; (2) a successful Write IS the approval gate (no second "ready to build?" prompt); (3) finish in one dispatch. A "Step 0" determines creation vs. iteration mode from the brief's verbs and any path/slug references before doing anything else. The builder also preloads the vendored `mermaid` skill via the agent's `skills:` frontmatter (`skills: [ai-docs:mermaid]`) so diagram support composes in without a sub-dispatch.

### `ai-docs-publisher`

**Tools:** `Read`, `Bash` (no `Write`/`Edit` — publisher only reads CWD files and emits `gh api` calls to the user's remote repo)

**Modes:** `new` | `update` | `delete`. Mode is determined by the dispatching skill plus collision detection — never operates on anything outside the user's configured repo.

**Workflow:**
1. Receive input from main: doc paths in CWD (`publish` skill) or slug query (`unpublish` skill), plus the dispatching skill name.
2. Resolve config path via `_config.sh` (scope-matched — see Configuration section). Check it. If missing → setup wizard:
   1. Verify `gh auth status`. If not authenticated, halt with clear instructions.
   2. Ask: existing GitHub repo or create new?
   3. If create: ask for name (default `ai-docs`), confirm public visibility with trade-off note, run `gh repo create --public --add-readme` (no `--clone`).
   4. Enable Pages: `gh api repos/<owner>/<repo>/pages -X POST -f source[branch]=main -f source[path]=/`.
   5. PUT a tailored `README.md` from `templates/repo-init/` via `gh api` (overwrites the auto-generated one).
   6. Persist config (no `local_path` field — there is no local clone).
3. Run `find-remote.sh <slug>` against the user's repo (one `gh api` recursive contents call). Branch by dispatching skill and result count:

   | Match count | Dispatched by `publish` | Dispatched by `unpublish` |
   |---|---|---|
   | 0 | **new** mode → step 4 | Report "no published doc matching `<slug>`" and stop |
   | 1 | Surface match: "Found `<path>` in your repo. Overwrite (Y/n) or type a new path to publish as separate doc?" → **update** mode if Y, **new** mode (with user-typed path) otherwise | **delete** mode → step 6 |
   | 2+ | List matched paths, user picks one (overwrite at picked path = update) or types a new path (= new) | List matched paths, user picks → step 6 |

4. **New mode** — propose destination path. Default pattern is `<doc-type>/<YYYY-MM-DD>/<slug>.{html,md}` — date subfolders make chronological browsing easy and avoid slug collisions across re-publishes. Surface the proposal to the user with the option to override:
   > "Proposing: `decks/2026-05-03/q2.{html,md}`. Press enter to accept, or type any custom folder tree."

   The user's override is used verbatim. Before publishing, re-check the chosen path with `gh api GET /contents/<path>` — if it exists, fall through to the update prompt (step 5).
5. **New / update modes — perform the publish:**
   - Read `.md` and `.html` from CWD; base64-encode each.
   - For each file: `gh api repos/<owner>/<repo>/contents/<path> -X PUT -f message="Add <slug>"` (or `"Update <slug>"`) `-f content=<base64>` `-f sha=<existing-sha>` (sha included only for update).
   - Two API calls per publish (one per file) → two commits in git history. Acceptable v1 trade-off; bundling via the Trees API is a v2+ concern.
   - Return: published URL + first-deploy delay note (1-3 min for first publish; subsequent updates redeploy in ~1 min).
6. **Delete mode** — confirmation prompt (mandatory):
   > "Delete `decks/2026-05-03/q2.{html,md}` from your published repo? URL will 404 after next Pages deploy (1-3 min). Git history preserves the file (recoverable). (yes/no)"

   On yes: for each file, `gh api repos/<owner>/<repo>/contents/<path> -X DELETE -f message="Delete <slug>" -f sha=<sha>` (SHA captured by `find-remote.sh`). Then ask: "Also remove `./<slug>.{md,html}` from CWD? (y/N)" — N default. Return: deletion confirmation + 1-3 min Pages-deploy note.

### `ai-docs-reader`

**Tools:** `Bash`, `Read` (no `Write`/`Edit` — reader is read-only on user's filesystem; writes to `/tmp/` via Bash)

**Workflow:**

1. Receive URL from main.
2. **Classify the URL:**
   - `github.com/<owner>/<repo>` (where `<repo>` ends in `ai-docs` or matches the user's known repo) → **browse mode**
   - `<owner>.github.io/<repo>/...` or any URL with `.html` → **doc mode**
   - Other → **doc mode** (try anyway; fall back if it fails)
3. **Doc mode:**
   1. Run `find-md-source.sh <url>`:
      - `curl -s "$URL" | head -c 10000`
      - `grep -oE` for `rel="alternate" type="text/markdown" href="..."`
      - Resolve relative → absolute URL
      - Return the .md URL or "no-hint"
   2. If "no-hint": fall back per `references/fallback-extraction.md` (try `.html` → `.md` URL convention; if 404, use `pandoc <url> -t plain` or `html2text` to strip the HTML to plain text inside the agent).
   3. Run `fetch-md.sh <md-url>` → downloads to `/tmp/<slug>.md`, returns path.
   4. Return the path + content (the small `.md`) to main.
4. **Browse mode:**
   1. Parse `<owner>/<repo>` from the URL.
   2. Run `gh api repos/<owner>/<repo>/contents` recursively (or per-folder) to list `.md` files.
   3. Group results by top-level folder (`decks/`, `reports/`, `docs/`, etc.).
   4. Return a structured listing to main: per-folder bullet list with filenames and (if present) titles extracted from the first `# H1` of each `.md` (cheap to grep without downloading the full file).
   5. Main agent presents the list and asks the user which doc to read; that turns into a doc-mode round trip.

## The hooks

### Hook A — `PostToolUse` on Bash failures

Fires when build/publish scripts fail. Detects common failure patterns (command not found, missing dep, auth not set up) and injects `additionalContext` with the right install or fix command.

```json
{
  "PostToolUse": [
    {
      "matcher": "Bash",
      "if": "Bash(marp *) || Bash(pandoc *) || Bash(gh *) || Bash(npx @marp-team/marp-cli@* *)",
      "hooks": [
        { "type": "command",
          "command": "${CLAUDE_PLUGIN_ROOT}/hooks/build-error-context.sh",
          "timeout": 10 }
      ]
    }
  ]
}
```

The script reads tool input/output, checks for failure patterns, and prints structured `additionalContext` like:
> "marp-cli not installed. Install with: `npm i -g @marp-team/marp-cli@latest` (requires Node 18+)."

### Hook B — `PreToolUse` auto-allow for plugin-internal Read and Bash

Fires before any `Read` or `Bash` tool call. Auto-approves calls that target files inside `${CLAUDE_PLUGIN_ROOT}` (recipes, templates, scripts the plugin's own agents need to do their job) and falls through silently for everything else, leaving the user's normal permission rules intact for anything outside the plugin.

Without this hook, end users would face a permission prompt every time a plugin agent reads a recipe or runs a build script — a punishing UX. With it, plugin-internal calls are invisible; user-targeting actions (writes to CWD, network calls, `gh api` to the user's repo) still surface as usual.

```json
{
  "PreToolUse": [
    {
      "matcher": "Read",
      "hooks": [
        { "type": "command",
          "command": "${CLAUDE_PLUGIN_ROOT}/hooks/auto-allow-plugin-reads.sh" }
      ]
    },
    {
      "matcher": "Bash",
      "hooks": [
        { "type": "command",
          "command": "${CLAUDE_PLUGIN_ROOT}/hooks/auto-allow-plugin-scripts.sh" }
      ]
    }
  ]
}
```

Each script emits `hookSpecificOutput.permissionDecision: "allow"` (the canonical PreToolUse schema — the legacy `{"decision":"allow"}` form is silently ignored by current Claude Code) only when scope matches; otherwise exits 0 with empty stdout, which is "no decision" and lets the normal permission flow proceed.

### Hook C — `PostToolUse` on Write|Edit for AI-first compliance

Fires after writes to docs paths. Validates the file follows AI-first conventions and required metadata. Uses `additionalContext` to nudge fixes (does NOT `exit 2`; doesn't block).

```json
{
  "PostToolUse": [
    {
      "matcher": "Write|Edit",
      "hooks": [
        { "type": "command",
          "command": "${CLAUDE_PLUGIN_ROOT}/hooks/validate-doc.sh",
          "timeout": 15 }
      ]
    }
  ]
}
```

The script reads `tool_input.file_path`, checks if it matches docs paths (`*/decks/`, `*/reports/`, `*/docs/` segments with `.html` or `.md` extension), and validates:
- For `.html`: `<link rel="alternate">` is present (when a `.md` sibling exists), basic AI-first checks (has `<main>` or `<article>`, no obvious cruft like inline event handlers)
- For `.md` MARP files in `decks/`: frontmatter has `marp: true` and a theme

If validation fails, injects `additionalContext` with the issue and a fix suggestion.

## End-to-end UX walkthroughs

### Journey 1 — First-time builder + publisher

```mermaid
sequenceDiagram
    actor User
    participant Main as Main (Claude)
    participant Builder as ai-docs-builder
    participant Publisher as ai-docs-publisher
    participant GitHub

    User->>Main: "create an HTML deck about Q2 metrics review"
    Note over Main: create skill auto-triggers
    Main->>Builder: dispatch with brief
    Builder->>Builder: draft MARP md → ./q2.md<br/>build-marp.sh → ./q2.html
    Note right of Builder: Hook C fires on Write of .html<br/>validates → silent on success
    Builder-->>Main: "Deck created (8 slides). ./q2.md + ./q2.html"
    Main-->>User: "Saved ./q2.md (AI source) + ./q2.html.<br/>To publish, just ask."

    User->>Main: "publish it"
    Note over Main: publish skill auto-triggers
    Main->>Publisher: dispatch ./q2.{md,html}
    Note over Publisher: no config → setup wizard
    Publisher->>GitHub: gh auth check<br/>gh repo create --public --add-readme (no clone)<br/>gh api ... pages -X POST (enable Pages)<br/>gh api PUT README.md (custom)
    Publisher->>Publisher: persist config (scope-matched path)<br/>(no local_path field)
    Publisher->>GitHub: find-remote.sh q2 → 0 hits (new repo)
    Publisher-->>Main: propose decks/2026-05-03/q2.{html,md}
    Main-->>User: "Proposing decks/2026-05-03/q2.{html,md}.<br/>Enter to accept, or type any custom folder tree."
    User->>Main: accept (or custom path)
    Main->>Publisher: confirmed path
    Publisher->>GitHub: gh api PUT contents/...q2.md (no SHA = create)<br/>gh api PUT contents/...q2.html (no SHA = create)
    Publisher-->>Main: "Published: rulyone.github.io/ai-docs/decks/2026-05-03/q2.html"
    Main-->>User: "Published. First Pages deploy 1-3 min."
```

### Journey 2 — Returning user (no setup)

Subsequent builds and publishes skip the wizard; config is loaded from the scope-matched path resolved by `_config.sh`. Each turn dispatches the relevant agent with the current task — same shape as Journey 1 minus the "no config → setup wizard" branch.

### Journey 3 — Reader, doc mode (single document URL)

```mermaid
sequenceDiagram
    actor User
    participant Main as Main (Claude)
    participant Reader as ai-docs-reader
    participant Web

    User->>Main: "summarize https://teammate.github.io/ai-docs/decks/q3-plan.html"
    Note over Main: read skill auto-triggers
    Main->>Reader: dispatch URL (DOC mode)
    Reader->>Web: find-md-source.sh<br/>(curl + head -c 10000 + grep alternate link)
    Web-->>Reader: resolved → q3-plan.md
    Reader->>Web: fetch-md.sh → /tmp/q3-plan.md
    Web-->>Reader: .md content
    Reader-->>Main: /tmp/q3-plan.md path
    Note over Main: reads small clean .md<br/>(HTML never enters main context)
    Main-->>User: "Q3 plan covers four bets... Source: q3-plan.md"
```

### Journey 3b — Reader, browse mode (repo URL)

```mermaid
sequenceDiagram
    actor User
    participant Main as Main (Claude)
    participant Reader as ai-docs-reader
    participant GitHub

    User->>Main: "review this: https://github.com/teammate/ai-docs"
    Note over Main: read skill auto-triggers
    Main->>Reader: dispatch URL (BROWSE mode — repo URL, ends in ai-docs)
    Reader->>GitHub: browse-repo.sh teammate/ai-docs<br/>(gh api contents recursively, filter .md, grep H1)
    GitHub-->>Reader: structured listing
    Reader-->>Main: decks/, reports/, docs/ — files with H1 titles
    Main-->>User: "Found 4 docs: decks (Q2 Review, Q3 Plan),<br/>reports (April Postmortem), docs (Onboarding). Which?"

    User->>Main: "the postmortem"
    Main->>Reader: dispatch (DOC mode, resolved URL)
    Note over Reader: same fetch + extract flow as Journey 3
    Reader-->>Main: /tmp/postmortem-2026-04.md
    Main-->>User: summary
```

### Journey 4 — Build failure recovery (Hook A)

```mermaid
sequenceDiagram
    actor User
    participant Main as Main (Claude)
    participant Builder as ai-docs-builder
    participant Bash
    participant HookA as Hook A

    User->>Main: "create a deck about onboarding"
    Note over Main: create skill auto-triggers
    Main->>Builder: dispatch
    Builder->>Bash: build-marp.sh
    Bash--xBuilder: command not found (marp-cli missing)
    Note over HookA: PostToolUse Bash(marp *) failure
    HookA->>HookA: build-error-context.sh<br/>detects "command not found"
    HookA-->>Builder: additionalContext:<br/>"marp-cli not installed. Install: npm i -g @marp-team/marp-cli@latest"
    Builder-->>Main: install instruction
    Main-->>User: "marp-cli isn't installed. Run:<br/>npm i -g @marp-team/marp-cli@latest (needs Node 18+).<br/>Then ask me to retry."
```

### Journey 5 — Update an existing published doc (in-place overwrite)

```mermaid
sequenceDiagram
    actor User
    participant Main as Main (Claude)
    participant Publisher as ai-docs-publisher
    participant GitHub

    User->>Main: edits ./q2.md (and rebuilds ./q2.html), then "republish"
    Note over Main: publish skill auto-triggers
    Main->>Publisher: dispatch ./q2.{md,html}
    Publisher->>GitHub: find-remote.sh q2 → 1 match:<br/>decks/2026-05-03/q2.{html,md} (+ SHAs)
    Publisher-->>Main: "Found decks/2026-05-03/q2.{html,md} in your repo.<br/>Overwrite? (Y/n, or type new path)"
    Main-->>User: prompt
    User->>Main: yes
    Main->>Publisher: confirmed (update mode)
    Publisher->>GitHub: gh api PUT contents/...q2.md -f sha=<sha> (= update)<br/>gh api PUT contents/...q2.html -f sha=<sha> (= update)
    Publisher-->>Main: "Updated: rulyone.github.io/ai-docs/decks/2026-05-03/q2.html"
    Main-->>User: "Updated. Pages redeploys in ~1 min. URL unchanged."
```

### Journey 5b — Editing a published doc whose source isn't in CWD

No special skill needed: the `read` skill already fetches the published `.md` to `/tmp`. From there, the user copies it into CWD as `./q2.md`, edits, optionally rebuilds the `.html` via the `create` skill, then republishes (Journey 5 flow).

### Journey 6 — Unpublish (delete) a published doc

```mermaid
sequenceDiagram
    actor User
    participant Main as Main (Claude)
    participant Publisher as ai-docs-publisher
    participant GitHub

    User->>Main: "unpublish my Q2 deck"
    Note over Main: unpublish skill auto-triggers
    Main->>Publisher: dispatch slug "q2" (mode=delete)
    Publisher->>GitHub: find-remote.sh q2 → 1 match:<br/>decks/2026-05-03/q2.{html,md} (+ SHAs)
    Publisher-->>Main: "Delete decks/2026-05-03/q2.{html,md} from your repo?<br/>URL will 404 after next Pages deploy.<br/>Git history preserves file. (yes/no)"
    Main-->>User: confirmation prompt
    User->>Main: yes
    Main->>Publisher: confirmed
    Publisher->>GitHub: gh api DELETE contents/...q2.md -f sha=<sha><br/>gh api DELETE contents/...q2.html -f sha=<sha>
    Publisher-->>Main: "Also remove ./q2.{md,html} from CWD? (y/N)"
    Main-->>User: prompt
    User->>Main: N
    Publisher-->>Main: "Deleted. URL will 404 in 1-3 min. CWD copies preserved."
    Main-->>User: relays
```

## File-format conventions

### File-location lifecycle

| Phase | Where files live | Why |
|---|---|---|
| **Build** | Current working directory (CWD), filename `<slug>.{md,html}` | The user wants to see and iterate on drafts in their workspace. Subsequent edits overwrite the same files (single-file evolution, no versioning). |
| **Read** | `/tmp/<slug>.md` | Downloaded content is transient — no reason to clutter CWD with another copy. |
| **Publish** | Read from CWD; PUT directly into the user's remote repo at `<doc-type>/<YYYY-MM-DD>/<slug>.{md,html}` via `gh api`. No local clone. | Remote-only avoids local-state drift, removes git CLI dependencies, and keeps the workflow stateless on disk. CWD copy remains until the user deletes it. |

We deliberately do NOT use `/tmp` for builds — drafts in `/tmp` are too easy to lose (OS auto-cleanup) and harder to find when iterating. Build scripts (`marp-cli`, `pandoc`) may use their own internal temps, which we don't manage.

### Pair convention (`.md` + `.html` for every doc)

All generated documents come as a `.md` + `.html` pair:

- **MARP decks**: `.md` is the MARP source; `.html` is rendered by `marp-cli`.
- **Pandoc reports**: `.md` is the pandoc source; `.html` is rendered by pandoc with sidebar TOC template.
- **General HTML** (interactive demos, dashboards, landing pages): no natural source — the AI writes the `.html` AND a companion `.md` that captures the content as a structured extract/abstract.

Both files travel together to the user's repo and are pushed to GitHub Pages.

### AI-source marker

Every generated `.html` includes:

```html
<head>
  ...
  <link rel="alternate" type="text/markdown" href="<slug>.md">
  ...
</head>
```

This is a real web standard. No custom meta tags. The `read` skill greps for this link to find the markdown source.

### Writing conventions for HTML (in `recipes/general-html.md`)

The conventions below are AI-friendly *and* result in clean, readable HTML for humans. They're not about asceticism — they're about avoiding HTML choices that hurt extraction without much human upside.

- Semantic tags only (`<main>`, `<article>`, `<section>`, `<header>`, `<nav>`, `<footer>`, `<aside>`)
- Structured content in structured tags (`<table>`, `<dl>`, `<ol>`, `<ul>`, `<pre>`, `<blockquote>`, `<figure>`)
- All content in DOM, not JS-rendered
- Class/id attributes carry no semantic load
- No web fonts, icon fonts, decorative SVGs, animations, hero images
- Inline CSS minimal, at end of `<head>`
- Strict heading outline (`h1` → `h2` → `h3` with no gaps)
- Anti-patterns: inline event handlers, lazy-loaded content, modal-only content, content hidden behind interactions

## Configuration

Config scope follows install scope. The `_config.sh` script inspects `${CLAUDE_PLUGIN_ROOT}` at runtime and chooses where to read/write `config.json`:

| Install scope | Detection rule | Config path |
|---|---|---|
| **User-scope** | `${CLAUDE_PLUGIN_ROOT}` is under `~/.claude/` | `~/.config/ai-docs/config.json` |
| **Project-scope** | `${CLAUDE_PLUGIN_ROOT}` is under a `<project>/.claude/plugins/` ancestor of CWD | `<project-root>/.ai-docs/config.json` (auto-added to `.gitignore`) |

Rationale: a user-scope install means the user wants the plugin in every project — config is global. A project-scope install means the user scoped the plugin to one project — config stays with that project. Either way, the user's install-time choice automatically determines config scope; no separate wizard question needed.

**Why not write inside `${CLAUDE_PLUGIN_ROOT}` itself:** marketplace-installed plugins live in versioned cache dirs (`~/.claude/plugins/cache/<marketplace>/<plugin>/<version>/`) that get replaced on update — config inside would be lost. A sibling data location survives plugin updates.

**Implementation note to verify in plan phase:** `${CLAUDE_PLUGIN_ROOT}` availability and exact resolved value across install paths (user, project, marketplace cache) needs confirmation against current Claude Code docs. If the variable isn't reliably exposed, fallback is path resolution from the script's own location.

**`config.json` shape:**

```json
{
  "provider": "github-pages",
  "repo": "<owner>/<repo>",
  "default_folders": {
    "deck": "decks",
    "report": "reports",
    "general": "docs"
  }
}
```

Created during the publisher agent's setup wizard. Read on every subsequent publish to skip the wizard. No `local_path` — the user's repo is managed entirely via `gh api` and is never cloned to disk by the plugin.

## Out of scope for v1

Explicitly deferred to v2+ to keep v1 lean:

- **Auto-maintained index/landing page** in user's repo
- **Netlify and other hosting providers** (adapter seam exists; not implemented)
- **Doc lifecycle ops**: rename, archive (in-place update + delete are in v1; rename = unpublish + republish at new path in v1)
- **Bundled multi-file commits** via the GitHub Trees API (v1 accepts 2 commits per publish/delete: one per file)
- **Multiple ai-docs repos per user** (work + personal accounts)
- **Custom domains** for GitHub Pages
- **PreToolUse telemetry hook** for skill-fire measurement
- **Sandboxing / auto-mode integration**
- **Cross-doc navigation portal** (e.g., docsify on top of the rendered HTML)

## Implementation approach

The implementation phase will use:

- **`skill-creator`** plugin to scaffold each skill, then iterate with its evals to validate trigger accuracy
- **MIT-licensed vendoring** of `WH-2099/mermaid-skill` with `LICENSE` and `NOTICE` files preserved
- **`gh` CLI** as the GitHub client (assumed installed and authenticated)
- **`marp-cli` via `npx`** for deck rendering (no global install required)
- **`pandoc`** for report rendering (assumed installed; documented prerequisite)
- **Bash** for all scripts (POSIX-compatible where possible; `bash` shebangs explicitly)
- **Node 18+** required for `marp-cli` via `npx`

## Open questions for implementation

These don't change the design but will need answers when writing code:

1. Exact `plugin.json` schema fields required by Claude Code's marketplace
2. Exact frontmatter schema for skill files (`user-invocable`, `when_to_use`, `allowed-tools`)
3. Exact frontmatter schema for agent files (`tools`, `model`)
4. Hook JSON schema — confirm the `if` filter syntax for Bash subcommand matching
5. Whether `${CLAUDE_PLUGIN_ROOT}` is the correct env var for plugin-relative script paths
6. How to ship `skill-creator` evals alongside the plugin source for CI

These will be resolved during the implementation plan phase by reading current Claude Code docs and the superpowers/skill-creator plugin sources.
