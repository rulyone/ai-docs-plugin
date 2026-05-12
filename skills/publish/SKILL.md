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

Publishes ONLY to the configured repo. Project-scope (`<proj>/.ai-docs/config.json`) overrides user-scope (`~/.config/ai-docs/config.json`) when present — walk-up matches the closest `.ai-docs/` marker dir from CWD. The skill refuses any non-configured repo.

## Why no subagent

After the F refactor moved user interaction to main and F1 moved unpublish discovery to main, the publisher subagent's remaining job was three bash calls per dispatch — `_config.sh read`, `find-remote.sh`, `publish.sh`. Every dispatch paid ~16k of subagent-context baseline; for a 9-slug batch that's ~300k tokens of pure overhead. All three scripts are auto-allowed by `auto-allow-plugin-scripts.sh`, and the destructive-confirmation gate already lives in the main-thread `AskUserQuestion` flow. The subagent added cost without protection. The skill body now executes the scripts directly.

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
   The `.md` test matches both `marp: true` and `marp:` followed by an inline value. The `.html` test pins the report adapter's TOC sentinel that pandoc emits.

2. **Map to folder:** `FOLDER=$(jq -r ".default_folders.<TYPE> // empty" "$CONFIG_PATH")`. Empty → STOP with "default_folders.<TYPE> missing from config — re-run setup or hand-edit `$CONFIG_PATH`".

3. **Compute DEST_PATH:** `DATE=$(date -u +%Y-%m-%d)`. `DEST_PATH="$FOLDER/$DATE/<slug>"` (no extension). If the user supplied an explicit `DEST_PATH` (e.g. after an overwrite-resolve), use that instead.

4. **Find remote hits:** `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/find-remote.sh --repo "$REPO" --slug "<slug>"`. Each line is `path<TAB>sha`.

5. **Classify hits:**
   - **Collision** = hits whose path equals `<DEST_PATH>.md` OR `<DEST_PATH>.html` exactly. These are the files `publish.sh` will overwrite.
   - **Stale** = hits matching the slug but NOT equal to `<DEST_PATH>.{md,html}`. Common after the legacy DEST_PATH-as-dir bug, or when republishing to a new date subfolder. These stay live at their old URL until explicitly unpublished.

6. **Compute needs_confirm set** for this slug:
   - Add `public` if `VISIBILITY=public`.
   - Add `overwrite` if collision present.
   - May be empty.

### Phase D — confirm gates (combined when shape matches)

Iterate the union of `needs_confirm` sets across all slugs. Combine slugs into one `AskUserQuestion` per gate when their gate shape matches.

- **`public` gate** → one prompt listing every public URL. Build the URL list **deterministically via bash** before constructing the question — do NOT retype URLs from memory or by enumerating slugs in prose. The LLM-as-orchestrator slips on long enumerations and silently duplicates entries; running a shell loop ensures the prompt body matches the action that follows:

  ```bash
  URLS=$(for s in "${SLUGS[@]}"; do
    printf -- '- https://<owner>.github.io/<repo>/%s.html\n' "${DEST_BY_SLUG[$s]}"
  done)
  ```

  Then the `AskUserQuestion` body is `"Publishing to PUBLIC repo \`<repo>\`. N doc(s) will be world-readable at:\n${URLS}\nConfirm?"` — options `Yes, publish all N public`, `No, cancel`. No → "Publish cancelled.", STOP.
- **`overwrite` gate** → one prompt listing every collision: "Found existing remote copies at `<paths>`. Overwrite?" — options `Yes, overwrite all`, `No, different paths`, `Cancel`.
  - Yes → mark every collided slug as overwrite-approved.
  - Different paths → for each collided slug, `AskUserQuestion`: "New path for `<slug>`?" — **options (must provide ≥2):** `Use <TYPE>/<today>/<slug> (Recommended new-date subfolder)`, `Use clients/<slug>`. Auto-added `Other` lets the user type a fully-custom path. Update that slug's `DEST_PATH`, re-run Phase C step 4–6 for it (find-remote may have changed).
  - Cancel → "Publish cancelled.", STOP.

Cancel at any gate skips the entire batch — no partial publish.

### Phase E — commit (single bundled call)

ALL slugs' pairs land in ONE `publish.sh` invocation. The Trees API accepts an arbitrary number of `--pair` entries; bundling them yields one commit, one Pages build, and one race-free PATCH for the whole batch.

```
${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/publish.sh \
  --repo "$REPO" \
  --message "<message>" \
  --pair "<slug1>.md:<DEST_PATH1>.md" --pair "<slug1>.html:<DEST_PATH1>.html" \
  --pair "<slug2>.md:<DEST_PATH2>.md" --pair "<slug2>.html:<DEST_PATH2>.html" \
  ...
```

Commit message format depends on batch size and verb mix:

- N = 1, all-new: `Add <slug>`
- N = 1, overwrite: `Update <slug>`
- N > 1, all-new: `Add <N> docs: <slug1>, <slug2>, ...`
- N > 1, all-overwrite: `Update <N> docs: <slug1>, <slug2>, ...`
- N > 1, mixed: `Publish <N> docs: <slug1>, <slug2>, ...`

Truncate the slug list at ~5 entries with `+<remaining> more` suffix if the message would exceed ~120 chars.

`publish.sh` nonzero → surface stderr verbatim and STOP. The bundle is atomic: either every pair landed or none did, no partial state to clean up. Don't auto-retry; `publish.sh`'s internal one-shot retry already covers ref-race recovery.

Surface ONE success block for the whole batch:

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

## Multi-doc batching summary

- **Phase A** — once.
- **Phase B** — once (only if missing).
- **Phase C** — parallel-OK; bash detection + `find-remote.sh` calls fan out across slugs in a single assistant turn.
- **Phase D** — combine across slugs when gate shape matches. One prompt per gate, not per slug.
- **Phase E** — **one bundled `publish.sh` call** covering every slug's pairs. Not per-slug, not parallel.

## Path semantics

`DEST_PATH` is WITHOUT extension. Files = `<DEST_PATH>.md` + `<DEST_PATH>.html`. Example: `DEST_PATH=decks/2026-05-11/iterm2` → `decks/2026-05-11/iterm2.{md,html}`. Do NOT append the slug to a directory-style path.

## Adapter

Defers to `skills/publish/adapters/github-pages.md` for the operation contract (`init`, `publish`, `delete`, `find`, `status`). v1 = GitHub Pages only.

## What this skill must NOT do

- Never write to a non-configured repo.
- Never auto-fill confirmation answers — every destructive gate needs an explicit user `Yes`.
- Never split a publish bundle into multiple `publish.sh` calls — bundle every slug's every pair into ONE call (atomicity + race-free).
- Never invoke `delete.sh` — that's `unpublish`'s job.
- Never enumerate URLs from memory inside the confirmation prompt body — build the list with a shell loop and use that exact output.
