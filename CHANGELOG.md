# Changelog

All notable changes to this plugin will be documented in this file.

## [Unreleased]

### Changed — publish

- **Private GitHub Pages now supported.** The setup wizard prompts public (default) or private during create-path setup; the agent detects visibility for existing-repo paths via `gh api repos/X --jq .private`. Chosen value persists into `config.json` under a new `visibility` field. Configs predating this field are treated as `public` and silently rewritten on first read.
- **Friendly fail message** when a free-plan user picks private: `setup-wizard.sh` catches the Pages-enable failure and surfaces the paid-plan requirement (Pro / Team / Enterprise) plus the three recovery options (upgrade, re-run public, delete repo manually), instead of dumping the raw `gh api` error. Wizard exits nonzero; agent surfaces verbatim and stops — no auto-retry as public.
- **Mandatory public-publish warning.** Every publish to a `visibility: "public"` repo now requires an explicit `yes` confirmation immediately before the `publish.sh` call. Private repos skip the prompt entirely. The success-line contract gains a visibility tag as a final visual reminder: `Published: <url> ([new]|[updated]) ([public]|[private]). ...`.

### Changed — create

- The `create` skill is now **hosting-neutral**: dropped the static-hosting-only "no secrets" rule (redundant with the static-output section + over-restrictive for users who keep docs in private repos or never publish at all). Visibility concerns now route to the `publish` skill; when the user mentions sensitive content during drafting, the agent asks about publishing intent rather than refusing outright. The section formerly titled "Static-hosting constraints" is now "Static-output constraints" (covers runtime / server limits, which hold regardless of visibility).

### Added — testing

- 3 new bats cases in `tests/skills/publish/setup-wizard.bats`:
  - persists `visibility: "public"` in config
  - persists `visibility: "private"` in config
  - private + Pages-enable failure surfaces paid-plan message and does NOT persist config on failure
- Full bats run: 150/150 pass.

## [0.1.0] — 2026-05-10

Initial release. v0.1.0 ships four user-facing skills, one vendored skill, three subagents, four hooks, and a hermetic test suite covering every shell script + structural integrity drift checks.

### Added — skills

