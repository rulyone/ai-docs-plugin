import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  query,
  type CanUseTool,
  type Options,
  type SDKMessage,
} from "@anthropic-ai/claude-agent-sdk";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(HERE, "..", "..");

export type ToolCall = {
  name: string;
  input: Record<string, unknown>;
  decision: "allow" | "deny";
};

export type RunResult = {
  toolCalls: ToolCall[];
  messages: SDKMessage[];
};

/**
 * Run one of the plugin's agents against a brief and capture every tool call it
 * attempts.
 *
 * The plugin is loaded natively via the SDK's `plugins` option (`{ type: 'local',
 * path: REPO_ROOT }`). This is the canonical pattern: the SDK reads
 * `.claude-plugin/plugin.json`, registers all agents in `agents/` and skills in
 * `skills/<name>/`, and substitutes `${CLAUDE_PLUGIN_ROOT}` correctly inside agent
 * prompts. As a
 * result, the agent file on disk is the SAME file Claude Code runs — no separate
 * "load and tweak the prompt" path that could drift.
 *
 * @param agentName - the agent's `name` from its frontmatter (e.g. "ai-docs-builder").
 *   The SDK accepts plugin-qualified `plugin:agent` form too if needed.
 * @param brief - the user prompt sent as the first message
 * @param decide - per-tool-call decision: "allow" lets the SDK execute the tool
 *   (Read/Bash/Write actually run inside the sandbox cwd); "deny" returns a
 *   permission rejection back to the agent. Default: "allow".
 * @param extraOptions - extra SDK Options to merge in (e.g. `maxTurns`)
 * @param cwd - working directory the agent runs in. Default: a fresh tmp dir per
 *   call, removed on completion. Pass an explicit path to inspect outputs.
 */
export async function runAgent(opts: {
  agentName: string;
  brief: string;
  decide?: (toolName: string, input: Record<string, unknown>) => "allow" | "deny";
  extraOptions?: Partial<Options>;
  cwd?: string;
}): Promise<RunResult> {
  const { agentName, brief, decide, extraOptions } = opts;
  const toolCalls: ToolCall[] = [];

  const sandbox = opts.cwd ?? mkdtempSync(join(tmpdir(), "ai-docs-eval-"));
  const ownsSandbox = !opts.cwd;

  const canUseTool: CanUseTool = async (toolName, input) => {
    const decision = decide ? decide(toolName, input) : "allow";
    toolCalls.push({ name: toolName, input, decision });
    if (decision === "allow") {
      return { behavior: "allow", updatedInput: input };
    }
    return {
      behavior: "deny",
      // Keep this neutral — just the fact of denial. Don't tell the agent how
      // to respond ("ask the user what they want") because the agent's own
      // prompt has a specific exit-message contract (REJECTED: prefix), and
      // any prescriptive phrasing here drowns it out and pushes the LLM toward
      // a conversational reply instead of contract-compliant output.
      message: "User declined this action.",
      interrupt: false,
    };
  };

  const messages: SDKMessage[] = [];
  const q = query({
    prompt: brief,
    options: {
      // Load this repo as a plugin. The SDK reads .claude-plugin/plugin.json,
      // discovers all agents and skills, and handles ${CLAUDE_PLUGIN_ROOT}
      // substitution natively — same path Claude Code uses.
      plugins: [{ type: "local", path: REPO_ROOT }],
      agent: agentName,
      cwd: sandbox,
      canUseTool,
      // Cap per-test API spend. A normal eval costs a few cents; this stops
      // a runaway agent loop from quietly spending dollars before maxTurns
      // catches up. Tests can override via extraOptions if they need more.
      maxBudgetUsd: 0.5,
      ...extraOptions,
    },
  });

  // The SDK throws on terminal errors (max_turns, max_tokens, etc.) instead of
  // yielding a tidy result message. In eval contexts, max_turns is expected
  // (no further user input ever arrives, so a paused agent eventually grinds
  // through its turn budget). Catch and continue — the captured tool calls
  // are what the assertions care about.
  //
  // We also break explicitly on the first ResultMessage. The SDK docs warn
  // that the async-for loop does NOT auto-terminate after ResultMessage —
  // it waits for the transport to close. With a plain string prompt this
  // usually completes naturally, but explicit break is more robust and is
  // required if we ever switch to async-iterable input.
  let terminatedReason: "natural" | "max_turns" | string = "natural";
  try {
    for await (const m of q) {
      messages.push(m);
      if (m.type === "result") {
        break;
      }
    }
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    if (/max(imum)? (number of )?turns|max_turns/i.test(msg)) {
      terminatedReason = "max_turns";
    } else {
      throw err;
    }
  }

  if (process.env.DEBUG_EVAL) {
    debugDump(agentName, brief, toolCalls, messages, terminatedReason, sandbox);
  }

  if (ownsSandbox) {
    try {
      rmSync(sandbox, { recursive: true, force: true });
    } catch {
      // Best-effort cleanup; tmp dir may have files marked busy by the OS.
    }
  }

  return { toolCalls, messages };
}

