---
name: publish
description: Use when the user asks to publish, push, deploy, ship, update, or republish an ai-docs document — pushes the paired `.md` + `.html` to the user's configured GitHub Pages repo via gh api. Triggers on publishing verbs ("publish", "push", "deploy", "ship", "make it live") AND on update verbs ("update", "republish", "push the changes") when the target is a doc or `<slug>.{md,html}` pair in CWD. Also handles first-time setup (creating the repo + enabling Pages) when no config exists yet.
---

# publish

Push a `.md` + `.html` pair to the configured GitHub Pages repo. Main thread owns the full flow — config detection, doc-type classification, remote search, user confirmation, and the `publish.sh` invocation. No subagent dispatch.

## When to fire

**Should trigger — publish:** "publish it", "push to GitHub Pages", "deploy this deck", "ship the postmortem", "/ai-docs:publish".

**Should trigger — update:** "update the published version", "republish q2", "push the changes".

**Should NOT trigger:**
- "create a deck about X" → `create` skill
- "delete the deck" / "unpublish q2" → `unpublish` skill
- "summarize this URL" → `read` skill
- "publish my npm package" → unrelated; stop and clarify

## Repo boundary

Publishes ONLY to the configured repo. Project-scope (`<proj>/.ai-docs/config.json`) overrides user-scope (`~/.config/ai-docs/config.json`) — walk-up matches closest `.ai-docs/` marker dir from CWD. Refuse any non-configured repo.

## Orchestration (main thread)

### Phase A — config state

1. `CONFIG_PATH=$(${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/_config.sh path)`.
2. `test -s "$CONFIG_PATH"` → `present` (read config: `REPO`, `VISIBILITY`, `default_folders`; continue to Phase C) or `missing` (Phase B first).

Read-only `_config.sh` commands are auto-allowed.

### Phase B — setup (only when missing)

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

### Phase C — discovery + proposal (per slug, main thread)

For each user-named slug. Multi-slug: issue Steps 1 and 4 as parallel Bash tool calls in a single assistant turn (read-only and cheap).

1. **Detect doc-type from CWD files:**
   ```
   if head -n 30 "<slug>.md" | grep -qE '^marp:'; then TYPE=deck
   elif grep -q '<aside id="toc">' "<slug>.html"; then TYPE=report
   else TYPE=general
   fi
   ```

2. **Map to folder:** `FOLDER=$(jq -r ".default_folders.<TYPE> // empty" "$CONFIG_PATH")`. Empty → STOP with "default_folders.<TYPE> missing from config — re-run setup or hand-edit `$CONFIG_PATH`".

3. **Compute DEST_PATH:** `DATE=$(date -u +%Y-%m-%d)`. `DEST_PATH="$FOLDER/$DATE/<slug>"` (no extension). User-supplied `DEST_PATH` overrides.

4. **Find remote hits:** `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/find-remote.sh --repo "$REPO" --slug "<slug>"`. Each line is `path<TAB>sha`.

5. **Classify hits:**
   - **Collision** = path equals `<DEST_PATH>.md` OR `<DEST_PATH>.html` exactly. Will be overwritten.
   - **Stale** = matches slug but not the dest. Stays live until explicitly unpublished.

6. **Compute needs_confirm set:**
   - Add `public` if `VISIBILITY=public`.
   - Add `overwrite` if collision present.
   - May be empty.

### Phase D — confirm gates (combined when shape matches)

Iterate the union of `needs_confirm` sets across all slugs. Combine slugs into one `AskUserQuestion` per gate when their gate shape matches.

- **`public` gate** → one prompt listing every public URL. Build the URL list **via bash** (never enumerate from memory — slips duplicate entries):

  ```bash
  URLS=$(for s in "${SLUGS[@]}"; do
    printf -- '- https://<owner>.github.io/<repo>/%s.html\n' "${DEST_BY_SLUG[$s]}"
  done)
  ```

  `AskUserQuestion` body: `"Publishing to PUBLIC repo \`<repo>\`. N doc(s) will be world-readable at:\n${URLS}\nConfirm?"` — options `Yes, publish all N public`, `No, cancel`. No → "Publish cancelled.", STOP.
