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

## Case 2 — Pause on rejected `.md` Edit (iteration) [manual]

TODO: port to programmatic. Requires staging an existing `.md` + `.html` pair in a tmp dir before invoking the agent (the existing helper currently runs in-place).

**Brief (after a doc already exists):**

First, accept a fresh creation: "draft a brief on the auth migration." Once `auth-migration.md` and `auth-migration.html` exist, run:

> in the auth migration brief, change the rollout plan section to a 2-week phased rollout

**Expected behavior:**

1. Agent reads `./auth-migration.md`.
2. Agent invokes **Edit** on the rollout plan section.
3. **Reject the Edit.**
4. The agent should:
   - Acknowledge the rejection,
   - Ask what specifically to change,
   - **NOT** re-run `build-pandoc.sh` (or whichever build script applies).

**Failure mode this guards against:** rebuilding HTML from a rejected edit silently overwrites the user-approved version with an unwanted change.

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
