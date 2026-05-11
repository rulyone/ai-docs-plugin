---
name: unpublish
description: Use when the user asks to unpublish, delete, remove, take down, retract, withdraw, or depublish an ai-docs document — drops the matching `.md` + `.html` from the user's configured GitHub Pages repo via gh api. Triggers on takedown verbs ("unpublish", "delete", "remove", "take down", "retract") when the target is a slug, doc, or already-published `<slug>` reference. Always asks for explicit confirmation before deleting (Cardinal Rule).
---

# unpublish

Drop a previously published `.md` + `.html` pair from the user's configured GitHub Pages repo. URL 404s after the next Pages build (1–3 min); git history preserves the file (recoverable via `git log`). Main thread owns discovery, classification, and the mandatory confirmation prompt; the publisher subagent only executes the destructive commit. See `ai-docs:askuser-protocol` for the orchestrator/subagent boundary.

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

Deletion is destructive. The orchestrator ALWAYS asks the user via `AskUserQuestion` before dispatching `STAGE=commit`. The user's explicit "Yes" becomes `SLUG_CONFIRMED=yes` in the commit dispatch. Without it, the subagent refuses.

## Why discovery runs in main (not a subagent)

Unpublish discovery is two read-only commands: `_config.sh read` + `find-remote.sh`. Both are auto-allowed by `auto-allow-plugin-scripts.sh`. Running them in main thread costs ~500 tokens; dispatching the publisher subagent costs ~16k per slug (system prompt + skill preload reload). For a 9-slug batch that's ~144k saved with no UX change. The subagent stays in charge of the destructive commit — that's where the SLUG_CONFIRMED gate enforcement and the atomic delete.sh call belong.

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

- Yes → `SLUG_CONFIRMED=yes` for every commit dispatch. Continue to Phase C.
- Cancel → surface "Unpublish cancelled." and STOP.

### Phase C — commit (sequential)

For each slug with resolved paths, dispatch the publisher subagent. **One dispatch per slug, awaiting completion before the next.** Parallel commits race on `PATCH refs/heads/<branch>` and trigger 422 retries — the same constraint as publish/SKILL.md Phase E. Sequential = deterministic + no false-positive recovery prose in the subagent.

```
description: "Commit unpublish: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: delete
  STAGE: commit
  SLUG: <slug>
  PATHS: <path1>,<path2>[,<path3>...]
  SLUG_CONFIRMED: yes
```

Subagent returns `Unpublished: <paths>. URL 404 in 1–3 min after next Pages build.` Surface verbatim per slug as it returns.

`Refusal:` → surface + STOP (don't proceed to remaining slugs; investigate first).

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
- **Phase C commits** — **sequential, one slug at a time.** Never parallel.
- **Phase D cleanup** — single batched `AskUserQuestion`.

## What this skill must NOT do

- Never call `gh api` / `delete.sh` from main — dispatch the subagent (Phase C only).
- Never delete from a repo other than the configured one.
- Never proceed past Phase B without an explicit user "Yes" (which becomes `SLUG_CONFIRMED=yes`).
- Never split a `.md`+`.html` pair into separate `delete.sh` calls — bundling is the atomicity guarantee, handled inside the subagent's `STAGE=commit`.
- Never `rm` local CWD files unless the user opted in at Phase D.
- Never dispatch Phase C commits in parallel — the GitHub PATCH-ref race produces 422s that look like deletion failures but aren't, and the subagent's recovery prose burns tokens diagnosing a non-bug.
