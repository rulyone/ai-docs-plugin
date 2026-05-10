---
name: publish
description: Use when the user asks to publish, push, deploy, ship, update, or republish an ai-docs document — pushes the paired `.md` + `.html` to the user's configured GitHub Pages repo via gh api. Triggers on publishing verbs ("publish", "push", "deploy", "ship", "make it live") AND on update verbs ("update", "republish", "push the changes") when the target is a doc or `<slug>.{md,html}` pair in CWD. Also handles first-time setup (creating the repo + enabling Pages) when no config exists yet.
---

# publish

Push a paired `.md` + `.html` document to the user's configured GitHub Pages repo. First-time use also creates the repo and enables Pages — no manual GitHub UI work needed.

## When to fire

Trigger on requests to ship, push, or update a doc to the user's hosting:

**Should trigger — publish (new):**
- "publish it"
- "push to GitHub Pages"
- "deploy this deck"
- "ship the postmortem"
- "make this live"
- "/ai-docs:publish"

**Should trigger — update (existing):**
- "update the published version"
- "republish q2"
- "push the changes"
- "republish to a new path"

**Should NOT trigger:**
- "create a deck about X" → `create` skill
- "delete the deck" / "unpublish q2" → `unpublish` skill
- "summarize this URL" → `read` skill
- "publish my npm package" → unrelated; stop and clarify

## Repo boundary

This skill publishes ONLY to the user's configured repo (read from `~/.config/ai-docs/config.json` for user-scope installs, or `<project>/.ai-docs/config.json` for project-scope). Cross-author publishing is impossible by design — the agent refuses any request to write to a repo other than the configured one. To change the target repo, edit the config or remove it and re-trigger setup.

## First-time setup (automatic)

If no config exists yet, the agent runs the **setup wizard** sub-flow before publishing:

1. Verifies `gh auth status` (halts with instructions if not authenticated).
2. Asks: existing repo, or create a new one?
3. **Create:** asks for the name (default `ai-docs`), then asks visibility (public default, private requires paid plan), creates the repo with the chosen visibility, enables Pages from `main`/root, PUTs a tailored README, and persists the config (including the `visibility` field).
4. **Existing:** asks for `<owner>/<repo>`, verifies it's reachable, detects its visibility via `gh api repos/<owner>/<repo> --jq .private`, and persists the config.

After setup, the publish flow continues seamlessly.

## Path resolution + collision detection

The agent slug-matches the user's CWD doc against existing remote files via `find-remote.sh`:

| Find result | Behavior |
|---|---|
| **0 hits** | New publish at the default path: `<doc-type>/<YYYY-MM-DD>/<slug>.{md,html}` (doc-type folders configurable via `default_folders`) |
| **1 hit** | Surface the match: "Found `<path>`. Overwrite? (Y/n, or type a new path to publish as a separate doc)" |
| **2+ hits** | List all matches; user picks one (= overwrite) or types a new path (= new publish) |

The user can always override the default path with any custom folder tree (e.g., `clients/acme/<slug>.{md,html}`).

## Update mechanics (informational)

The publisher uses GitHub's Contents API (`gh api repos/.../contents/<path>` with `-X PUT`). The same `publish.sh` script handles both create and update — it auto-detects via the SHA of the existing file (no SHA = create; SHA present = update). Updates produce the same live URL as the original publish, with a fresh deploy after ~1 min.

## Iteration tip

Updating the published version of a doc? Either accept the prompt to overwrite the existing path, or republish to a new path (different date subfolder or slug) to keep both versions live.

## Dispatch

Invoke the `ai-docs-publisher` agent (defined at `agents/ai-docs-publisher.md` within this plugin) with the user's brief and `MODE=publish`. Do NOT run `gh api` directly from the main agent.

Use the Task tool, like:

```
description: "Publish ai-docs document: <slug>"
subagent_type: "ai-docs:ai-docs-publisher"
prompt: |
  MODE: publish
  SRC_FILES: ./<slug>.md, ./<slug>.html
  DEST_PATH: <user-supplied path, if any>   # optional
```

If the user asks to publish to a custom path, include it as `DEST_PATH`. Otherwise omit and let the agent compute the default.

## After the agent returns

The agent's final message tells you which path you're on. Use the **success-shape opener** as your discriminator:

**Success path** — agent's message starts with `Published: <live-url> ...`. Surface verbatim to the user; the deploy-delay note primes them for the eventual page-load. You're done.

**Anything else** — the agent paused mid-job. Common causes: the user declined a Bash call, refused an overwrite confirmation, asked to publish outside the configured repo, or `gh auth status` failed. The agent's message will say plainly what happened and ask a short concrete question. **Surface the agent's message verbatim and STOP — do not redispatch the agent.** Do NOT auto-retry — the user already paused or refused, and re-attempting will just repeat the same prompt.

Wait for the user's NEXT message before doing anything else. Once they reply with new guidance ("yes, overwrite", "use a different path", "publish to alice/ai-docs instead"), dispatch a **fresh** Task to `ai-docs:ai-docs-publisher` with their guidance folded into the prompt.

## Visibility

The setup wizard asks the user to pick **public** (default, free) or **private** (requires a paid GitHub plan — Pro / Team / Enterprise — for Pages to serve). The chosen value is persisted in `config.json` as the `visibility` field. For existing-repo setup, the agent detects the repo's actual visibility via `gh api repos/<owner>/<repo> --jq .private` and persists that.

If the user picks private on a free plan, `setup-wizard.sh` surfaces a clear failure: "private Pages requires a paid GitHub plan". The agent stops and waits for the user to either upgrade or re-run setup as public — it does NOT auto-retry.

## Public-publish warning

Every publish to a `public` repo triggers a mandatory blocking confirmation **before** the `publish.sh` call: the agent surfaces the live URL and the world-readable implication, and waits for `yes`. Anything other than `yes` aborts the publish. Private repos skip this prompt entirely. The behavior is unconditional — there is no per-repo or per-session opt-out, since the cost of an accidental public publish is high and irreversible relative to the friction of one extra prompt.

## Adapter

The skill defers to `skills/publish/adapters/github-pages.md` for the operation contract (`init`, `publish`, `delete`, `find`, `status`). v1 ships only the GitHub Pages adapter; future adapters (Netlify, Cloudflare Pages) plug in by satisfying the same contract.

## What this skill must NOT do

- Never call `gh api` directly from the main agent — dispatch the publisher.
- Never write to a repo other than the user's configured one.
- Never auto-overwrite an existing published doc without asking — collision detection is mandatory.
- Never include secrets, API keys, or unpublished data in the docs being published (the publisher won't redact for you; the `create` skill is the right place to keep secrets out).
