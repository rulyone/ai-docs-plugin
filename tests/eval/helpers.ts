import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  query,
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
 * Load a plugin agent's definition for use as the main-thread agent.
 *
 * Workaround for an SDK gap: `Options.agent` doesn't resolve names from the
 * plugin registry (despite the JSDoc claim that it's "equivalent to the
 * `--agent` CLI flag"). Plugin agents are registered as subagent candidates
 * for the `Agent` tool only. To run a plugin agent as the main thread, we have
 * to re-declare it inline via `agents:` AND set `agent:` to the same key.
 *
 * Repro and SDK issue: see sdk-issue-draft.md + repro.mjs / workaround.mjs at
 * the repo root.
 *
 * Usage:
 *
 *   const builder = loadPluginAgentForMainThread("ai-docs-builder");
 *   await runAgent({
 *     agentName: "ai-docs-builder",
 *     brief: "...",
 *     extraOptions: {
 *       agents: { "ai-docs-builder": builder },
 *       agent:  "ai-docs-builder",
 *     },
 *   });
 *
 * Without this, `runAgent` exercises the realistic main-Claude → create-skill
 * → builder-subagent path. With this, the builder is the main thread —
 * useful for isolated tests that need to assert on the builder's behavior
 * without orchestrator noise (e.g. Case 7 in regression-cases.md).
 */
export function loadPluginAgentForMainThread(name: string): {
  description: string;
  prompt: string;
  model: "inherit";
} {
  const file = readFileSync(resolve(REPO_ROOT, "agents", `${name}.md`), "utf8");
  const m = file.match(/^---\n([\s\S]*?)\n---\n([\s\S]*)$/);
  if (!m) throw new Error(`agent file ${name}.md has no frontmatter`);
  const description = m[1].match(/^description:\s*(.+)$/m)?.[1] ?? "";
  const prompt = m[2].replace(/\$\{CLAUDE_PLUGIN_ROOT\}/g, REPO_ROOT);
  return { description, prompt, model: "inherit" };
}

/**
 * Run one of the plugin's agents against a brief and capture every tool call it
 * attempts.
 *
 * The plugin is loaded natively via the SDK's `plugins` option (`{ type: 'local',
 * path: REPO_ROOT }`). The SDK reads `.claude-plugin/plugin.json`, registers all
 * agents/skills, and handles `${CLAUDE_PLUGIN_ROOT}` substitution natively. The
 * agent file on disk is the same file Claude Code runs.
 *
 * Note: the SDK's `agent` option resolves names from the `agents:` parameter
 * (programmatic) or `.claude/agents/` (filesystem). Plugin-loaded agents from
 * a plugin's `agents/` directory are registered as subagent candidates for the
 * `Agent` tool — NOT as candidates for the main-thread `agent` field — so
 * passing a plugin agent name silently falls back to default Claude. Effective
 * execution path is therefore: main agent → Skill (load `ai-docs:create`) →
 * Agent (dispatch `ai-docs:ai-docs-builder` subagent) → builder does the work.
 * That's the real user journey; assertions just need to capture both parent
 * and subagent tool calls. To test the builder in true isolation, define it
 * inline via `agents: { ... }` AND set `agent:` to the same key — see the
 * F1 follow-up.
 *
 * Capture mechanism: PreToolUse hooks (NOT `canUseTool`). The `canUseTool`
 * callback is consulted only for some tool calls in default permission mode
 * (the SDK auto-approves most cwd-scoped file ops without it). PreToolUse
 * hooks fire deterministically for every tool call from both parent and
 * subagent, and can also return `permissionDecision: "deny"` to stop the
 * agent — same effect as `canUseTool` deny.
 *
 * @param agentName - the agent's `name` from frontmatter or plugin-qualified
 *   form. Currently unused by the SDK in this configuration but kept for
 *   forward-compatibility and documentation.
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

  const messages: SDKMessage[] = [];
  const q = query({
    prompt: brief,
    options: {
      plugins: [{ type: "local", path: REPO_ROOT }],
      agent: agentName,
      cwd: sandbox,
      hooks: {
        PreToolUse: [
          {
            hooks: [
              async (input) => {
                if (input.hook_event_name !== "PreToolUse") return {};
                const toolName = (input as { tool_name: string }).tool_name;
                const toolInput = (input as { tool_input: unknown }) .tool_input as Record<string, unknown>;
                const decision = decide ? decide(toolName, toolInput) : "allow";
                toolCalls.push({ name: toolName, input: toolInput, decision });
                return {
                  hookSpecificOutput: {
                    hookEventName: "PreToolUse" as const,
                    permissionDecision: decision === "deny" ? ("deny" as const) : ("allow" as const),
                    permissionDecisionReason: decision === "deny" ? "User declined this action." : undefined,
                  },
                };
              },
            ],
          },
        ],
      },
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

  const toolUseById = new Map<string, { name: string; input: Record<string, unknown> }>();
  const toolResultById = new Map<string, { content: string; isError: boolean }>();
  for (const m of messages) {
    if (m.type === "assistant" && Array.isArray(m.message?.content)) {
      for (const b of m.message.content as Array<Record<string, unknown>>) {
        if (b.type === "tool_use" && typeof b.id === "string") {
          toolUseById.set(b.id, {
            name: (b.name as string) ?? "",
            input: (b.input as Record<string, unknown>) ?? {},
          });
        }
      }
    }
    if (m.type === "user" && Array.isArray(m.message?.content)) {
      for (const b of m.message.content as Array<Record<string, unknown>>) {
        if (b.type === "tool_result" && typeof b.tool_use_id === "string") {
          let txt = "";
          const c = b.content as unknown;
          if (typeof c === "string") txt = c;
          else if (Array.isArray(c)) {
            txt = c
              .map((p) => (typeof p === "object" && p && "text" in p ? String((p as Record<string, unknown>).text ?? "") : ""))
              .join("\n");
          }
          toolResultById.set(b.tool_use_id, {
            content: txt,
            isError: b.is_error === true,
          });
        }
      }
    }
  }

  out.log(`  tool calls (${toolCalls.length}):`);
  let idx = 0;
  for (const [id, use] of toolUseById.entries()) {
    idx++;
    const trunc = (s: string, n = 120) => (s.length > n ? s.slice(0, n - 3) + "..." : s);
    const fields: string[] = [];
    if (typeof use.input.file_path === "string") fields.push(`path=${use.input.file_path}`);
    if (typeof use.input.command === "string") fields.push(`cmd=${trunc(use.input.command as string, 80)}`);
    if (typeof use.input.old_string === "string") fields.push(`old=${JSON.stringify(trunc(use.input.old_string as string, 60))}`);
    if (typeof use.input.new_string === "string") fields.push(`new=${JSON.stringify(trunc(use.input.new_string as string, 60))}`);
    if (typeof use.input.content === "string") fields.push(`content_len=${(use.input.content as string).length}`);
    out.log(`    ${String(idx).padStart(2)}. ${use.name.padEnd(6)} ${fields.join(" ")}`);
    const res = toolResultById.get(id);
    if (res) {
      const tag = res.isError ? "ERR" : " OK";
      out.log(`        └─ [${tag}] ${trunc(res.content, 200).replace(/\n/g, "\\n")}`);
    } else {
      out.log(`        └─ (no tool_result captured)`);
    }
  }

  try {
    const entries = readdirSync(sandbox);
    if (entries.length) {
      out.log(`  sandbox state:`);
      for (const name of entries) {
        const p = join(sandbox, name);
        const st = statSync(p);
        if (st.isFile()) {
          const body = readFileSync(p, "utf8");
          out.log(`    - ${name}  (${st.size}B)`);
          const head = body.split("\n").slice(0, 4).join("\\n");
          out.log(`        head: ${head}`);
        } else {
          out.log(`    - ${name}/  (dir)`);
        }
      }
    }
  } catch {
    /* sandbox already gone */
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
