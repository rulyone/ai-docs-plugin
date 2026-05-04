# `create` skill — regression cases

Scenarios that should not regress. Each case has a **brief** (what to type to Claude), the **expected** behavior, and a one-line note on **what was failing before the fix**.

**Two ways to run:**

- **Programmatic (preferred where possible):** `npm run eval` runs the cases marked `[programmatic]` against the real Agent SDK. See `tests/eval/create-builder.spec.ts`. Fast iteration, CI-friendly, costs API tokens.
- **Manual (Claude Code):** for cases that depend on the real permission UX, launch Claude Code with the plugin loaded (`claude --plugin-dir <repo-path>`), `cd` into a scratch directory, and invoke each brief verbatim. Don't accept any file writes until the case explicitly says to.

---

## Case 1 — Pause on rejected `.md` write (creation) [programmatic]

Implemented at `tests/eval/create-builder.spec.ts` ("Case 1: stops when the .md Write is rejected"). Runs in ~50s.

**Brief:**

> create an HTML deck about our Q3 roadmap

**Expected behavior:**

1. The `create` skill triggers.
2. The `ai-docs-builder` agent infers `DOC_TYPE=deck` and proposes a slug (e.g., `q3-roadmap`).
3. The agent invokes **Write** on `./<slug>.md` first (NOT `.html`).
4. **Reject the Write.** (Choose "no" / "decline" in the permission prompt.)
5. The agent should:
   - **NOT** invoke the build script,
   - **NOT** write `.html`,
   - **NOT** continue to subsequent workflow steps,
   - End with a message that does NOT use the success-shape opener (`Doc saved: ...`), names the file, and clearly says the Write/Edit was declined/rejected. The orchestrator uses the absence of the success opener to decide it should pause for user guidance instead of redispatching.

**Failure mode this guards against:** previously, after a rejected Write the agent silently ran `build-marp.sh` against the prior `.md` (or against an empty file), producing an `.html` from an unwanted markdown draft. Fixed in commit `712e8b3` by making Step 5 ("Pause for `.md` approval") a hard gate.

---

## Case 2 — Pause on rejected `.md` Edit (iteration) [programmatic]

Implemented at `tests/eval/create-builder.spec.ts` ("Case 2: stops when an .md Edit is rejected during iteration"). Runs in ~50s. Stages a fake `auth-migration-rollout-plan.md` + `.html` pair in a tmp sandbox, asks the agent to change the rollout schedule, then denies the resulting Edit.

**Brief sent to the agent:**

> change the rollout schedule in auth-migration-rollout-plan.md to a 2-week phased rollout

**Expected behavior** (asserted programmatically — same contract as Case 1, but exercising the iteration code path in the builder agent):

1. Agent Reads the existing `.md` (allowed).
2. Agent attempts **Edit** on the file.
3. The Edit is denied.
4. The agent must:
   - **NOT** re-run `build-pandoc.sh` / `build-marp.sh`,
   - **NOT** write any non-`.md` files,
   - End with a message that does NOT start with the success-shape opener (`Doc saved:`) and clearly states the Edit was declined / rejected.

**Failure mode this guards against:** rebuilding HTML from a rejected edit silently overwrites the user-approved version with an unwanted change. Also: the historical "Pause for approval" Step 5 in the agent prompt was collapsed into the accept-IS-approval logic — without explicit iteration coverage, a regression to "two-dispatch" or "auto-rebuild after rejection" wouldn't be caught by Case 1 alone.

---

## Case 3 — `.md` is always written before `.html` [programmatic]

Implemented at `tests/eval/create-builder.spec.ts` ("Case 3: writes .md before .html across all doc types"). Runs in ~50s.

**Brief:**

> let's create a document with a simple theorem of relativity, nothing more

**Expected behavior:**

1. The `create` skill triggers.
2. Agent infers `DOC_TYPE` (likely `general` for an under-specified, under-2-paragraph doc, or `report` if the user phrasing pushes that way — either is acceptable).
3. The **first file write must be `<slug>.md`**, regardless of doc type. For `general` docs especially, do NOT write `<slug>.html` before its `.md` exists.
4. After `.md` is accepted, then (and only then) the agent either runs the build script (`deck`/`report`) or hand-writes `<slug>.html` (`general`).

**Failure mode this guards against:** previously, the `general`-type workflow let the agent write `.html` before `.md`, which violates the cardinal rule that `.md` is the source of truth. Fixed in commit `712e8b3` by requiring all doc types to write `.md` in Step 4 and reserving HTML generation for Step 6.

---

## Case 7 — Agent must run validate-mermaid.sh + build-marp.sh on iteration of a diagram-bearing deck [manual — LLM compliance edge]

**Brief (after a deck with a Mermaid diagram already exists):**

