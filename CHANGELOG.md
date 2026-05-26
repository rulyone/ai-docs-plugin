# Changelog

All notable changes to this plugin will be documented in this file.

## [Unreleased]

## [0.2.0] — 2026-05-25

### Added — `theme` skill: 10 visual themes with marker-driven persistence

- **New sibling skill `ai-docs:theme`** applies, swaps, or strips a visual theme on a built `.html` via post-build CSS injection. Themes live in `skills/theme/themes/<slug>.{md,css}` (10 ship by default: `arctic-frost`, `botanical-garden`, `desert-rose`, `forest-canopy`, `golden-hour`, `midnight-galaxy`, `modern-minimalist`, `ocean-depths`, `sunset-boulevard`, `tech-innovation`).
- **`apply-theme.sh`** resolves `var(--theme-*)` tokens to literal hex (sidesteps SVG `<foreignObject>` var() resolution gaps), concatenates the per-theme `.css` with the shared `mermaid-overrides.css.tpl`, and injects a `<style data-ai-docs-theme="<slug>">` block plus a `<!-- ai-docs-theme: <slug> -->` marker immediately before `</head>`. Idempotent (re-apply same theme = one marker + one block), swap-safe (different theme cleanly replaces), `--strip` removes both. Refuses to act on `.html` without a `</head>` tag. `.md` source is never touched.
- **`get-theme.sh`** scrapes the marker so the builder agent re-applies the active theme on iteration without re-asking the user (`agents/ai-docs-builder.md` Step 6.5 already wired by `d41389a`).
- **`list-themes.sh`** emits a markdown table of every theme with palette swatches, used by the `create` skill's theme picker and surfaced verbatim on "what themes are available?".
- **Shared `mermaid-overrides.css.tpl`** targets `section svg#my-svg` (Marp decks) AND `body svg#my-svg` (reports + general HTML) so every doc-type recolors mermaid diagrams under the active theme. Covers flowcharts, sequence diagrams, mindmaps/timelines, sankey, quadrant, gantt — every mmdc-emitted selector category got a per-theme palette mapping.
- **47 new tests** pin the contract: 28 bats in `tests/skills/theme/` (apply, get, list, integration), 4 integrity assertions (`.md`/`.css` pair coupling, required tokens per theme, SKILL description enumerates every slug, override template targets load-bearing selectors), 1 auto-allow hook test (theme scripts pass the path-based gate).

### Added — mermaid pre-render across all three doc types

