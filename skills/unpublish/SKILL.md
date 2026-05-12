---
name: unpublish
description: Use when the user asks to unpublish, delete, remove, take down, retract, withdraw, or depublish an ai-docs document — drops the matching `.md` + `.html` from the user's configured GitHub Pages repo via gh api. Triggers on takedown verbs ("unpublish", "delete", "remove", "take down", "retract") when the target is a slug, doc, or already-published `<slug>` reference. Always asks for explicit confirmation before deleting (Cardinal Rule).
---

# unpublish

Drop a previously published `.md` + `.html` pair from the configured GitHub Pages repo. URL 404s after next Pages build (1–3 min); git history preserves the file.

## When to fire

**Should trigger:**
- "unpublish q2"
- "delete the published deck"
- "remove postmortem from ai-docs"
- "take down the q2 report"
- "retract the deck"
- "/ai-docs:unpublish q2"

**Should NOT trigger:**
- "delete this file" (CWD-local, no slug context) → ambiguous; ask before assuming
- "publish q2" / "republish q2" → `publish` skill
- "summarize this URL" → `read` skill

## Repo boundary

Deletes ONLY from the configured repo (user-scope `~/.config/ai-docs/config.json` OR project-scope `<proj>/.ai-docs/config.json` via walk-up marker). Refuse non-configured repos.

## Cardinal Rule

ALWAYS fire `AskUserQuestion` confirm before `delete.sh`. No "Yes" at Phase B → no commit.

## Orchestration (main thread)

### Phase A — discovery + propose

1. `REPO=$(${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/_config.sh read | jq -r '.repo')`. Empty or nonzero → "Run `/ai-docs:publish` once to set up your repo, then re-try unpublish.", STOP.
2. For each named slug: `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/find-remote.sh --repo "$REPO" --slug "<slug>"`. Multi-slug: parallel Bash tool calls in one turn.
3. Classify each slug's `path<TAB>sha` lines:
   - **0 hits** → `not-published`; surface "no published doc matching `<slug>`" and skip. NEVER infer an alternative slug, NEVER reinterpret the request as a creation/edit task.
   - **1–2 hits, all basenames exactly `<slug>.md` and/or `<slug>.html` in a single dir** → `clear`; record paths.
   - **Anything else** (3+ hits, multi-dir hits, OR basenames don't exactly match `<slug>.{md,html}` e.g. `<slug>-foo.md` returned) → `ambiguous`; group by dirname into path-pair candidates and require `AskUserQuestion` at step 4. NEVER silently proceed.
4. For each `ambiguous` slug, fire `AskUserQuestion`: "`<slug>` has N published locations. Which to delete?" — **options (≥2):** one per candidate path-pair (label = dirname), plus `Both` (if 2 candidates) or `All` (if 3+). Record selection.
5. Emit Phase A summary:

```
Propose:
- not published (skip): <slug>, <slug>...
- clear: <slug> (<paths>), <slug> (<paths>)...
- ambiguous → resolved: <slug> (<paths>)
```

### Phase B — confirm (always, single batched question)

`AskUserQuestion`: "Delete N docs from `<repo>`? URL will 404 in 1–3 min after the next Pages build. Git history preserves the files. Docs: `<slug-list>`." — options `Yes, delete all N`, `Cancel`.

- Yes → continue to Phase C.
- Cancel → surface "Unpublish cancelled." and STOP.

### Phase C — commit (single bundled call)

ALL slugs' paths land in ONE `delete.sh` invocation (atomic + race-free).

```
${CLAUDE_PLUGIN_ROOT}/skills/unpublish/scripts/delete.sh \
  --repo "$REPO" \
  --message "Delete <N> docs: <slug1>, <slug2>, ..." \
  --target "<slug1-path1>" --target "<slug1-path2>" \
  --target "<slug2-path1>" --target "<slug2-path2>" \
  ...
```

Commit message: `Delete <slug>` (N=1) or `Delete <N> docs: <slugs>` (N>1). Truncate slug list at ~5 entries with `+<remaining> more` suffix if message exceeds ~120 chars.

`delete.sh` nonzero → surface stderr verbatim and STOP. No auto-retry.

Surface ONE success block:

```
Unpublished <N> docs from <repo>:
- <slug1>: <slug1-paths>
- <slug2>: <slug2-paths>
...
URLs 404 in 1–3 min after next Pages build.
```

For N = 1, collapse to the single-line form: `Unpublished: <paths>. URL 404 in 1–3 min after next Pages build.`

### Phase D — CWD cleanup (post-delete)

`AskUserQuestion`: "Also remove local copies from CWD? Affects <N> slugs (<2N> files): `<slug-list>`." — options `Remove all`, `Keep all`. Default `Keep all`.

- Remove all → `rm` the `.md`/`.html` pair for each unpublished slug (only if files exist). Surface `Local copies removed: <slug-list>.`.
- Keep all → surface `Local copies preserved.`.

Slugs marked `not-published` in Phase A are NEVER cleanup candidates (locals may still be drafts).

## Multi-doc cardinality

- Phase A discovery: parallel `find-remote.sh` calls in one turn.
- Phase A ambiguity prompts: one `AskUserQuestion` per ambiguous slug (each has different options).
- Phase B confirm: single batched `AskUserQuestion`.
- Phase C commit: **one bundled `delete.sh`**.
- Phase D cleanup: single batched `AskUserQuestion`.

## What this skill must NOT do

- Never delete from a repo other than the configured one.
- Never proceed past Phase B without an explicit user "Yes".
- Never split paths across multiple `delete.sh` calls — bundle every slug's every path into ONE call (atomicity + race-free).
- Never `rm` local CWD files unless the user opted in at Phase D.
- Never dispatch a subagent (no `Task` tool). Unpublish is main-thread only.
- Never invoke the `create` skill or `ai-docs-builder` agent. If no published doc matches the slug, STOP and surface `not-published`. The user said "unpublish" — do not reinterpret that as a creation, edit, or any other operation.
