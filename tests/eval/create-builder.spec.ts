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
});
