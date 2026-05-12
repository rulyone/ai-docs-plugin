---
name: unpublish
description: Use when the user asks to unpublish, delete, remove, take down, retract, withdraw, or depublish an ai-docs document — drops the matching `.md` + `.html` from the user's configured GitHub Pages repo via gh api. Triggers on takedown verbs ("unpublish", "delete", "remove", "take down", "retract") when the target is a slug, doc, or already-published `<slug>` reference. Always asks for explicit confirmation before deleting (Cardinal Rule).
---

# unpublish

Drop a previously published `.md` + `.html` pair from the user's configured GitHub Pages repo. URL 404s after the next Pages build (1–3 min); git history preserves the file (recoverable via `git log`). Main thread owns the full flow — discovery, classification, mandatory confirmation, and the `delete.sh` invocation. No subagent dispatch.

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

Deletes ONLY from the configured repo (`~/.config/ai-docs/config.json` user-scope or `<proj>/.ai-docs/config.json` project-scope via walk-up marker). Cross-author deletion is impossible.

## Mandatory confirmation (Cardinal Rule)

Deletion is destructive. The skill ALWAYS asks the user via `AskUserQuestion` before invoking `delete.sh`. Without an explicit "Yes" at the confirmation gate (Phase B), no commit fires.

## Why no subagent

All commands this skill needs — `_config.sh read`, `find-remote.sh`, `delete.sh` — are auto-allowed by `auto-allow-plugin-scripts.sh`. The publisher subagent's only remaining responsibility post-F1 was three bash calls per dispatch, paying ~16k of subagent baseline for each. A 9-slug batch was costing ~110k of pure overhead. The destructive-confirmation gate already lives in the main-thread `AskUserQuestion` flow; the subagent's token validation was a tautology, not defense-in-depth. The skill body now executes the scripts directly.

## Orchestration (main thread)

### Phase A — discovery + propose

1. `REPO=$(${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/_config.sh read | jq -r '.repo')`. Empty or nonzero exit → "Run `/ai-docs:publish` once to set up your repo, then re-try unpublish.", STOP.
2. For each slug the user named, run `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/find-remote.sh --repo "$REPO" --slug "<slug>"`. Multi-slug: issue these as parallel Bash tool calls in a single assistant turn — find-remote is read-only and rate-limit-cheap.
3. Classify each slug's `path<TAB>sha` lines:
   - **0 hits** → mark slug as `not-published`; surface "no published doc matching `<slug>`" in the Phase A summary and skip it for the rest of the flow.
   - **1–2 hits, basenames all `<slug>.md` and/or `<slug>.html` in a single dir** → mark slug as `clear`; record the paths.
   - **3+ hits OR hits spanning multiple dirs** → mark slug as `ambiguous`; group hits by dirname into path-pair candidates.
4. For each `ambiguous` slug, fire `AskUserQuestion`: "`<slug>` has N published locations. Which to delete?" — **options (must provide ≥2):** one option per candidate path-pair (label = dirname), plus `Both` (if exactly 2 candidates) or `All` (if 3+). Auto-added `Other` lets the user type custom paths. Record the selected paths.
5. Emit a Phase A summary in main thread (informational, no subagent involved):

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

ALL slugs' paths land in ONE `delete.sh` invocation. The Trees API accepts an arbitrary number of `--target` entries; bundling them yields one commit, one Pages build, and one 404 window for the whole batch — eliminating both the PATCH-ref race and the per-call overhead.

```
${CLAUDE_PLUGIN_ROOT}/skills/unpublish/scripts/delete.sh \
  --repo "$REPO" \
  --message "Delete <N> docs: <slug1>, <slug2>, ..." \
  --target "<slug1-path1>" --target "<slug1-path2>" \
  --target "<slug2-path1>" --target "<slug2-path2>" \
  ...
```

Commit message format: `Delete <N> docs: <comma-separated slugs>` when N > 1; `Delete <slug>` when N = 1. Truncate the slug list at ~5 entries with `+<remaining>` suffix if message would exceed ~120 chars (e.g. `Delete 9 docs: a, b, c, d, e +4 more`).

`delete.sh` is idempotent for already-gone paths via the Trees API's `sha:null` marker, and handles the fast-forward ref race with one internal retry. A nonzero exit means BOTH attempts failed — surface stderr verbatim and STOP. The bundle is atomic: either every path was deleted or none was, no partial state to clean up.

Surface ONE success line covering the whole batch:

```
Unpublished <N> docs from <repo>:
- <slug1>: <slug1-paths>
- <slug2>: <slug2-paths>
...
URLs 404 in 1–3 min after next Pages build.
```

For N = 1, collapse to the single-line form: `Unpublished: <paths>. URL 404 in 1–3 min after next Pages build.`

### Phase D — CWD cleanup (post-delete, single batched question)

After all commits finish, `AskUserQuestion`: "Also remove local copies from CWD? Affects <N> slugs (<2N> files): `<slug-list>`." — options `Remove all`, `Keep all`. Default `Keep all`.

- Remove all → main thread runs `rm` via Bash on the `.md`/`.html` pair for each unpublished slug (only if the files exist). Surface `Local copies removed: <slug-list>.`.
- Keep all → surface `Local copies preserved.`.

Slugs that were skipped in Phase A (`not-published`) are NEVER candidates for CWD cleanup — those locals weren't published in the first place and the user may still be drafting them.

## Multi-doc batching

The phases above already handle multi-doc. Summary of the parallelism contract:

- **Phase A discovery** — `find-remote.sh` calls run in parallel (one assistant turn, multiple Bash tool calls). Auto-allowed.
- **Phase A ambiguity prompts** — one `AskUserQuestion` per ambiguous slug (can't combine because each has different options).
- **Phase B confirmation** — single batched `AskUserQuestion` listing all slugs.
- **Phase C commit** — **one bundled `delete.sh` call** covering every slug's paths. Not per-slug, not parallel.
- **Phase D cleanup** — single batched `AskUserQuestion`.

## What this skill must NOT do

- Never delete from a repo other than the configured one.
- Never proceed past Phase B without an explicit user "Yes".
- Never split paths across multiple `delete.sh` calls — bundle every slug's every path into ONE call (atomicity + race-free).
- Never `rm` local CWD files unless the user opted in at Phase D.
