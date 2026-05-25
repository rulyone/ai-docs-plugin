# Dev setup

Notes for working on the `ai-docs` plugin itself (not for end users — see top-level `README.md` once it lands for that).

## Manual plugin testing

Launch a Claude Code session with this repo loaded as a plugin for that session only. From the repo root:

```bash
claude --plugin-dir "$(pwd)"
```

Or from anywhere, pass the absolute path to your local clone:

```bash
claude --plugin-dir /path/to/your/clone/of/ai-docs-plugin
```

The plugin's skills appear under the `ai-docs` namespace. Verify with `/skills` — `create`, `publish`, `unpublish`, `read`, `theme`, and `mermaid` should all be listed.

To make this less repetitive, alias it in your shell (substitute your own clone path):

```bash
# ~/.zshrc
alias ai-docs-claude='claude --plugin-dir /path/to/your/clone/of/ai-docs-plugin'
```

### Why not `/plugin install`?

For a single-plugin repo where the plugin IS the marketplace dir (no `./plugins/<name>/` subdir layout), the `/plugin marketplace add` + `/plugin install` flow is awkward — Claude Code's marketplace schema expects plugins to live in subdirectories and rejects `"source": "."`. `--plugin-dir` skips marketplace ceremony entirely.

End-user install (after we publish) will use a `github` source from a marketplace pointing at this repo. That's a Phase 7 concern — TBD when we ship.

## Running the test suite

Two layers of tests:

### Bash unit tests (deterministic, fast, free)

For the bash scripts in `skills/*/scripts/` and `hooks/`. Prerequisites: `bats-core` and `shellcheck` (install once via `brew install bats-core shellcheck`).

```bash
bats -r tests/                                 # run all bats tests (recurse)
shellcheck $(find skills hooks -name '*.sh')   # lint all bash scripts
```

See [`tests/README.md`](../tests/README.md) for the test-layout convention.

### Agent behavior evals (TypeScript + Claude Agent SDK)

For the LLM-driven agents in `agents/*.md` — programmatically asserts on the actual tool-call sequence the agent produces, including pause-on-rejection scenarios. Each eval invokes Claude (real API call), so they're **slow** (~30-90s per case) and **cost API tokens** (a few cents per case).

Prerequisites:
- Node 18+ (already required for `marp-cli`)
- Authenticated Claude Code session (the SDK reuses your OAuth) OR `ANTHROPIC_API_KEY` env var

One-time install:

```bash
npm install
```

Run all evals:

```bash
npm run eval                 # default reporter (compact)
npm run eval:verbose         # show each test name + duration as it runs
npm run eval:debug           # verbose + DEBUG_EVAL=1 (prints captured tool sequence + final agent text per case)
```

Run only one file or one case:

```bash
npx vitest run tests/eval/create-builder.spec.ts -t "Case 1"
DEBUG_EVAL=1 npx vitest run tests/eval/create-builder.spec.ts -t "Case 1"  # with debug dump
```

`DEBUG_EVAL=1` triggers a `console.log` per-test dump showing: termination reason (`natural` vs `max_turns`), every captured tool call (in order, with allow/deny decision), and the agent's final assistant text. Useful when debugging why an assertion fails — you can see exactly what the agent did instead of guessing.

Eval files live at `tests/eval/<name>.spec.ts` and use the helpers in `tests/eval/helpers.ts` (`loadAgentPrompt`, `runAgent`, `calledBashMatching`, `fileWrites`). The harness wraps the SDK's `query()` with a `canUseTool` interceptor that records every tool call and (optionally) returns `behavior: 'deny'` to simulate user rejection — letting tests assert on the agent's runtime tool sequence rather than just its stated reasoning.

Each agent's regression cases live alongside its skill: `skills/<name>/evals/regression-cases.md` documents the scenarios; the corresponding `tests/eval/<name>.spec.ts` implements as many of them programmatically as practical. Cases that depend on Claude Code's interactive permission UX (vs the SDK's programmatic deny) stay manual in `regression-cases.md`.

**Flakiness note.** Evals invoke a real LLM, so they're inherently nondeterministic. A case may pass 9 runs out of 10 even when the agent prompt is correct. If a test fails once, re-run it — if it fails reliably, the prompt or the assertion needs tightening. Don't treat a single fail as an automatic regression. For CI, consider running each case N times and requiring ≥(N-1) to pass.