- **`create`** — author MARP decks, pandoc reports, or general HTML in the user's CWD. Produces a paired `<slug>.md` (AI-friendly source) + `<slug>.html` (rendered) cross-referenced via `<link rel="alternate" type="text/markdown">`. Mermaid diagrams pre-rendered to inline SVG via `mmdc`. Single skill handles both creation and iteration on existing docs.
- **`read`** — extracts the AI-friendly `.md` source from an ai-docs URL via the `<link rel="alternate">` declaration, with a documented fallback recipe (HTML→`.md` URL convention, then HTML stripping) when the link is absent. Includes a browse mode for listing the `.md` files in a remote ai-docs repo.
- **`publish`** — first-time setup wizard creates the user's GitHub Pages repo and persists scope-detected config; subsequent publishes use a single atomic commit via the GitHub Git Trees API (no local clone, no per-file commits). `find-remote.sh` searches the user's repo for the slug to drive in-place updates.
- **`unpublish`** — atomic delete via the same Trees API path. Mandatory destructive-action confirmation with a live-URL preview before the request is sent.
- **`mermaid`** — vendored from [WH-2099/mermaid-skill](https://github.com/WH-2099/mermaid-skill) under MIT (see [skills/mermaid/NOTICE](skills/mermaid/NOTICE)).

### Added — agents

- **`ai-docs-builder`** (used by `create`) — dual-mode (creation + iteration). Runs the build pipeline (`validate-mermaid.sh` + `build-marp.sh` / `build-pandoc.sh`) inside the subagent context to keep rendered HTML out of the main conversation.
- **`ai-docs-publisher`** (used by `publish` and `unpublish`) — multiplexed publish/delete modes. Always runs `_config.sh read` and `find-remote.sh` first to know whether the slug already exists; mandatory confirmation before destructive actions.
- **`ai-docs-reader`** (used by `read`) — doc mode (single URL) and browse mode (repo URL).

### Added — hooks

- **`auto-allow-plugin-reads.sh`** (PreToolUse Read) — auto-approves Read tool calls whose target is inside `${CLAUDE_PLUGIN_ROOT}`, so users aren't prompted for every recipe / template lookup the plugin's agents do.
- **`auto-allow-plugin-scripts.sh`** (PreToolUse Bash) — auto-approves direct invocations of plugin-internal scripts; carves out `publish.sh` / `delete.sh` / `setup-wizard.sh` to emit enriched `permissionDecision: "ask"` previews of the proposed action (live URL, full path, repo + visibility) plus an override hint. Defense-in-depth metacharacter filter and canonical path resolution prevent shell-chain and traversal escapes.
- **`build-error-context.sh`** (PostToolUse Bash) — detects `marp` / `pandoc` / `gh` failures (missing binary or gh-not-authenticated) and injects the exact install/auth command as `additionalContext` for the next agent turn. Triggers structurally on `tool_response.is_error`; identifies the wrapped binary from the command's first-token basename (locale-independent), with an English-keyword output fallback for older envelopes.
- **`no-subagent-redispatch.sh`** (PreToolUse Task) — structural deny on subagent re-dispatch when a prior subagent paused mid-job. Closes the orchestrator pause-contract gap where the main agent could synthesize answers to a paused subagent's confirmation prompts.

### Added — testing

- 147 bats cases covering every shell script in `hooks/` and `skills/*/scripts/`.
- `tests/integrity.bats` static drift checks: plugin manifest validity, agent name → frontmatter consistency, SKILL.md `subagent_type` plugin-qualification + agent existence, agent-referenced script paths exist, recipe-contract assertions.
- TypeScript SDK evals in `tests/eval/` (vitest + `@anthropic-ai/claude-agent-sdk`):
  - `create-builder.spec.ts` — happy paths + regression cases for the builder agent.
  - `publisher.spec.ts` — publish + delete modes + destructive-confirmation pause coverage with hermetic gh stubbing.
  - `orchestrator.spec.ts` — orchestrator-side pause-contract enforcement.

### Security

- `find-remote.sh` passes `--slug` via `jq --arg` (not string interpolation), so slugs containing `"` or `\` cannot inject jq filter syntax.
- `auto-allow-plugin-scripts.sh` rejects any command containing shell metacharacters (`;`, `&&`, `||`, `|`, `&`, `>`, `<`, `` ` ``, `$(`, newlines, tabs) before auto-approval; canonicalizes both `${CLAUDE_PLUGIN_ROOT}` and the script path before prefix-matching to defeat `..` and symlink escapes.
- `setup-wizard.sh` is idempotent on Pages-already-enabled (HTTP 409) and validates `--visibility` strictly.
- Atomic publish/unpublish flows retry the `PATCH /git/refs` request once on race, validate `git/trees` responses, and gracefully handle empty repositories.
- Repository scrubbed for personal identifiers; gitleaks scan clean across all commits and working tree.

### Documentation

- Top-level `README.md` and this `CHANGELOG.md`.
- Design spec: [`docs/superpowers/specs/2026-05-03-ai-docs-creator-design.md`](docs/superpowers/specs/2026-05-03-ai-docs-creator-design.md).
- Implementation plan: [`docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md`](docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md).
- GitHub Pages adapter contract: [`skills/publish/adapters/github-pages.md`](skills/publish/adapters/github-pages.md).
- Manual smoke checklist for `publish`: [`tests/skills/publish/manual-smoke.md`](tests/skills/publish/manual-smoke.md).
- Per-skill regression cases: [`skills/create/evals/regression-cases.md`](skills/create/evals/regression-cases.md), [`skills/publish/evals/regression-cases.md`](skills/publish/evals/regression-cases.md).

### Deferred to follow-ups

- **F1** — `claude -p` activation/orchestrator eval harness for cross-plugin skill-trigger correctness (the SDK evals can't observe skill activation in the main thread). Plan reference: section "F1".
- **F2** — Auto-build PostToolUse hook on `.md` Edits to ai-docs files via an `ai-docs:` frontmatter marker. Replaces the originally-planned validate-doc.sh / Hook C, which was cut from this release because its path-heuristic compliance checks overlap with F2's deterministic marker-driven approach. Plan reference: section "F2".
