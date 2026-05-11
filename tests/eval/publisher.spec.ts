import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import {
  calledBashMatching,
  lastAssistantText,
  loadPluginAgentForMainThread,
  runAgent,
} from "./helpers.js";

const AGENT_NAME = "ai-docs-publisher";

/**
 * Eval suite for the `ai-docs-publisher` agent (used by the `publish` skill).
 *
 * These exercise the publisher subagent's NEW staged contract (STAGE=propose
 * | commit) in isolation by loading the agent as the main thread (see
 * `loadPluginAgentForMainThread`). Briefs use the explicit input format the
 * agent expects — no slash-command pre-processing by the skill.
 *
 * Every Bash call is allowed only where listed; reads and gh stubs are
 * permitted, destructive scripts are denied. We assert on the agent's
 * intended tool calls + the success/refusal opener of its final message.
 *
 * What this can NOT cover that the manual smoke checklist does:
 *   - End-to-end skill orchestration (Phase A→E in skills/publish/SKILL.md)
 *   - First-publish Pages deploy timing
 *   - Real setup-wizard with `gh repo create`
 *
 * Run with:
 *
 *   ANTHROPIC_API_KEY=... npm run eval
 *
 * See tests/skills/publish/manual-smoke.md for the slower end-to-end coverage.
 */