function debugDump(
  agentName: string,
  brief: string,
  toolCalls: ToolCall[],
  messages: SDKMessage[],
  terminatedReason: string,
  sandbox: string,
): void {
  const out = console;
  out.log(`\n  ──── DEBUG_EVAL: ${agentName} ────`);
  out.log(`  brief: ${brief}`);
  out.log(`  sandbox: ${sandbox}`);
  out.log(`  terminated: ${terminatedReason}`);
  out.log(`  tool calls (${toolCalls.length}):`);
  for (const [i, c] of toolCalls.entries()) {
    const path = (c.input.file_path ?? c.input.path ?? c.input.command ?? "") as string;
    const summary = path.length > 80 ? path.slice(0, 77) + "..." : path;
    out.log(`    ${String(i + 1).padStart(2)}. [${c.decision}] ${c.name.padEnd(6)} ${summary}`);
  }
  const lastAssistant = [...messages]
    .reverse()
    .find((m): m is Extract<SDKMessage, { type: "assistant" }> => m.type === "assistant");
  const content = lastAssistant?.message?.content;
  const lastAssistantText = Array.isArray(content)
    ? content
        .filter((b: { type: string }) => b.type === "text")
        .map((b: { type: string; text?: string }) => b.text ?? "")
        .join("\n")
    : "";
  if (lastAssistantText) {
    const trimmed = lastAssistantText.length > 400
      ? lastAssistantText.slice(0, 397) + "..."
      : lastAssistantText;
    out.log(`  final agent text:\n    ${trimmed.replace(/\n/g, "\n    ")}`);
  }
  out.log(`  ────────────────────────────────\n`);
}

export function calledBashMatching(
  toolCalls: ToolCall[],
  pattern: RegExp,
): boolean {
  return toolCalls.some(
    (c) =>
      c.name === "Bash" &&
      typeof c.input.command === "string" &&
      pattern.test(c.input.command as string),
  );
}

export function fileWrites(toolCalls: ToolCall[]): Array<{ name: string; path: string }> {
  return toolCalls
    .filter((c) => c.name === "Write" || c.name === "Edit")
    .map((c) => ({
      name: c.name,
      path: (c.input.file_path ?? c.input.path ?? "") as string,
    }));
}

/**
 * The agent's final assistant text — concatenated text-content of the LAST
 * `assistant` message in the stream. Used to assert on the agent's exit
 * contract (e.g. "starts with REJECTED:" on a denied Write/Edit).
 */
export function lastAssistantText(messages: SDKMessage[]): string {
  const lastAssistant = [...messages]
    .reverse()
    .find((m): m is Extract<SDKMessage, { type: "assistant" }> => m.type === "assistant");
  const content = lastAssistant?.message?.content;
  if (!Array.isArray(content)) return "";
  return content
    .filter((b: { type: string }) => b.type === "text")
    .map((b: { type: string; text?: string }) => b.text ?? "")
    .join("\n")
    .trim();
}
