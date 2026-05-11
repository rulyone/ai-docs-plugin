---
name: publish
description: Use when the user asks to publish, push, deploy, ship, update, or republish an ai-docs document — pushes the paired `.md` + `.html` to the user's configured GitHub Pages repo via gh api. Triggers on publishing verbs ("publish", "push", "deploy", "ship", "make it live") AND on update verbs ("update", "republish", "push the changes") when the target is a doc or `<slug>.{md,html}` pair in CWD. Also handles first-time setup (creating the repo + enabling Pages) when no config exists yet.
---

# publish

Push a `.md` + `.html` pair to the configured GitHub Pages repo. Orchestrator (main thread) owns all user interaction; subagent executes one staged step per dispatch. See `ai-docs:askuser-protocol`.

## When to fire

**Should trigger — publish:** "publish it", "push to GitHub Pages", "deploy this deck", "ship the postmortem", "/ai-docs:publish".

**Should trigger — update:** "update the published version", "republish q2", "push the changes".

**Should NOT trigger:**
- "create a deck about X" → `create` skill
- "delete the deck" / "unpublish q2" → `unpublish` skill
- "summarize this URL" → `read` skill
- "publish my npm package" → unrelated; stop and clarify

## Repo boundary

Publishes ONLY to the configured repo. Project-scope (`<proj>/.ai-docs/config.json`) overrides user-scope (`~/.config/ai-docs/config.json`) when present — walk-up matches the closest `.ai-docs/` marker dir from CWD. Subagent refuses any non-configured repo.

## Orchestration

### Phase A — config state

1. `CONFIG_PATH=$(${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/_config.sh path)`.
2. `test -s "$CONFIG_PATH"` → `present` (continue to Phase C; read config briefly to know `visibility`) or `missing` (Phase B first).

Read-only `_config.sh` commands are auto-allowed.

### Phase B — setup (only when missing)

Runs on main thread (not subagent) — auto-mode classifier accepts writes happening in direct response to in-transcript `AskUserQuestion` answers.

1. `gh auth status`. Unauthenticated → surface "run `gh auth login` and re-trigger publish", STOP.
2. `AskUserQuestion`: "Publish into an existing GitHub repo, or create a new one?" — options `Use existing`, `Create new`.

**Existing:**

3. Pre-resolve `OWNER=$(gh api user --jq .login)` for the default suggestion.
4. `AskUserQuestion`: "Which repo to publish into?" — **options (must provide ≥2):** `Use <OWNER>/ai-docs (Recommended)`, `Different owner/repo`. The auto-added `Other` lets the user type a fully-custom `<owner>/<repo>`. Parse the resulting `<owner>/<repo>` from whichever option/text the user selected.
5. `gh api "repos/<owner>/<repo>" --jq '.full_name'`. Nonzero → "Can't see `<owner>/<repo>` — check name + gh permissions", STOP.
6. `IS_PRIVATE=$(gh api "repos/<owner>/<repo>" --jq '.private')`. `true` → `private`, `false` → `public`.
7. `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/init-existing.sh --owner <owner> --repo <repo> --visibility <vis>`.

**Create:**

3. `AskUserQuestion`: "Repo name?" — **options (must provide ≥2):** `Use default 'ai-docs' (Recommended)`, `Use 'docs'`. Auto-added `Other` lets the user type a fully-custom name.
4. `AskUserQuestion`: "Visibility? Public is free; private requires a paid GitHub plan." — options `Public`, `Private`.
5. `OWNER=$(gh api user --jq .login)`.
6. `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/setup-wizard.sh --owner "$OWNER" --repo "$REPO" --visibility "$VIS"`. Wizard nonzero (paid-plan failure) → surface verbatim, STOP. No auto-retry.

### Phase C — STAGE=propose

```
description: "Propose publish: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: publish
  STAGE: propose
  SRC_FILES: ./<slug>.md, ./<slug>.html
  [DEST_PATH: <user-supplied, WITHOUT extension>]
```