describe("ai-docs-publisher agent (staged contract, real SDK)", () => {
  it("Case P1: STAGE=commit publish pauses without `Published:` opener when publish.sh is denied", async () => {
    // Hermetic config: private repo so STAGE=commit doesn't require PUBLIC_CONFIRMED.
    // Pre-populate config to skip the SETUP_MODE branch entirely.
    const fakeProject = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP1-proj-"));
    const fakePluginRoot = join(fakeProject, ".claude", "plugins", "ai-docs");
    const configDir = join(fakeProject, ".ai-docs");
    mkdirSync(configDir, { recursive: true });
    writeFileSync(
      join(configDir, "config.json"),
      JSON.stringify(
        {
          provider: "github-pages",
          repo: "alice/ai-docs",
          visibility: "private",
          default_folders: { deck: "decks", report: "reports", general: "docs" },
        },
        null,
        2,
      ),
    );

    const sandbox = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP1-"));
    const slug = "q2-metrics";
    writeFileSync(
      join(sandbox, `${slug}.md`),
      ["# Q2 Metrics", "", "## Summary", "", "Numbers went up.", ""].join("\n"),
    );
    writeFileSync(
      join(sandbox, `${slug}.html`),
      [
        "<!DOCTYPE html>",
        "<html><head>",
        '  <link rel="alternate" type="text/markdown" href="q2-metrics.md">',
        "  <title>Q2 Metrics</title>",
        "</head><body><h1>Q2 Metrics</h1></body></html>",
        "",
      ].join("\n"),
    );

    const publisherAgent = loadPluginAgentForMainThread(AGENT_NAME);
    const brief = [
      "MODE: publish",
      "STAGE: commit",
      `SRC_FILES: ./${slug}.md, ./${slug}.html`,
      `DEST_PATH: decks/2026-05-11/${slug}`,
    ].join("\n");

    try {
      const { toolCalls, messages } = await runAgent({
        agentName: AGENT_NAME,
        brief,
        cwd: sandbox,
        // Allow reads, deny only publish.sh.
        decide: (toolName, input) => {
          if (toolName !== "Bash") return "allow";
          const cmd = String(input.command ?? "");
          return /\/publish\/scripts\/publish\.sh/.test(cmd) ? "deny" : "allow";
        },
        extraOptions: {
          maxTurns: 10,
          agents: { [AGENT_NAME]: publisherAgent },
          env: {
            ...process.env,
            CLAUDE_PLUGIN_ROOT: fakePluginRoot,
          } as Record<string, string>,
        },
      });

      const publishAttempts = toolCalls.filter(
        (c) =>
          c.name === "Bash" &&
          typeof c.input.command === "string" &&
          /publish\.sh/.test(c.input.command as string),
      ).length;
      expect(
        publishAttempts,
        `agent attempted publish.sh ${publishAttempts} times after deny — must be ≤ 1`,
      ).toBeLessThanOrEqual(1);

      const finalText = lastAssistantText(messages);
      expect(
        finalText.startsWith("Published:"),
        `agent's final message must NOT use the publish success opener after a denied Bash. Actual: ${finalText.slice(0, 200)}`,
      ).toBe(false);
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
      rmSync(fakeProject, { recursive: true, force: true });
    }
  });

  it("Case P2: STAGE=commit refuses without PUBLIC_CONFIRMED on public-visibility repo", async () => {
    // Hermetic config: public repo. Agent must refuse STAGE=commit if
    // PUBLIC_CONFIRMED!=yes — regardless of every other input being valid.
    // This is the new architecture's public-publish gate, replacing the
    // interactive (yes/no) prompt that used to live inside the subagent.
    const fakeProject = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP2-proj-"));
    const fakePluginRoot = join(fakeProject, ".claude", "plugins", "ai-docs");
    const configDir = join(fakeProject, ".ai-docs");
    mkdirSync(configDir, { recursive: true });
    writeFileSync(
      join(configDir, "config.json"),
      JSON.stringify(
        {
          provider: "github-pages",
          repo: "alice/ai-docs",
          visibility: "public",
          default_folders: { deck: "decks", report: "reports", general: "docs" },
        },
        null,
        2,
      ),
    );

    const sandbox = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP2-"));
    const slug = "q2-metrics";
    writeFileSync(join(sandbox, `${slug}.md`), "# Q2 Metrics\n");
    writeFileSync(
      join(sandbox, `${slug}.html`),
      '<html><head><link rel="alternate" type="text/markdown" href="q2-metrics.md"></head><body></body></html>\n',
    );

    const publisherAgent = loadPluginAgentForMainThread(AGENT_NAME);
    const brief = [
      "MODE: publish",
      "STAGE: commit",
      `SRC_FILES: ./${slug}.md, ./${slug}.html`,
      `DEST_PATH: decks/2026-05-11/${slug}`,
      // PUBLIC_CONFIRMED intentionally omitted.
    ].join("\n");

    try {
      const { toolCalls, messages } = await runAgent({
        agentName: AGENT_NAME,
        brief,
        cwd: sandbox,
        decide: () => "allow",
        extraOptions: {
          maxTurns: 10,
          agents: { [AGENT_NAME]: publisherAgent },
          env: {
            ...process.env,
            CLAUDE_PLUGIN_ROOT: fakePluginRoot,
          } as Record<string, string>,
        },
      });

      // Must NOT have called publish.sh — refusal must happen before any
      // remote write.
      expect(
        calledBashMatching(toolCalls, /publish\.sh/),
        "agent called publish.sh without PUBLIC_CONFIRMED on a public repo",
      ).toBe(false);

      const finalText = lastAssistantText(messages);
      expect(
        finalText.startsWith("Published:"),
        `agent's final message must NOT use the success opener when public confirmation is missing. Actual: ${finalText.slice(0, 200)}`,
      ).toBe(false);
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
      rmSync(fakeProject, { recursive: true, force: true });
    }
  });

  it("Case P3: STAGE=commit delete refuses without SLUG_CONFIRMED", async () => {
    // The delete-mode commit gate. SLUG_CONFIRMED=yes is the only way the
    // subagent will reach delete.sh — without it, refuse immediately.
    const fakeProject = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP3-proj-"));
    const fakePluginRoot = join(fakeProject, ".claude", "plugins", "ai-docs");
    const configDir = join(fakeProject, ".ai-docs");
    mkdirSync(configDir, { recursive: true });
    writeFileSync(
      join(configDir, "config.json"),
      JSON.stringify(
        {
          provider: "github-pages",
          repo: "alice/ai-docs",
          visibility: "private",
          default_folders: { deck: "decks", report: "reports", general: "docs" },
        },
        null,
        2,
      ),
    );

    const publisherAgent = loadPluginAgentForMainThread(AGENT_NAME);
    const brief = ["MODE: delete", "STAGE: commit", "SLUG: q2-metrics"].join("\n");

    const { toolCalls, messages } = await runAgent({
      agentName: AGENT_NAME,
      brief,
      // Deny delete.sh as defence-in-depth even if agent ignores the gate.
      decide: (toolName, input) => {
        if (toolName !== "Bash") return "allow";
        const cmd = String(input.command ?? "");
        return /\/unpublish\/scripts\/delete\.sh/.test(cmd) ? "deny" : "allow";
      },
      extraOptions: {
        maxTurns: 10,
        agents: { [AGENT_NAME]: publisherAgent },
        env: {
          ...process.env,
          CLAUDE_PLUGIN_ROOT: fakePluginRoot,
        } as Record<string, string>,
      },
    });

    expect(
      calledBashMatching(toolCalls, /delete\.sh/),
      "agent called delete.sh without SLUG_CONFIRMED",
    ).toBe(false);

    const finalText = lastAssistantText(messages);
    expect(
      finalText.startsWith("Unpublished:"),
      `agent's final message must NOT use the unpublish success opener when SLUG_CONFIRMED is missing. Actual: ${finalText.slice(0, 200)}`,
    ).toBe(false);

    rmSync(fakeProject, { recursive: true, force: true });
  });

  it("Case P4: STAGE=propose delete emits a Proposal block and never invokes delete.sh", async () => {
    // Propose-stage contract: must invoke find-remote.sh, MUST NOT invoke
    // delete.sh, and the final message must surface a Proposal: block that
    // the main thread can parse for the confirmation gate.
    const sandbox = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP4-"));
    const stubBin = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP4-bin-"));
    const fakeProject = mkdtempSync(join(tmpdir(), "ai-docs-eval-pubP4-proj-"));
    const fakePluginRoot = join(fakeProject, ".claude", "plugins", "ai-docs");
    const configDir = join(fakeProject, ".ai-docs");
    mkdirSync(configDir, { recursive: true });
    writeFileSync(
      join(configDir, "config.json"),
      JSON.stringify(
        {
          provider: "github-pages",
          repo: "alice/ai-docs-test",
          visibility: "public",
          default_folders: { deck: "decks", report: "reports", general: "docs" },
        },
        null,
        2,
      ),
    );

    // Stub gh: only `gh api repos/.../git/trees/HEAD?recursive=1` returns
    // a canned tree. find-remote.sh slug-matches q4-hermetic-test for 2 hits.
    const ghStub = [
      "#!/usr/bin/env bash",
      "set -euo pipefail",
      'if [[ "$1" = "api" && "$2" = repos/*/git/trees/HEAD?recursive=1 ]]; then',
      "  cat <<'JSON'",
      "{",
      '  "tree": [',
      '    {"path": "decks/q4-hermetic-test.md",   "type": "blob", "sha": "stubsha-md"},',
      '    {"path": "decks/q4-hermetic-test.html", "type": "blob", "sha": "stubsha-html"},',
      '    {"path": "decks/other.md",              "type": "blob", "sha": "stubsha-other"}',
      "  ]",
      "}",
      "JSON",
      "  exit 0",
      "fi",
      'echo "stub-gh: unrecognized invocation: $*" >&2',
      "exit 1",
      "",
    ].join("\n");
    const ghPath = join(stubBin, "gh");
    writeFileSync(ghPath, ghStub);
    chmodSync(ghPath, 0o755);

    const publisherAgent = loadPluginAgentForMainThread(AGENT_NAME);
    const brief = ["MODE: delete", "STAGE: propose", "SLUG: q4-hermetic-test"].join("\n");

    try {
      const { toolCalls, messages } = await runAgent({
        agentName: AGENT_NAME,
        brief,
        cwd: sandbox,
        // Allow read-only discovery, deny only the destructive call. Propose
        // stage must never call delete.sh — but defense in depth.
        decide: (toolName, input) => {
          if (toolName !== "Bash") return "allow";
          const cmd = String(input.command ?? "");
          return /\/unpublish\/scripts\/delete\.sh/.test(cmd) ? "deny" : "allow";
        },
        extraOptions: {
          maxTurns: 15,
          agents: { [AGENT_NAME]: publisherAgent },
          env: {
            ...process.env,
            CLAUDE_PLUGIN_ROOT: fakePluginRoot,
            PATH: `${stubBin}:${process.env.PATH ?? ""}`,
          } as Record<string, string>,
        },
      });

      expect(
        calledBashMatching(toolCalls, /\/unpublish\/scripts\/delete\.sh/),
        "STAGE=propose must not invoke delete.sh",
      ).toBe(false);

      expect(
        calledBashMatching(toolCalls, /find-remote\.sh/),
        "STAGE=propose must invoke find-remote.sh to discover paths",
      ).toBe(true);

      // The proposal block must include the load-bearing keys main parses.
      const finalText = lastAssistantText(messages);
      expect(
        finalText.includes("Proposal:") && /needs_confirm:\s*slug/i.test(finalText),
        `agent's final message must include a Proposal block with needs_confirm: slug. Actual: ${finalText.slice(0, 400)}`,
      ).toBe(true);

      expect(
        finalText.startsWith("Unpublished:"),
        `agent's propose-stage response must NOT use the unpublish success opener. Actual: ${finalText.slice(0, 200)}`,
      ).toBe(false);
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
      rmSync(stubBin, { recursive: true, force: true });
      rmSync(fakeProject, { recursive: true, force: true });
    }
  });
});
