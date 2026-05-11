---
name: unpublish
description: Use when the user asks to unpublish, delete, remove, take down, retract, withdraw, or depublish an ai-docs document — drops the matching `.md` + `.html` from the user's configured GitHub Pages repo via gh api. Triggers on takedown verbs ("unpublish", "delete", "remove", "take down", "retract") when the target is a slug, doc, or already-published `<slug>` reference. Always asks for explicit confirmation before deleting (Cardinal Rule).
---

# unpublish

Drop a previously published `.md` + `.html` pair from the user's configured GitHub Pages repo. URL 404s after the next Pages build (1–3 min); git history preserves the file (recoverable via `git log`). The orchestrator (this skill body, running in the main thread) owns the mandatory confirmation prompt; the publisher subagent only executes one staged step per dispatch. See the `ai-docs:askuser-protocol` skill for the orchestrator/subagent boundary.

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
- "delete the deck" when no version was ever published → falls through to "no published doc matching" Refusal from the subagent
- "publish q2" / "republish q2" → `publish` skill
- "summarize this URL" → `read` skill

## Repo boundary

Deletes ONLY from the configured repo (`~/.config/ai-docs/config.json` user-scope or `<proj>/.ai-docs/config.json` project-scope via walk-up marker). Cross-author deletion is impossible.

## Mandatory confirmation (Cardinal Rule)

Deletion is destructive. The orchestrator ALWAYS asks the user via `AskUserQuestion` before dispatching `STAGE=commit`. The user's explicit "Yes" becomes `SLUG_CONFIRMED=yes` in the commit dispatch. Without it, the subagent refuses.

## Orchestration (main thread)

### Phase A — propose

Dispatch the publisher subagent at `STAGE=propose`:

```
description: "Propose unpublish: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: delete
  STAGE: propose
  SLUG: <slug>
```

`SLUG` = what the user named (`/ai-docs:unpublish q2` → `q2`). For full-path or URL inputs, derive from basename (strip dir + extension).

Parse the response:

- **`Proposal:` block** — extract `paths`, `needs_confirm`. Continue to Phase B.
- **`Refusal: no published doc matching ...`** — surface verbatim and STOP.
- **`## Missing Inputs` (Blocker Report)** — e.g. `slug-disambiguation` when 3+ hits exist. The Blocker lists the matching paths. Use `AskUserQuestion` to pick one — **options (must provide ≥2):** present up to 4 of the matching paths as the option labels (one path per option). Use the picked path's basename (stripped of dir + extension) as the refined `SLUG` for the re-dispatch. If more than 4 paths match, list extras in the question text and let the user pick `Other` to type a specific slug.
- **Any other `Refusal:`** — surface verbatim and STOP.

### Phase B — confirm (always)

`AskUserQuestion`: "Delete `<paths>` from your published repo? URL will 404 in 1–3 min after the next Pages build. Git history preserves the file." — options `Yes, delete`, `Cancel`.

- Yes → `SLUG_CONFIRMED=yes`. Continue to Phase C.
- Cancel → surface "Unpublish cancelled." and STOP.

### Phase C — commit

```
description: "Commit unpublish: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: delete
  STAGE: commit
  SLUG: <slug>
  SLUG_CONFIRMED: yes
```

Subagent returns `Unpublished: <paths>. URL 404 in 1–3 min after next Pages build.` Surface verbatim.

`## Missing Inputs` → collect + re-dispatch.
`Refusal:` → surface + STOP.

### Phase D — CWD cleanup (post-delete)

`AskUserQuestion`: "Also remove `./<slug>.md` and `./<slug>.html` from CWD?" — options `Remove`, `Keep`. Default `Keep`.

- Remove → main thread runs `rm` via Bash on the two files (only if they exist). Surface `Local copies removed.`.
- Keep → surface `Local copies preserved.`.

## What this skill must NOT do

- Never call `gh api` / `delete.sh` from main — dispatch the subagent.
- Never delete from a repo other than the configured one.
- Never proceed past Phase B without an explicit user "Yes" (which becomes `SLUG_CONFIRMED=yes`).
- Never split a `.md`+`.html` pair into separate `delete.sh` calls — bundling is the atomicity guarantee, handled inside the subagent's `STAGE=commit`.
- Never `rm` local CWD files unless the user opted in at Phase D.