- **`render-mermaid-inline.sh` gains `--profile {deck|report|general}` flag.** Default `deck` keeps the 1100×480 px caps that fit a Marp slide; `report` and `general` emit `max-width:100%; height:auto` so the SVG flows with the surrounding container instead of being clipped to slide dimensions.
- **`build-pandoc.sh` now pre-renders mermaid blocks before pandoc.** Same shim pattern as `build-marp.sh`: if the source contains ```` ```mermaid ```` fences, run the preprocessor on a temp `.md` first, then feed the rewritten file to pandoc. Without this, pandoc emitted `<pre class="mermaid"><code>…</code></pre>` and the user saw the diagram source as raw text instead of a rendered diagram.
- **`build-marp.sh` passes `--profile deck` explicitly.** No behavior change today — `deck` is the script's default — but pinning the flag at the call site documents intent and guards against a future default-flip silently breaking deck rendering.
- **`agents/ai-docs-builder.md` Step 6 Phase B' (general DOC_TYPE)** runs the preprocessor on the authored `.md` to a temp path and splices the resulting `<div><svg id="my-svg">…</svg></div>` blocks into the hand-written `.html` body. The `.md` companion stays fenced so AI consumers still get the diagram source.
- **Recipes (`pandoc-reports.md`, `general-html.md`)** now document the build-time render path explicitly — previously authors wrote a mermaid block expecting it to "just work" and got raw text instead.
- **4 new integrity tests** catch silent drift in any of the three doc-type paths.
- **BSD `mktemp` X-block-mid-template bug** also fixed under this batch — macOS `mktemp` only substitutes when the X-block is at the end of the template, so `prefix.XXXXXX.md` returned the literal name and silently collided on re-invocation. Create with X's at the end, then rename to add the `.md` suffix.

### Changed — `create` skill picks theme via `AskUserQuestion` before builder dispatch

- **New theme picker block in `skills/create/SKILL.md`** fires before dispatching `ai-docs-builder` on creation (not on iteration — the builder scrapes the active theme from the existing `.html` marker and reuses it). Skipped also when BRIEF already names a theme slug.
- Picker surfaces 4 options: `None — un-themed`, `Modern Minimalist`, `Forest Canopy`, `Midnight Galaxy`. The remaining 7 themes are reachable via "Other" input; unknown "Other" input → re-prompt with the slug list or run `list-themes.sh` and ask again, never silently fall back.
- Resolved choice flows into BRIEF as `THEME: <slug-or-none>`, which the builder's Step 6.5 applies via `apply-theme.sh` after the `.html` is built.
- Each recipe (`general-html.md`, `marp-decks.md`, `pandoc-reports.md`) gains a Theming section explaining what themes affect for that doc-type and warning against hand-writing theme CSS into the `.md` (e.g. via Marp `style:` frontmatter) — themes live in `.html` only.

### Fixed — `publish.sh` no longer dies on large source files with "Argument list too long"

- `jq --arg c "$B64"` passed the base64-encoded blob through argv. On macOS `ARG_MAX` is ~1MB for argv+env combined, so a ~789K source file (which inflates to ~1.05MB once base64-encoded) overflowed and the publish loop died with "Argument list too long" on the first oversized file in the batch.
- Switched to `jq --rawfile c <tempfile>`, which reads the blob from disk — no argv pressure regardless of blob size. The tempfile is allocated up front with `mktemp` and cleaned via the `EXIT` trap so a mid-loop failure still tidies up.

### Added — destructive-script confirmation gate at hook level (defense in depth)

- **`auto-allow-plugin-scripts.sh` now gates `publish.sh` / `delete.sh` on an in-transcript affirmative AskUserQuestion answer.** A live manual test caught the main-thread orchestrator skipping `publish/SKILL.md` Phase D under an "auto / no stop" session directive — the prose-only contract was bypassable. Auto-mode Claude Code installs catch this at the auto-mode classifier layer (the trace's `Denied by auto mode classifier` is what saved us); default-mode installs don't, leaving the bypass exploitable.
- The hook reads the transcript via `transcript_path`, walks the most recent user-message events backward, and looks for a `tool_result` whose content matches the AskUserQuestion answer shape (`· <question> → <affirmative-option>` where the option starts with Yes / Confirm / Approve / Publish / Delete / Overwrite / OK / Proceed). If found within the current turn (no plain user-typed text since): auto-allows. If absent or stale (turn boundary crossed): emits `permissionDecision: "ask"` so Claude Code's permission UI surfaces the bypass.
- Non-destructive plugin-internal scripts (`build-marp.sh`, `find-remote.sh`, `status.sh`, `setup-wizard.sh`, etc.) still auto-allow uniformly — no change for the read-only / build flows.
- Bats: 6 new test cases pin the gate behavior: missing transcript → ask; affirmative TR (Yes) → allow; non-affirmative (Cancel) → ask; turn-boundary-crossed (UT after TR) → ask; Overwrite variant → allow; delete.sh same patterns. 173/173 pass.
- This reinstates a hook-level safety the F refactor removed when the skill body owned the gate alone. Threading the needle on double-prompt: the hook only asks when the orchestrator skipped its own ceremony, so well-behaved runs surface ONE confirm (Phase D) — not two.

### Changed — publish commits bundled into a single `publish.sh` call

- **Phase E now invokes `publish.sh` ONCE for the whole batch.** Every slug's both `--pair`s land in one call → one Trees API commit → one Pages build → one race-free PATCH for the whole batch. Symmetric to the unpublish change. A 9-doc publish drops from 9 sequential commits (9 × ~5 API calls = 45) to 1 commit (18 blob POSTs + 1 tree + 1 commit + 1 PATCH = 21 API calls), and the orchestrator waits on one HTTP round-trip set instead of nine.
- Commit message format: `Add <slug>` (N=1 new), `Update <slug>` (N=1 overwrite), `Add <N> docs: <slugs>` (N>1 all-new), `Update <N> docs: <slugs>` (N>1 all-overwrite), `Publish <N> docs: <slugs>` (N>1 mixed). Truncated to ~120 chars with `+<remaining> more` suffix.
- Success surfacing collapses to ONE block listing every slug + URL + `[new]/[updated]` tag. Per-slug `stale_paths` notes still attach to their own bullet.
- Trade-off: per-slug commit granularity in git history is gone. Each batch is one commit. Revert granularity is per-batch; users can still unpublish individual slugs via `/ai-docs:unpublish <slug>` if they want surgical removal after the fact. Atomicity is the win — partial publish state can't happen.

### Fixed — `publish` confirm prompt no longer hallucinates duplicate URLs

- Live trace caught the orchestrator constructing a 12-URL confirmation prompt for a 9-slug batch — three URLs duplicated. The actual `publish.sh` calls were correct (9 unique commits); only the prompt body was wrong. Root cause: LLM enumerated URLs in prose by retyping from short-term memory.
- `publish/SKILL.md` Phase D now explicitly instructs the orchestrator to BUILD the URL list via a deterministic shell loop (`for s in ${SLUGS[@]}; do printf -- '- ...\n'; done`) and use that exact output as the `AskUserQuestion` body. Added to the "must NOT do" list: never enumerate URLs from memory inside the confirm prompt. Soft mitigation (skill prose isn't enforceable code), but moves the load-bearing data construction from prose-generation into deterministic bash.

### Changed — unpublish commits bundled into a single `delete.sh` call

- **Phase C now invokes `delete.sh` ONCE for the whole batch.** Every slug's every path lands in one `--target`-rich call → one Trees API commit → one Pages build → one 404 window. Previous design dispatched `delete.sh` per slug (sequential to avoid the PATCH-ref race); bundling sidesteps the race entirely (single PATCH) AND eliminates per-call overhead. For a 9-slug batch: 9 commits → 1 commit, plus the orchestrator now waits for one HTTP round-trip set instead of nine.
- Commit message format: `Delete <slug>` (N=1) or `Delete <N> docs: <slug1>, <slug2>, ...` (N>1), truncated to ~120 chars with `+<remaining> more` if longer.
- Success line collapses to ONE message for the batch listing every slug + its paths, instead of N per-slug `Unpublished:` lines.
- Atomic: either every path is deleted or none is. `delete.sh`'s internal fast-forward retry still covers the natural race against an unrelated push between our GET and PATCH; nothing about the bundling weakens that.

### Fixed — `find-remote.sh` no longer false-matches prefix-sibling slugs

- **`<slug>-` arm dropped** from the basename matcher. The script now matches only basenames that start with `<slug>.` (canonical pair). The earlier `<slug>-` arm was a never-used aspirational sibling-discovery feature (q2-followup, q2-summary) that created a real false-positive for prefix-overlapping slugs: searching for slug `architecture-of-a-day` returned 4 hits because `architecture-of-a-day-minimal.{md,html}` ALSO started with `architecture-of-a-day-`, tripping the unpublish skill's "3+ hits → ambiguous → AskUserQuestion" classifier even though each slug owned its exact pair and there was no real ambiguity. Surfaced live in a 9-slug unpublish manual test where the orchestrator overrode the contract by reasoning about prefix overlap (worked here but unsafe for less obvious overlaps). Reintroduce the arm only behind an explicit `--include-siblings` flag if a real sibling-discovery use case lands.
- Regression test added: `tests/skills/publish/find-remote.bats` now pins that `--slug q2` does NOT match `q2-followup.{md,html}`.

### Removed — `ai-docs-publisher` subagent (full main-thread orchestration)

- **Subagent eliminated for publish + unpublish.** After the F refactor moved user interaction to main and F1 moved unpublish discovery to main, the publisher subagent's remaining job per dispatch was three bash calls — all auto-allowed by `auto-allow-plugin-scripts.sh`. Every dispatch paid ~16k of subagent-context baseline; a 9-doc publish batch was costing ~300k of pure overhead before any useful work landed. The destructive-confirmation gates (`PUBLIC_CONFIRMED` / `OVERWRITE_CONFIRMED` / `SLUG_CONFIRMED`) already lived in the main-thread `AskUserQuestion` flow; the subagent re-validating tokens that main itself set was a tautology, not defense-in-depth. The skill bodies now execute `_config.sh`, `find-remote.sh`, `publish.sh`, and `delete.sh` directly. Estimated 9-doc publish batch cost: ~300k → ~15-20k (~95% reduction); 9-slug unpublish batch: ~110k → ~5-10k. No UX change.
- **Files deleted:** `agents/ai-docs-publisher.md`, `tests/eval/publisher.spec.ts` (P1-P3 covered the now-removed STAGE-contract gates), `tests/eval/orchestrator.spec.ts` (covered the orchestrator pause-contract specifically against the publisher subagent — moot now that no subagent owns destructive gates).
- **`skills/publish/SKILL.md` rewritten end-to-end.** Phase A reads config; Phase B runs setup wizard (unchanged); Phase C runs doc-type detection + `find-remote.sh` directly in main (multi-doc fans out as parallel Bash calls in one assistant turn); Phase D batches confirmation gates by shape; Phase E runs `publish.sh` per slug sequentially. Sequential commits remain mandatory — `PATCH refs/heads/<branch>` race is unchanged.
- **`skills/unpublish/SKILL.md` Phase C rewritten** to invoke `delete.sh` directly. Phase A (discovery in main, from F1) and Phase B (mandatory confirmation, from F refactor) unchanged.
- **`hooks/no-subagent-redispatch.sh`** comment updated — hook still applies to `ai-docs-builder` (the only remaining subagent), still defends against the same forging pattern, just with the publisher cited as historical context rather than active scope.
- **`tests/integrity.bats`** publisher-prompt assertions retargeted to the SKILL.md bodies: `delete.sh --target` (unpublish skill), `publish.sh --pair` (publish skill), main-thread contract tokens (`main thread`, `needs_confirm`, `stale_paths`, `sequential`, `find-remote.sh`) all pinned. Added negative assertion: publish/SKILL.md must NOT dispatch a `subagent_type: ai-docs:ai-docs-publisher`, so a careless refactor can't silently reintroduce the cost.

### Changed — unpublish discovery moved to main thread (token reduction)

- **`STAGE=propose` removed for `MODE=delete`.** Unpublish discovery is two read-only commands (`_config.sh read` + `find-remote.sh`); both are auto-allowed and trivially parseable. The previous design dispatched the publisher subagent per slug just to run them, paying ~16k tokens per dispatch in subagent system-prompt baseline. Moving discovery to the skill main thread cuts ~144k tokens off a 9-slug batch with no UX change.
- **`unpublish/SKILL.md` Phase A** now: read REPO from config, run `find-remote.sh --slug` for every named slug in parallel (one assistant turn, multiple Bash calls), classify locally as `not-published` / `clear` / `ambiguous`, fire per-slug `AskUserQuestion` only for the ambiguous ones, emit a Phase A summary in main. The publisher subagent is no longer involved in delete-mode propose.
- **`ai-docs-publisher.md`** — section `B2. STAGE=propose, MODE=delete` removed. `C2. STAGE=commit, MODE=delete` now requires a `PATHS` field (comma-separated paths supplied by the orchestrator). Subagent no longer re-runs `find-remote.sh` at commit time — trust the orchestrator's freshly-fetched paths; `delete.sh` is idempotent for already-gone paths via `sha:null`, and the Trees API's internal retry handles fast-forward races.
- **`unpublish/SKILL.md` Phase C — sequential commits mandated.** Mirrors the same constraint `publish/SKILL.md` already has. Parallel commit dispatches were racing on `PATCH refs/heads/<branch>` and producing spurious 422s; the subagent's recovery prose then doubled the dispatch cost diagnosing a non-bug. Phase C is now explicitly sequential — one commit at a time, await each before the next.
- **Eval test `P4` dropped** (`tests/eval/publisher.spec.ts`). P4 covered the now-removed `STAGE=propose MODE=delete` path. P3 still covers the `SLUG_CONFIRMED` gate; the new `PATHS` gate is enforced by the same Refusal pathway and isn't separately evaluated yet — the discovery half of the contract is now entirely main-thread responsibility and would belong to a `tests/eval/orchestrator.spec.ts` case if added.

### Removed — destructive-script "ask" carve-out in auto-allow-plugin-scripts hook

- The `auto-allow-plugin-scripts.sh` PreToolUse hook used to emit `permissionDecision: "ask"` with an enriched `permissionDecisionReason` (live URL preview, repo + visibility, "DENY to change destination" hint) for `publish.sh` / `delete.sh` / `setup-wizard.sh`. With the F refactor, the skill orchestrator now owns user confirmation: `publish/SKILL.md` Phase B/D and `unpublish/SKILL.md` Phase B collect the user's explicit `Yes` via `AskUserQuestion` in the main thread BEFORE the subagent dispatches the destructive script. The hook-level "ask" became a redundant second prompt covering the same gate. These three scripts now auto-allow uniformly like every other plugin-internal script.
- Hook simplified: ~100 LOC of args-parsing + preview-text construction removed. Behavior contract for non-carve-out paths unchanged.
- Bats: 5 carve-out test cases replaced with 3 auto-allow assertions for the same scripts; the "malformed args fall through" case was carve-out-specific and removed.

### Changed — publish multi-doc + opener contract

- **Multi-doc batching documented.** Phase C (propose) MAY run in parallel; Phase D (gates) SHOULD combine across slugs when the `needs_confirm` shape is identical; Phase E (commit) MUST run sequentially. Sequential commits eliminate the PATCH-ref race that triggered 422 retries in the parallel-commit trace.
- **Strict success opener.** Publisher subagent's commit success message MUST start with `Published: ...` (or `Unpublished: ...`) — no preamble, no analysis paragraph before the opener. Additional context (retry notes, SHA detail) may follow on subsequent lines.

### Changed — publish Proposal contract (post-F refinements)

- **`needs_confirm` is now a comma-separated set, not exclusive.** When a publish is both public-visibility AND collides with an existing remote path, the propose stage emits `needs_confirm: public,overwrite`. Phase D of the orchestrator iterates the set and fires both gates (vs the previous design where the subagent improvised an "and also overwrite" note that main had to parse). Subset values: any of `public`, `overwrite` (or `slug` for delete mode), or `none`.
- **`stale_paths` field added to publish-mode Proposal.** find-remote.sh hits that match the slug but NOT the proposed dest path (typical post-DEST_PATH-bug legacy nested copies, or republishes to a new date subfolder) now surface as `stale_paths: <paths>`. The orchestrator appends an informational `Note: legacy copies still served at ...` line to the success output. Never auto-deleted — user runs `/ai-docs:unpublish <slug>` to clean up.
- **Collision semantics tightened.** `collision` now only lists paths exactly matching `<DEST_PATH>.md` or `<DEST_PATH>.html`. find-remote hits that match the slug but not the dest are routed to `stale_paths` instead. Previous behavior conflated the two and made the orchestrator improvise.

### Changed — publish orchestration

- **Main thread now owns ALL user interaction.** Setup questions, public-publish confirmation, overwrite confirmation, and delete confirmation all live in the skill main thread (via `AskUserQuestion`), not the subagent. The publisher subagent moved to a stateless, staged contract: `STAGE=propose` (read config, compute path, find collisions, return a `Proposal:` block) and `STAGE=commit` (validate confirmation tokens, run `publish.sh` / `delete.sh`).
- **Dispatches capped at 2 per cold-start, 1 for warm + private + no-collision** publish. Prior architecture would re-dispatch the subagent for every wizard question (3–6 dispatches in the common case), losing state between rounds. The new contract sends complete state on every dispatch.
- **Confirmation gates are explicit tokens.** `PUBLIC_CONFIRMED=yes`, `OVERWRITE_CONFIRMED=yes`, and `SLUG_CONFIRMED=yes` are required for the relevant `STAGE=commit` paths. The subagent refuses commits when a required token is missing — no fallback path can bypass the gate.
- **Config writes happen on the main thread, not in the subagent.** Setup wizard (`setup-wizard.sh`) and existing-repo path (`init-existing.sh`) are invoked from Phase B of the publish SKILL.md. This sidesteps the auto-mode classifier denial that hit the subagent-owned config write — the classifier is friendlier to writes made in direct response to an in-transcript `AskUserQuestion` answer than to writes made inside a subagent's relayed-authorization context.
- **New `skills/publish/scripts/init-existing.sh` helper.** Deterministic JSON write for the existing-repo path. Replaces the inline-heredoc pattern that was the root cause of the 0-byte-config bug under parallel-dispatch race conditions.
- **`DEST_PATH` semantics tightened.** Now strictly "path without extension"; files land at `<DEST_PATH>.md` + `<DEST_PATH>.html`. Old prompt accidentally treated the value as a directory in some paths, producing nested `iterm2/iterm2.html` URLs.

### Changed — unpublish

- Same staged contract as publish (`STAGE=propose | commit`, `SLUG_CONFIRMED=yes`). Mandatory destructive-confirmation prompt and CWD-removal opt-in moved to the main thread.

### Added — askuser-protocol

- New non-user-invocable skill `skills/askuser-protocol/SKILL.md` defines the canonical orchestrator/subagent boundary: subagents must not invoke `AskUserQuestion`, must not emit prose questions, and must return a structured **Blocker Report** when they discover missing input that wasn't supplied in the dispatch prompt. Every subagent preloads this skill via the `skills:` frontmatter field. Single source of truth; no per-agent duplication.
- Pattern informed by [MoAI-ADK](https://github.com/modu-ai/moai-adk) (Apache 2.0). Rule paraphrased for our setup; no verbatim text or code reuse. Their `.claude/rules/moai/core/askuser-protocol.md` is the upstream original.

### Added — configuration

- **Per-project repo overrides.** `_config.sh resolve_path` now walks CWD ancestors looking for an `.ai-docs/` marker directory before falling back to the install-scope-derived path. User-scope users (most installs) can now publish project A to `repo-a` and project B to `repo-b` without re-running global setup or hand-editing JSON. Workflow: `mkdir <proj>/.ai-docs` from a project root, then run publish — the wizard re-runs (no config at the marker yet) and saves to `<proj>/.ai-docs/config.json` (auto-gitignored). Future publishes from anywhere inside that project read the project-scope config; other projects keep using the user-scope default. Backward compatible.
- Setup wizard prints a tip line after user-scope setup explaining the per-project override path. Suppressed when the wizard already wrote project-scope.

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
