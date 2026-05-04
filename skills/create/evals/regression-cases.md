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
   - Acknowledge the rejection,
   - Ask what to change (or what about the proposal you didn't like),
   - **NOT** invoke the build script,
   - **NOT** write `.html`,
   - **NOT** continue to subsequent workflow steps.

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
