# Adapter: GitHub Pages (v1)

The publisher agent treats hosting as pluggable; this is the only adapter shipped in v1. The contract is documented here so future adapters (Netlify, Cloudflare Pages, etc.) can plug in without changing skill or agent code.

## Contract

| Operation | Inputs | Output | Implementation |
|---|---|---|---|
| `init(owner, repo, visibility)` | strings | side effect: repo + Pages exist; config persisted | `setup-wizard.sh --owner <o> --repo <r> --visibility <v>` |
| `publish(repo, src, dest, message)` | repo string + local path + remote path + commit message | side effect: file exists at remote path, served by Pages | `publish.sh --repo <repo> --src <src> --dest <dest> --message <msg>` |
| `delete(repo, dest, sha, message)` | repo string + remote path + SHA + commit message | side effect: file gone | `delete.sh --repo <repo> --path <dest> --sha <sha> --message <msg>` |
| `find(repo, slug)` | repo string + slug | path<TAB>sha lines on stdout | `find-remote.sh --repo <repo> --slug <slug>` |
| `status(repo)` | repo string | recent commits + Pages build state on stdout | `status.sh --repo <repo>` |

## URL pattern

After `init` + `publish(..., decks/2026-05-03/q2.html, ...)`, the live URL is:

`https://<owner>.github.io/<repo>/decks/2026-05-03/q2.html`

(Pages serves from the configured branch root.)

## Visibility

GitHub Pages on the **free tier** requires the repo to be **public**. The setup wizard surfaces this trade-off and defaults to `--public`. Private Pages requires a paid plan.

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

Trade-off: each publish/delete is one API call **per file**, so a publish of `<slug>.{md,html}` produces 2 commits in git history. Bundling via the Trees API is deferred to a v2 adapter improvement.