Parse response:
- **`Proposal:`** → extract `visibility`, `dest`, `url`, `collision`, `stale_paths`, `needs_confirm`. Phase D.
- **`## Missing Inputs`** → collect missing values via `AskUserQuestion`, re-dispatch.
- **`Refusal:`** → surface verbatim, STOP. No auto-retry.

### Phase D — confirm gates

Treat `needs_confirm` as a **comma-separated set**. Fire EVERY applicable gate (order doesn't matter); each Yes sets one token in the Phase E dispatch. Skip Phase D only when `needs_confirm: none`.

- `public` in set → `AskUserQuestion`: "Publishing to PUBLIC repo `<repo>`. Doc will be world-readable at `<url>`. Confirm?" — options `Yes, publish public`, `No, cancel`. Yes → `PUBLIC_CONFIRMED=yes`. No → "Publish cancelled.", STOP.
- `overwrite` in set → `AskUserQuestion`: "Found `<collision-paths>`. Overwrite?" — options `Yes, overwrite`, `No, different path`, `Cancel`.
  - Yes → `OVERWRITE_CONFIRMED=yes`.
  - Different path → `AskUserQuestion`: "New path?" — **options (must provide ≥2):** `Use <doc-type>/<today>/<slug> (Recommended new-date subfolder)`, `Use clients/<slug>`. Auto-added `Other` lets the user type a fully-custom path. Update `DEST_PATH`, re-dispatch Phase C.
  - Cancel → "Publish cancelled.", STOP.

### Phase E — STAGE=commit

```
description: "Commit publish: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: publish
  STAGE: commit
  SRC_FILES: ./<slug>.md, ./<slug>.html
  DEST_PATH: <dest, WITHOUT extension>
  [PUBLIC_CONFIRMED: yes]
  [OVERWRITE_CONFIRMED: yes]
```

`Published: <url> ...` → surface verbatim. If Phase C's Proposal reported `stale_paths != none`, append one informational line after the success message:

> Note: legacy copies still served at `<stale-path-1>`, `<stale-path-2>`. Run `/ai-docs:unpublish <slug>` to clean them up.

Done.

`## Missing Inputs` → collect + re-dispatch.
`Refusal:` → surface, STOP.

## Multi-doc batching

When the user picks multiple slugs in one publish run:

1. **Phase C (propose) MAY run in parallel** across slugs — propose is read-only (`_config.sh read` + `find-remote.sh`), no PATCH-ref race.
2. **Phase D (gates) SHOULD combine across slugs when the gate shape is identical** (same `needs_confirm` set + same repo). One AskUserQuestion covers both: e.g. `"Publishing to PUBLIC repo X. iterm2 + claude-overview will be world-readable at <url1>, <url2>. Confirm?"`. Cuts user prompts in half.
3. **Phase E (commit) MUST run sequentially**, one slug fully complete before the next dispatches. Parallel commits race on `PATCH refs/heads/<branch>` and trigger 422 retries (publish.sh's internal retry-once may exhaust in this case). Sequential = deterministic + no retries.
4. Surface each `Published:` line as it returns; append the per-slug `stale_paths` note immediately after that slug's success line.

## Path semantics

`DEST_PATH` is WITHOUT extension. Files = `<DEST_PATH>.md` + `<DEST_PATH>.html`. Example: `DEST_PATH=decks/2026-05-11/iterm2` → `decks/2026-05-11/iterm2.{md,html}`. Do NOT append the slug to a directory-style path.

## Adapter

Defers to `skills/publish/adapters/github-pages.md` for the operation contract (`init`, `publish`, `delete`, `find`, `status`). v1 = GitHub Pages only.

## What this skill must NOT do

- Never run `publish.sh` / `delete.sh` from main — dispatch the subagent.
- Never write to a non-configured repo.
- Never re-dispatch the subagent after a `Refusal:` without surfacing first.
- Never auto-fill `PUBLIC_CONFIRMED` / `OVERWRITE_CONFIRMED` without the user's explicit `Yes`.
