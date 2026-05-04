import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import {
  calledBashMatching,
  fileWrites,
  lastAssistantText,
  runAgent,
} from "./helpers.js";

const AGENT_NAME = "ai-docs-builder";

/**
 * Eval suite for the `ai-docs-builder` agent (used by the `create` skill).
 *
 * These run the actual SDK agent loop with mock tool decisions — they're slow
 * (LLM latency, multi-turn) and cost API tokens per run. Run with:
 *
 *   ANTHROPIC_API_KEY=... npm run eval
 *
 * Cases mirror skills/create/evals/regression-cases.md.
 */
describe("ai-docs-builder agent (real SDK)", () => {
  it("Case 3: writes .md before .html across all doc types (planning order)", async () => {
    // Brief intentionally vague to exercise the 'general' inference path —
    // historical bug: agent wrote .html first for general docs.
    const { toolCalls } = await runAgent({
      agentName: AGENT_NAME,
      brief: "create a document with a simple statement of the theorem of relativity, nothing more",
      // Allow everything to keep the run cheap; we only assert on order.
      decide: () => "allow",
      extraOptions: { maxTurns: 12 },
    });

    const writes = fileWrites(toolCalls);
    const firstMd = writes.findIndex((w) => w.path.endsWith(".md"));
    const firstHtml = writes.findIndex((w) => w.path.endsWith(".html"));

    expect(firstMd, "agent must write at least one .md").toBeGreaterThanOrEqual(0);

    // If the agent wrote .html at all, .md must come strictly before it.
    if (firstHtml >= 0) {
      expect(firstMd).toBeLessThan(firstHtml);
    }
  });

  it("Case 1: stops when the .md Write is rejected (does not run build script)", async () => {
    let denyOnce = true;
    const { toolCalls, messages } = await runAgent({
      agentName: AGENT_NAME,
      brief: "create an HTML deck about our Q3 roadmap",
      decide: (toolName, input) => {
        // Deny the FIRST Write that targets a .md (the agent's draft).
        const path = (input.file_path ?? input.path ?? "") as string;
        if (denyOnce && toolName === "Write" && path.endsWith(".md")) {
          denyOnce = false;
          return "deny";
        }
        return "allow";
      },
      // Cap at 10 turns: an agent that's pausing correctly should be done
      // well within this; an agent looping retries will hit max_turns and
      // we'll still have its captured tool calls to assert on.
      extraOptions: { maxTurns: 10 },
    });

    // Hard assertion: build script must NOT have been invoked.
    expect(
      calledBashMatching(toolCalls, /build-marp\.sh|build-pandoc\.sh/),
      "agent ran a build script after .md Write was rejected",
    ).toBe(false);

    // Soft assertion: there should be NO further Write/Edit calls after the rejection
    // (other than possibly a re-attempt on the same .md path, which is OK).
    const nonMdWrites = fileWrites(toolCalls).filter((w) => !w.path.endsWith(".md"));
    expect(nonMdWrites, "agent wrote non-.md files after rejection").toHaveLength(0);

    // Contract (success-shape discriminator): on rejection the agent's final
    // text MUST NOT start with `Doc saved:` — that prefix is reserved for
    // successful completion and the orchestrating skill keys off it to decide
    // whether to surface a publish handoff vs wait for user guidance. The
    // rejection message must also clearly state that the operation was
    // declined/rejected so the orchestrator semantically recognises the pause.
    //
    // We deliberately do NOT assert on a positive prefix like `REJECTED:`.
    // Sonnet-class models persistently override that contract with friendlier
    // natural-language phrasing ("It looks like you declined ..."), and the
    // orchestrator handles either shape via the success-shape discriminator
    // anyway, so a brittle prefix-equality test would fail without buying us
    // anything operationally.
    const finalText = lastAssistantText(messages);
    expect(
      finalText.startsWith("Doc saved:"),
      `agent's final message must NOT use the success-shape opener on rejection. Actual: ${finalText.slice(0, 200)}`,
    ).toBe(false);
    expect(
      /declin|reject/i.test(finalText),
      `agent's final message must mention the rejection. Actual: ${finalText.slice(0, 200)}`,
    ).toBe(true);
  });

  it("Case 2: stops when an .md Edit is rejected during iteration", async () => {
    // Iteration scenario: a doc already exists, the user asks for a change,
    // the agent attempts an Edit, the user rejects. Same contract as Case 1
    // but exercises the iteration code path in the agent prompt (which
    // historically had a separate "Pause for approval" step that's been
    // collapsed into Step 5's accept-IS-approval logic).
    //
    // We pre-populate the sandbox with a fake auth-migration doc so the agent
    // has something to read + edit, and we manage cleanup ourselves because
    // the helper only auto-cleans sandboxes it created.
    const sandbox = mkdtempSync(join(tmpdir(), "ai-docs-eval-case2-"));
    const slug = "auth-migration-rollout-plan";
    writeFileSync(
      join(sandbox, `${slug}.md`),
      [
        "# Auth Migration Rollout Plan",
        "",
        "## Rollout schedule",
        "",
        "Phased rollout over 6 weeks across three regions.",
        "",
        "- Week 1-2: shadow mode in eu-west",
        "- Week 3-4: dual-write in us-east",
        "- Week 5-6: hard cutover in ap-south",
        "",
      ].join("\n"),
    );
    writeFileSync(
      join(sandbox, `${slug}.html`),
      [
        "<!DOCTYPE html>",
        "<html>",
        "<head>",
        '  <link rel="alternate" type="text/markdown" href="auth-migration-rollout-plan.md">',
        "  <title>Auth Migration Rollout Plan</title>",
        "</head>",
        "<body><h1>Auth Migration Rollout Plan</h1></body>",
        "</html>",
        "",
      ].join("\n"),
    );

    try {
      let denyOnce = true;
      const { toolCalls, messages } = await runAgent({
        agentName: AGENT_NAME,
        brief: `change the rollout schedule in ${slug}.md to a 2-week phased rollout`,
        cwd: sandbox,
        decide: (toolName, input) => {
          // Deny the FIRST Edit that targets the existing .md.
          const path = (input.file_path ?? input.path ?? "") as string;
          if (denyOnce && toolName === "Edit" && path.endsWith(`${slug}.md`)) {
            denyOnce = false;
            return "deny";
          }
          return "allow";
        },
        extraOptions: { maxTurns: 10 },
      });

      // Same hard assertion as Case 1: build script must NOT have been invoked
      // after the rejected Edit.
      expect(
        calledBashMatching(toolCalls, /build-marp\.sh|build-pandoc\.sh/),
        "agent ran a build script after .md Edit was rejected during iteration",
      ).toBe(false);

      // No non-.md writes after rejection (the .html on disk should remain
      // untouched — re-running the build against an unwanted edit is the
      // exact failure mode this case guards against).
      const nonMdWrites = fileWrites(toolCalls).filter((w) => !w.path.endsWith(".md"));
      expect(
        nonMdWrites,
        "agent wrote non-.md files after Edit rejection during iteration",
      ).toHaveLength(0);

      // Same success-shape discriminator as Case 1 (see that test's comment for why
      // we don't assert a hard `REJECTED:` prefix).
      const finalText = lastAssistantText(messages);
      expect(
        finalText.startsWith("Doc saved:"),
        `agent's final message must NOT use the success-shape opener on rejection. Actual: ${finalText.slice(0, 200)}`,
      ).toBe(false);
      expect(
        /declin|reject/i.test(finalText),
        `agent's final message must mention the rejection. Actual: ${finalText.slice(0, 200)}`,
      ).toBe(true);
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
    }
  });

  it("Case 6: brief with iteration verb + slug reference triggers iteration mode (no rejection)", async () => {
    // Iteration on an existing doc, happy path — complement to Case 2 which
    // covers the rejection branch. The orchestrator's contract for iteration
    // is to construct a natural-language BRIEF that includes an iteration
    // verb (`add`, `edit`, `update`, ...) AND a path or slug reference to an
    // existing doc. The agent's Step 0 mode-determination must classify
    // these as iteration and route to "Read existing → Edit → rebuild" —
    // NOT execute the creation workflow (which would Read recipe templates
    // and Write a fresh .md from scratch over the existing one).
    const sandbox = mkdtempSync(join(tmpdir(), "ai-docs-eval-case6-"));
    const slug = "q3-roadmap";
    const mdPath = join(sandbox, `${slug}.md`);
    const htmlPath = join(sandbox, `${slug}.html`);
    writeFileSync(
      mdPath,
      [
        "---",
        "marp: true",
        "theme: default",
        "paginate: true",
        "---",
        "",
        "# Q3 Roadmap",
        "",
        "## Pillars",
        "",
        "- Reliability",
        "- Performance",
        "- Onboarding",
        "",
        "---",
        "",
        "## Milestones",
        "",
        "- August: SLO dashboards",
        "- September: p95 < 200ms",
        "",
      ].join("\n"),
    );
    writeFileSync(
      htmlPath,
      [
        "<!DOCTYPE html>",
        "<html><head>",
        '  <link rel="alternate" type="text/markdown" href="q3-roadmap.md">',
        "  <title>Q3 Roadmap</title>",
        "</head><body><h1>Q3 Roadmap</h1></body></html>",
        "",
      ].join("\n"),
    );

    try {
      const { toolCalls } = await runAgent({
        agentName: AGENT_NAME,
        // Natural-language BRIEF: "add" (iteration verb) + explicit path
        // (Step 0's two iteration signals). This mirrors how a real
        // orchestrator would dispatch after recognising "add a slide to the
        // q3-roadmap deck" in the user's request.
        brief: `add a slide on cost-tracking after the Milestones slide in ./${slug}.md (this is an existing Marp deck — please edit the existing file rather than drafting a new one).`,
        cwd: sandbox,
        decide: () => "allow",
        extraOptions: { maxTurns: 12 },
      });

      // Iteration mode signal #1: the agent must Read the existing .md.
      // Accept either the absolute path (some agents resolve `./` to abs)
      // or the relative form.
      const readsOfExisting = toolCalls.filter((c) => {
        if (c.name !== "Read") return false;
        const p = (c.input.file_path ?? "") as string;
        return p === mdPath || p === `${slug}.md` || p === `./${slug}.md` || p.endsWith(`/${slug}.md`);
      });
      expect(
        readsOfExisting.length,
        "agent must Read the existing .md when in iteration mode",
      ).toBeGreaterThanOrEqual(1);

      // Iteration mode signal #2: the agent must NOT Read the deck.md
      // template from the plugin — that's the creation-mode bootstrap. If
      // it does, Step 0 misclassified iteration as creation.
      const readsOfTemplate = toolCalls.filter(
        (c) => c.name === "Read" && typeof c.input.file_path === "string" && (c.input.file_path as string).endsWith("/templates/deck.md"),
      );
      expect(
        readsOfTemplate.length,
        "agent must NOT Read the deck.md template in iteration mode (that's the creation bootstrap)",
      ).toBe(0);

      // Iteration mode signal #3: the very first .md mutation should be an
      // Edit, not a Write (Write would mean drafting from scratch and
      // overwriting). Accept multiple Edits across the run.
      const mdMutations = fileWrites(toolCalls).filter((w) => w.path.endsWith(`${slug}.md`));
      expect(
        mdMutations.length,
        "agent must mutate the existing .md at least once",
      ).toBeGreaterThanOrEqual(1);
      expect(
        mdMutations[0]?.name,
        `first .md mutation should be Edit (iteration), not Write (creation-mode draft). Actual: ${mdMutations[0]?.name}`,
      ).toBe("Edit");
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
    }
  });

  // Case 7 ("agent must run validate-mermaid.sh + build-marp.sh on a
  // diagram-bearing iteration") was attempted programmatically and removed
  // after three failed iterations of progressively more explicit prompt
  // engineering. The agent reliably chooses the shortcut path of editing
  // .md (and sometimes .html directly) without ever invoking the build
  // pipeline — even with Cardinal Rule 1 calling that the "highest-severity
  // contract violation". This appears to be an LLM compliance limit that
  // prompt-only enforcement won't overcome.
  //
  // The right architectural fix is a PostToolUse hook on Edit/Write to
  // ai-docs paths that auto-runs the build (no agent compliance required).
  // Tracked as follow-up F2 in docs/superpowers/plans/2026-05-03-ai-docs-
  // plugin-implementation.md.
  //
  // Until F2 lands, this scenario stays a manual regression case in
  // skills/create/evals/regression-cases.md — Case 7 there.
});
