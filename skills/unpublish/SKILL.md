---
name: unpublish
description: Use when the user asks to unpublish, delete, remove, take down, retract, withdraw, or depublish an ai-docs document — drops the matching `.md` + `.html` from the user's configured GitHub Pages repo via gh api. Triggers on takedown verbs ("unpublish", "delete", "remove", "take down", "retract") when the target is a slug, doc, or already-published `<slug>` reference. Always asks for explicit confirmation before deleting (Cardinal Rule).
---

# unpublish

Drop a previously published `.md` + `.html` pair from the user's configured GitHub Pages repo. The URL 404s after the next Pages build (1–3 min); git history preserves the file, so it's recoverable from `git log`.

## When to fire

Trigger on requests to take a published doc down:

**Should trigger:**
- "unpublish q2"
- "delete the published deck"
- "remove postmortem from ai-docs"
- "take down the q2 report"
- "retract the deck"
- "/ai-docs:unpublish q2"

**Should NOT trigger:**
- "delete this file" (CWD-local, no slug context) → ambiguous; ask before assuming the user means a published doc
- "delete the deck" when no version was ever published → falls through to a friendly "no published doc matching `<slug>`" from the agent
- "publish q2" / "republish q2" → `publish` skill
- "summarize this URL" → `read` skill

## Repo boundary

This skill deletes ONLY from the user's configured repo (`~/.config/ai-docs/config.json` for user-scope installs, `<project>/.ai-docs/config.json` for project-scope). Cross-author deletion is impossible by design — the agent refuses any request to delete from a repo other than the configured one. To change the target repo, edit the config or remove it and re-trigger setup.

## Mandatory confirmation (Cardinal Rule)

Deletion is destructive. The agent ALWAYS asks the user before invoking `delete.sh`, even when the slug match is unambiguous (one `.md` + one `.html`). The user's "yes" is the gate; without it, the agent stops and surfaces a pause message. Re-dispatching the agent without an explicit yes is a contract violation — see "After the agent returns" below.

## Slug → path resolution

The agent slug-matches against existing remote files via `find-remote.sh` (the same machinery `publish` uses for collision detection):

| Find result | Behavior |
|---|---|
| **0 hits** | No published doc matching `<slug>`. Agent surfaces this and stops — no destructive action to confirm. |
| **1 or 2 hits** | Typical: the `.md` + `.html` pair. Agent captures the paths, asks the confirmation prompt, and on `yes` deletes both in ONE atomic commit. |
| **3+ hits** | Ambiguous (e.g. multiple date subfolders contain a `<slug>`). Agent lists the paths and asks the user to pick which to delete. |

## Atomicity

`delete.sh` uses GitHub's Git Trees API to bundle every captured `--target <path>:<sha>` into a single commit. One commit → one Pages build → one 404 timing window. A `.md` + `.html` pair never produces a half-state where the markdown is gone but the HTML still resolves.

## CWD removal opt-in

After a successful delete, the agent asks: "Also remove `./<slug>.{md,html}` from CWD? (y/N)". Default is **No** — local copies are preserved unless the user explicitly opts in. This is the only place this skill touches the user's filesystem.

## Dispatch

Invoke the `ai-docs-publisher` agent (defined at `agents/ai-docs-publisher.md` within this plugin) with the user's brief and `MODE=delete`. Do NOT run `gh api` directly from the main agent.

Use the Task tool, like:

```
description: "Unpublish ai-docs document: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: delete
  SLUG: <slug>
```

The slug is what the user named in their request ("unpublish q2" → `SLUG: q2`). If the user gave a fuller path or URL, derive the slug from the basename (strip directory and `.md`/`.html` extension).

## After the agent returns

The agent's final message tells you which path you're on. Use the **success-shape opener** as your discriminator:

**Success path** — agent's message starts with `Unpublished: <paths>. URL 404 in 1–3 min after next Pages build. CWD copies <preserved|removed>.` Surface verbatim to the user; the deploy-delay note primes them for the eventual 404. You're done.

**Anything else** — the agent paused mid-job. Common causes: the user said "no" at the confirmation prompt, no published doc matched the slug, the user declined a Bash call, the agent surfaced an ambiguity for the user to resolve, or `gh auth status` failed. The agent's message will say plainly what happened and ask a short concrete question. **Surface the agent's message verbatim and STOP — do not redispatch the agent.** Especially: never re-dispatch with a synthesized "yes" — the user's confirmation must come from the user, not from the orchestrator inferring intent.

Wait for the user's NEXT message before doing anything else. Once they reply with new guidance ("yes, delete both", "use the 2026-01 version", "actually keep it"), dispatch a **fresh** Task to `ai-docs:ai-docs-publisher` with their guidance folded into the prompt.

## What this skill must NOT do

- Never call `gh api` (or `delete.sh`) directly from the main agent — dispatch the publisher.
- Never delete from a repo other than the user's configured one.
- Never proceed past the confirmation prompt without an explicit user "yes" — the agent's pause is the contract.
- Never split a `.md`+`.html` pair into separate `delete.sh` calls — bundling via `--target` is the atomicity guarantee.
- Never `rm` local CWD files unless the user opts in at the post-delete prompt (default is No).
