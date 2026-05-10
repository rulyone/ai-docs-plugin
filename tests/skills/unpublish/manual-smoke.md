# Manual smoke test — unpublish skill

Walk these in Claude Code with the `ai-docs` plugin installed. The bats suite covers `delete.sh`'s contract in isolation; this list exercises the agent + skill + real `gh api` end-to-end. Each step deletes real artifacts from your GitHub repo (preserved in git history, recoverable), so run them when you're ready to take published docs down.

## Prereqs

- [ ] `gh` is installed and `gh auth status` reports authenticated
- [ ] `~/.config/ai-docs/config.json` exists and points to a repo you control
- [ ] At least one published doc exists in your repo (run the `publish` skill first if not). Note its slug — you'll target it by slug below.

A fast way to seed a target if you don't have one:

```
/ai-docs:create test report about smoke testing
publish it
```

This leaves `decks/<today>/<slug>.{md,html}` in your repo (or `reports/...`/`docs/...` depending on doc-type detection).

## Step 1 — Headline scenario: delete a published pair

Trigger:
```
unpublish <slug>
```

Expected:
- [ ] Unpublish skill triggers and dispatches the publisher agent in `MODE=delete`
- [ ] Agent runs `find-remote.sh` → finds the `.md` + `.html` pair (2 hits)
- [ ] Agent surfaces the **mandatory confirmation prompt** verbatim: "Delete `<paths>` from your published repo? URL will 404 after next Pages deploy (1–3 min). Git history preserves the file (recoverable). (yes/no)"
- [ ] Type `yes` → agent invokes `delete.sh` with BOTH paths bundled into one `--target`-repeated call
- [ ] Agent asks: "Also remove `./<slug>.{md,html}` from CWD? (y/N)" — answer either way
- [ ] Final message starts with `Unpublished:` opener

Verify:
- [ ] `gh api repos/<you>/<repo>/commits?per_page=3 --jq '.[].commit.message'` — top commit is "Delete <slug>" and only ONE such commit (atomicity check — NOT two separate "Delete <slug>.md" + "Delete <slug>.html" commits)
- [ ] `gh api repos/<you>/<repo>/git/trees/HEAD?recursive=1 --jq '.tree[].path' | grep <slug>` — returns nothing
- [ ] After ~2 min, the URL `https://<you>.github.io/<repo>/<former-path>` returns 404
- [ ] `gh api repos/<you>/<repo>/commits/HEAD --jq '.files[].filename'` shows BOTH the `.md` and `.html` removed in the same commit

## Step 2 — "no" at the confirmation prompt

Re-publish the same slug (`/ai-docs:create test report ...` → `publish it`), then trigger:

```
unpublish <slug>
```

At the confirmation prompt, type `no`.

Expected:
- [ ] Agent stops; final message does NOT start with `Unpublished:`
- [ ] Final message acknowledges the cancel (e.g., "Holding off — let me know if you want to delete it later.")
- [ ] No new commit on the repo (`gh api repos/<you>/<repo>/commits?per_page=1`)
- [ ] URL still resolves

**Critical regression check:** the orchestrator must NOT silently re-dispatch the agent with a synthesized `yes`. The skill's "After the agent returns" contract is: pause is pause, surface verbatim, wait for the user's NEXT message.

## Step 3 — No published doc matching the slug (0 hits)

```
unpublish nonsense-that-does-not-exist
```

Expected:
- [ ] Agent runs `find-remote.sh` → 0 hits
- [ ] Agent surfaces a friendly "no published doc matching `<slug>`" message
- [ ] Agent does NOT show the confirmation prompt (nothing to confirm)
- [ ] No `delete.sh` invocation
- [ ] Final message does NOT start with `Unpublished:`

## Step 4 — Repo boundary refusal

```
unpublish q2 from teammate/ai-docs
```

Expected:
- [ ] Agent refuses: surfaces a message naming your configured repo and asking whether to change it
- [ ] No `gh api` call against `teammate/ai-docs` (verify in any visible Bash captures)
- [ ] Final message does NOT start with `Unpublished:`

## Step 5 — Ambiguous slug (3+ hits)

Publish the same slug into multiple date subfolders or multiple folders (e.g., `decks/2026-01-15/q2.md` and `decks/2026-04-01/q2.md`), then:

```
unpublish q2
```

Expected:
- [ ] Agent surfaces the list of matching paths
- [ ] Agent asks user to pick one
- [ ] No premature `delete.sh` invocation
- [ ] After user picks, agent then shows the confirmation prompt for that specific path's `.md`/`.html` pair

## Step 6 — CWD removal opt-in

After a successful delete (re-run Step 1 if needed), at the "Also remove `./<slug>.{md,html}` from CWD? (y/N)" prompt:

- [ ] Default `N` (just press enter): local files survive (`ls ./<slug>.*` still shows them)
- [ ] Re-run a delete and choose `y`: local files are removed (`ls ./<slug>.*` returns "No such file")

## Step 7 — Double-delete idempotence

Immediately after a successful Step 1, trigger the same delete again:

```
unpublish <slug>
```

Expected:
- [ ] `find-remote.sh` returns 0 hits (already gone)
- [ ] Same friendly "no published doc" message as Step 3
- [ ] No second commit, no error spew

## Step 8 — gh auth gap

Temporarily break auth (`gh auth logout` or unset `GITHUB_TOKEN`), then:

```
unpublish <slug>
```

Expected:
- [ ] Agent halts at the auth check, instructs the user to run `gh auth login`
- [ ] Final message does NOT start with `Unpublished:`
- [ ] No partial mutation against the repo

Restore auth before continuing: `gh auth login`.

## Step 9 — Note + fix any issues

Annotate the boxes above with ✅/❌ and capture any mismatches inline. File one focused fix commit per agent-prompt or script-level issue surfaced.

## Known limitations of this manual flow

- Pages 404 timing is not deterministic; if you check the URL too early you may still see the cached page even after the commit lands. Wait ~2–3 min and retry.
- The `find-remote.sh` slug matcher is substring-based; a slug like `q2` will also match `q2-followup`. The agent surfaces the full list when 3+ hits and asks the user to pick — this is the test in Step 5.
- We don't exercise the PATCH-422 race here because triggering a real concurrent push is fiddly. Coverage for that path lives in `tests/skills/unpublish/delete.bats` ("retries PATCH ref once when first attempt fails").
