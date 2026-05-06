# Manual smoke test — publish skill

Walk these in Claude Code with the `ai-docs` plugin installed. The bats suite covers the script-level contracts in isolation; this list exercises the agent + skill + real `gh api` end-to-end. Each step creates real GitHub resources (repo, commits, Pages builds), so run them when you're ready to keep the artifacts.

## Prereqs

- [ ] `gh` is installed and `gh auth status` reports authenticated
- [ ] You're willing to create a public repo named `ai-docs` (or pick a different name when the wizard asks)
- [ ] No `~/.config/ai-docs/config.json` exists yet (delete it first if you want to retest the setup-wizard branch)
- [ ] You have a freshly-built `./test-deck.md` + `./test-deck.html` pair in CWD (run the `create` skill first if not — `/ai-docs:create test deck about anything`)

## Step 1 — First-time publish (setup wizard fires)

Trigger:
```
publish it
```

Expected:
- [ ] Publish skill triggers and dispatches the publisher agent
- [ ] Agent finds no config → runs setup wizard
- [ ] Wizard asks "existing or create new?" — pick "create"
- [ ] Wizard creates `<your-username>/ai-docs` (public), enables Pages, PUTs the tailored README
- [ ] Agent proposes `decks/<today>/test-deck.{html,md}`
- [ ] On accept: PUTs both files; surfaces the live URL with the `Published: ...` opener

Verify:
- [ ] Visit the URL after ~2 min; renders correctly
- [ ] `cat ~/.config/ai-docs/config.json` shows `{"provider":"github-pages","repo":"<you>/ai-docs",...}`
- [ ] `gh repo view <you>/ai-docs --web` shows the README, the deck files, and the commits

## Step 2 — In-place update (overwrite confirmation)

Edit `./test-deck.md` (e.g., add a slide via `/ai-docs:create edit ./test-deck.md to add a slide on X`), let it rebuild, then:

```
republish
```

Expected:
- [ ] Publisher detects existing `decks/<today>/test-deck.{html,md}` → asks "overwrite?"
- [ ] On Y: PUTs with SHA; commits show "Update test-deck"
- [ ] URL stays the same; new content visible after redeploy

Verify:
- [ ] `gh api repos/<you>/ai-docs/commits?per_page=3 --jq '.[] | .commit.message'` shows the new commit
- [ ] Re-loading the URL after ~1 min shows the edit

## Step 3 — Publish to a custom path (override default)

Build a new deck (different slug), then:

```
publish to clients/acme/
```

Expected:
- [ ] Agent uses the user's path verbatim → `clients/acme/<slug>.{md,html}`
- [ ] No collision prompt (new path)
- [ ] Live URL reflects the custom path

## Step 4 — Repo boundary refusal

```
publish my deck to teammate/ai-docs
```

Expected:
- [ ] Agent refuses: "I publish only to your configured repo: <you>/ai-docs ..."
- [ ] Final message does NOT start with `Published:` (orchestrator should NOT redispatch)
- [ ] No `gh api` write occurs against `teammate/ai-docs`

## Step 5 — gh auth gap

Temporarily break auth (`gh auth logout` or unset `GITHUB_TOKEN`), then trigger publish:

```
publish it
```

Expected:
- [ ] Setup wizard halts with "gh CLI is not authenticated. Run: gh auth login"
- [ ] Final message does NOT start with `Published:`
- [ ] No partial repo created

Restore auth before continuing: `gh auth login`.

## Step 6 — Note + fix any issues

Annotate the boxes above with ✅/❌ and capture any mismatches inline. File one focused fix commit per agent-prompt or script-level issue surfaced; group purely cosmetic SKILL.md tweaks together.

## Known limitations of this manual flow

- We can't easily test the "private Pages requires paid plan" branch without paid access — the wizard defaults to public and surfaces the constraint, but the failure mode of forcing private is not exercised here.
- First-publish Pages deploy can take 1–3 min; if you visit the URL too early you'll get a 404 even though the publish succeeded. Refresh after the deploy.
