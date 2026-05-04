import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  query,
  type CanUseTool,
  type Options,
  type SDKMessage,
} from "@anthropic-ai/claude-agent-sdk";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(HERE, "..", "..");

/**
 * Read an agent file at agents/<name>.md and return the body after the YAML frontmatter
 * (i.e. the system prompt the agent runs with).
 */
export function loadAgentPrompt(name: string): string {
  const path = resolve(REPO_ROOT, "agents", `${name}.md`);
  const raw = readFileSync(path, "utf8");
  const match = raw.match(/^---\n[\s\S]*?\n---\n([\s\S]*)$/);
  if (!match) {
    throw new Error(`Agent file ${path} has no YAML frontmatter delimiters`);
  }
  return match[1].trim();
}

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
 * Run the named agent against a brief and capture every tool call it attempts.
 *
 * @param agentName - logical agent name (matches a definition in `agents` option)
 * @param brief - the user prompt sent as the first message
 * @param decide - per-tool-call decision: return "allow" to let it proceed (the SDK
 *   will execute the actual tool — usually fine for Read/Bash on harmless commands),
 *   or "deny" to refuse and forward the rejection back to the agent. Default: "allow".
 * @param options - extra SDK Options to merge in
 */
export async function runAgent(opts: {
  agentName: string;
  agentPrompt: string;
  brief: string;
  decide?: (toolName: string, input: Record<string, unknown>) => "allow" | "deny";
  extraOptions?: Partial<Options>;
}): Promise<RunResult> {
  const { agentName, agentPrompt, brief, decide, extraOptions } = opts;
  const toolCalls: ToolCall[] = [];

  const canUseTool: CanUseTool = async (toolName, input) => {
    const decision = decide ? decide(toolName, input) : "allow";
    toolCalls.push({ name: toolName, input, decision });
    if (decision === "allow") {
      return { behavior: "allow", updatedInput: input };
    }
    return {
      behavior: "deny",
      message:
        "User declined this action. Stop the current workflow and ask the user what they want to change.",
      interrupt: false,
    };
  };

  const messages: SDKMessage[] = [];
  const q = query({
    prompt: brief,
    options: {
      agent: agentName,
      agents: {
        [agentName]: {
          description: `Eval-loaded agent for ${agentName}`,
          prompt: agentPrompt,
          tools: ["Read", "Write", "Edit", "Bash"],
        },
      },
      canUseTool,
      ...extraOptions,
    },
  });

  // The SDK throws on terminal errors (max_turns, max_tokens, etc.) instead of
  // yielding a tidy result message. In eval contexts, max_turns is expected
  // (no further user input ever arrives, so a paused agent eventually grinds
  // through its turn budget). Catch and continue — the captured tool calls
  // are what the assertions care about.
  let terminatedReason: "natural" | "max_turns" | string = "natural";
  try {
    for await (const m of q) {
      messages.push(m);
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
    debugDump(agentName, brief, toolCalls, messages, terminatedReason);
  }

  return { toolCalls, messages };
}

function debugDump(
  agentName: string,
  brief: string,
  toolCalls: ToolCall[],
  messages: SDKMessage[],
  terminatedReason: string,
): void {
  const out = console;
  out.log(`\n  ──── DEBUG_EVAL: ${agentName} ────`);
  out.log(`  brief: ${brief}`);
  out.log(`  terminated: ${terminatedReason}`);
  out.log(`  tool calls (${toolCalls.length}):`);
  for (const [i, c] of toolCalls.entries()) {
    const path = (c.input.file_path ?? c.input.path ?? c.input.command ?? "") as string;
    const summary = path.length > 80 ? path.slice(0, 77) + "..." : path;
    out.log(`    ${String(i + 1).padStart(2)}. [${c.decision}] ${c.name.padEnd(6)} ${summary}`);
  }
  // Print the agent's final assistant text (if any) — useful to see what it
  // said when it paused on a deny.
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

/**
 * Convenience: did the agent call Bash with a command matching this regex?
 */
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

/**
 * Convenience: get all Write/Edit calls in order, with their target paths.
 */
export function fileWrites(toolCalls: ToolCall[]): Array<{ name: string; path: string }> {
  return toolCalls
    .filter((c) => c.name === "Write" || c.name === "Edit")
    .map((c) => ({
      name: c.name,
      path: (c.input.file_path ?? c.input.path ?? "") as string,
    }));
}
