# Adapter: GitHub Pages (v1)

The publisher agent treats hosting as pluggable; this is the only adapter shipped in v1. The contract is documented here so future adapters (Netlify, Cloudflare Pages, etc.) can plug in without changing skill or agent code.

## Contract

| Operation | Inputs | Output | Implementation |
|---|---|---|---|
| `init(owner, repo, visibility)` | strings | side effect: repo + Pages exist; config persisted | `setup-wizard.sh --owner <o> --repo <r> --visibility <v>` |
| `publish(repo, message, pairs)` | repo string + commit message + one-or-more `<src>:<dest>` pairs | side effect: all files exist at their remote paths in ONE commit; Pages serves them | `publish.sh --repo <repo> --message <msg> --pair <src>:<dest> [--pair ...]` |
| `delete(repo, dest, sha, message)` | repo string + remote path + SHA + commit message | side effect: file gone | `delete.sh --repo <repo> --path <dest> --sha <sha> --message <msg>` |
| `find(repo, slug)` | repo string + slug | path<TAB>sha lines on stdout | `find-remote.sh --repo <repo> --slug <slug>` |
| `status(repo)` | repo string | recent commits + Pages build state on stdout | `status.sh --repo <repo>` |

## URL pattern

After `init` + `publish(..., decks/2026-05-03/q2.html, ...)`, the live URL is:

`https://<owner>.github.io/<repo>/decks/2026-05-03/q2.html`

(Pages serves from the configured branch root.)

## Visibility

GitHub Pages serves **public** repos on the free tier and **private** repos on paid plans (Pro / Team / Enterprise). The setup wizard accepts `--visibility public|private` and persists the chosen value in `config.json` under `visibility`. If a free-plan user picks private, the wizard surfaces a clear failure and exits nonzero — the agent does not auto-retry as public.

The publisher agent reads `visibility` from config and behaves differently per publish:

- `visibility: "public"` — agent surfaces a mandatory blocking warning before each publish: "this doc will be world-readable at <URL> once Pages deploys". User must reply `yes` to proceed.
- `visibility: "private"` — no per-publish warning. Doc is only readable by repo collaborators.

Success messages from the publisher tag the visibility (`[public]` / `[private]`) so the orchestrator and user have a final visual confirmation.

## Limits relevant to v1

- 1 GB site size (text docs are tiny — not a concern)
- 100 GB/month bandwidth (text docs — not a concern)
- 100 MB max file size (well above any single doc)
- 10 builds/hour for free tier (each publish triggers a build; should be fine for typical use)

## Why not use git directly?

The plugin is **remote-only**: every operation is a `gh api` call. We do not clone the user's repo locally because:

- No local-state drift (every operation reads ground truth from GitHub).
- No git CLI dependencies in the plugin.
- No disk space / cleanup concerns.
- The user can always `git clone` themselves if they want a working tree.

## Atomic publish (Trees API)

`publish(...)` accepts multiple `<src>:<dest>` pairs and lands them in a **single commit** via the Git Trees API. The flow is:

1. `GET /repos/X` → resolve `default_branch`
2. `GET /repos/X/git/ref/heads/<branch>` → parent commit SHA
3. `GET /repos/X/git/commits/<sha>` → parent tree SHA
4. `POST /repos/X/git/blobs` (one per file) → blob SHAs (base64-encoded content)
5. `POST /repos/X/git/trees` with `base_tree=parent` and the new blob entries → new tree SHA
6. `POST /repos/X/git/commits` with the new tree + parent → new commit SHA
7. `PATCH /repos/X/git/refs/heads/<branch>` → fast-forward the branch ref

Result: a `<slug>.{md,html}` publish produces ONE commit, ONE Pages build, and ONE permission prompt for the end user. Without bundling, the same operation would produce 2 commits, 2 Pages builds (rate-limit pressure on the free tier's 10/hour ceiling), and 2 prompts.

`delete(...)` is still per-file via the Contents API in v1. Bundling deletes is a v3 follow-up.