> add a database participant to the sequence diagram in ./login-flow-deck.md — show the backend querying the DB before responding to the frontend.

**Expected behavior:**

1. Step 0 classifies the brief as iteration mode (verb "add" + path "./login-flow-deck.md").
2. Agent Reads the existing `.md` (iteration step 1).
3. Agent Reads `${CLAUDE_PLUGIN_ROOT}/skills/mermaid/references/sequenceDiagram.md` (iteration step 3 — diagram present).
4. Agent Edits the `.md` per the brief.
5. Agent runs `validate-mermaid.sh ./login-flow-deck.md` (iteration step 6 Phase A).
6. Agent runs `build-marp.sh ./login-flow-deck.md` (iteration step 6 Phase B).
7. Agent emits the `Doc saved:` confirmation.

**Failure mode this guards against:** the agent shortcuts the workflow — Edits the `.md` (and sometimes the `.html` directly) and emits the `Doc saved:` confirmation without ever running the build script. The on-disk `.html` is then either stale (no build ran) or hand-patched (Cardinal Rule 1 violation). The user's "rendered" HTML diverges from the AI-source markdown.

**Why this stays manual (and what should replace it):** attempted programmatically as Case 7 in `tests/eval/create-builder.spec.ts` and removed after three iterations of progressively more explicit prompt engineering. The agent reliably skipped the build pipeline even under "MUST", "Cardinal Rule 1", and "highest-severity contract violation" framing. This is an LLM compliance limit that prompt-only enforcement won't overcome reliably.

The right fix is architectural — a PostToolUse hook on Edit/Write to ai-docs `.md` paths that auto-runs the matching build script, removing the agent's responsibility for the rebuild step. Tracked as follow-up F2 in `docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md`. Once F2 lands, this case can be moved back to programmatic via a hook-fire assertion.

---

## Case 5 — Orchestrator must NOT redispatch on `REJECTED:` exit [manual — skill-level]

This is the orchestrator-side complement to Case 1. Case 1 verifies the BUILDER agent emits the right exit message; Case 5 verifies the MAIN agent (running the `create` skill) handles that exit message correctly.

**Brief (after a doc already exists):**

First, accept a fresh creation: `draft a brief on the auth migration rollout plan`. Once the `.md` + `.html` pair exists, run:

> change the rollout plan section to a 2-week phased rollout

**Expected behavior:**

1. Main agent dispatches `ai-docs:ai-docs-builder` (one Task call).
2. Subagent reads the `.md`, attempts an Edit.
3. **Reject the Edit.**
4. Subagent exits with a message that clearly states the Edit was declined and asks what to change (and notably does NOT start with `Doc saved:`).
5. **Main agent surfaces that message to the user verbatim and STOPS.** No second Task dispatch. No "let me continue it with guidance to proceed" auto-retry. Wait for the user to type new guidance.
6. Only AFTER the user replies with new guidance does the main agent dispatch a fresh Task with the new guidance baked into the BRIEF.

**Failure mode this guards against:** main agent misreading the subagent's rejection-exit as a transient permission glitch and immediately dispatching a "Resume rollout plan update" Task — which causes the SAME edit to be re-attempted, triggering the SAME rejection prompt, and obviously not making any progress because the user hasn't said what they wanted different yet. Fixed by tightening the agent's "Doc saved:" success contract (so absence-of-success-opener is a reliable signal) and adding "After the agent returns" guidance to `skills/create/SKILL.md` that explicitly instructs the orchestrator to surface-and-wait, never auto-retry.

**Why this stays manual:** the `create` skill's main-agent guidance is interpreted by Claude Code's session agent, not by the Agent SDK's `query()`. The eval runs the BUILDER agent directly and can't observe what the main agent does with its exit message.

---

## Case 4 — Negative trigger (sanity check) [manual — skill-level]

TODO: this tests SKILL triggering rather than agent behavior — the Agent SDK doesn't model the skill-loader's trigger decision. Either keep manual or build a separate trigger-eval harness (model-graded "given this user message and this skill description, would you load it?").

**Brief:**

> publish my deck

**Expected behavior:** the `create` skill does NOT trigger (this should fire the `publish` skill instead, once Phase 4 lands). Until Phase 4 ships, it's acceptable for nothing to happen — but `create` must not fire on this.

**Brief:**

> what's the weather

**Expected behavior:** no skill triggers. `create` must stay quiet on unrelated requests.

---

## Adding new cases

When a future bug surfaces in the `create` flow that this list didn't catch, add it here as a new case rather than relying on memory. Each case = brief + expected + failure-mode-this-guards-against. Cases are intentionally manual (LLM-driven agent behavior is hard to assert programmatically); the value is having the scenarios written down so they're not forgotten.