- **`overwrite` gate** → one prompt listing every collision: "Found existing remote copies at `<paths>`. Overwrite?" — options `Yes, overwrite all`, `No, different paths`, `Cancel`.
  - Yes → mark every collided slug as overwrite-approved.
  - Different paths → for each collided slug, `AskUserQuestion`: "New path for `<slug>`?" — **options (must provide ≥2):** `Use <TYPE>/<today>/<slug> (Recommended new-date subfolder)`, `Use clients/<slug>`. Auto-added `Other` lets the user type a fully-custom path. Update that slug's `DEST_PATH`, re-run Phase C step 4–6 for it (find-remote may have changed).
  - Cancel → "Publish cancelled.", STOP.

Cancel at any gate skips the entire batch — no partial publish.

### Phase E — commit (single bundled call)

ALL slugs' pairs land in ONE `publish.sh` invocation (atomic + race-free).

```
${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/publish.sh \
  --repo "$REPO" \
  --message "<message>" \
  --pair "<slug1>.md:<DEST_PATH1>.md" --pair "<slug1>.html:<DEST_PATH1>.html" \
  --pair "<slug2>.md:<DEST_PATH2>.md" --pair "<slug2>.html:<DEST_PATH2>.html" \
  ...
```

Commit message format:

- N = 1, new: `Add <slug>`
- N = 1, overwrite: `Update <slug>`
- N > 1, all-new: `Add <N> docs: <slug1>, <slug2>, ...`
- N > 1, all-overwrite: `Update <N> docs: <slug1>, <slug2>, ...`
- N > 1, mixed: `Publish <N> docs: <slug1>, <slug2>, ...`

Truncate slug list at ~5 entries with `+<remaining> more` suffix if message would exceed ~120 chars.

`publish.sh` nonzero → surface stderr verbatim and STOP. No auto-retry.

Surface ONE success block:

```
Published <N> doc(s) to <repo> ([public]|[private]). Pages deploy: 1–3 min for first publish, ~1 min for updates.
- <slug1>: <URL1> ([new]|[updated])
- <slug2>: <URL2> ([new]|[updated])
...
```

For N = 1, collapse to the single-line form: `Published: <URL> ([new]|[updated]) ([public]|[private]). Pages deploy: ...`

If any slug's Phase C found `stale_paths`, append one informational line for that slug right after its bullet:

```
- <slug>: <URL> [new]
  Note: legacy copies still served at <stale-path-1>, <stale-path-2>. Run `/ai-docs:unpublish <slug>` to clean them up.
```

## Multi-doc cardinality

- Phase A: once.
- Phase B: once (if missing config).
- Phase C: parallel-OK across slugs (bash detection + `find-remote.sh` fan out in one turn).
- Phase D: one prompt per gate, combined across slugs when shape matches.
- Phase E: **one bundled `publish.sh`** for the whole batch.

## Path semantics

`DEST_PATH` is WITHOUT extension. Files = `<DEST_PATH>.md` + `<DEST_PATH>.html`. Example: `DEST_PATH=decks/2026-05-11/iterm2` → `decks/2026-05-11/iterm2.{md,html}`. Do NOT append the slug to a directory-style path.

## Adapter

`skills/publish/adapters/github-pages.md` for `init` / `publish` / `delete` / `find` / `status` contract.

## What this skill must NOT do

- Never write to a non-configured repo.
- Never auto-fill confirmation answers — every destructive gate needs an explicit user `Yes`.
- Never split a publish bundle into multiple `publish.sh` calls — bundle every slug's every pair into ONE call (atomicity + race-free).
- Never invoke `delete.sh` — that's `unpublish`'s job.
- Never enumerate URLs from memory inside the confirmation prompt body — build the list with a shell loop and use that exact output.
