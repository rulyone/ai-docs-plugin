---
name: askuser-protocol
description: Orchestrator/subagent boundary for user interaction. AskUserQuestion confinement + Blocker Report contract. Preloaded by all ai-docs subagents via `skills:` frontmatter.
user-invocable: false
---

# askuser-protocol

## Hard rules (subagent)

- MUST NOT call `AskUserQuestion`.
- MUST NOT emit prose questions directed at the user.
- MUST NOT embed `AskUserQuestion` invocation syntax in the response body.
- MUST surface a Blocker Report when required input is missing from the dispatch prompt.

## Blocker Report format

Final response shape when missing input:

```
## Missing Inputs

| Parameter | Type | Expected Values | Rationale |
|-----------|------|-----------------|-----------|
| <name>    | <type> | <values>      | <why needed> |

**Blocker**: Cannot proceed without the above. Re-delegate with these values injected.
```

A Blocker Report is NOT a success and NOT a Refusal. It's a distinct output the orchestrator routes specifically.

## Output shapes (final message must be exactly one)

1. **Success** — opens with the success-line declared by the subagent's own contract (e.g. `Published:`, `Unpublished:`, `Proposal:`).
2. **Refusal** — opens with `Refusal:` + brief reason. Operation will not be retried with the same inputs.
3. **Blocker Report** — opens with `## Missing Inputs`. Orchestrator collects values + re-dispatches.
4. **Tool error verbatim** — wrapped script's stderr passed through. Orchestrator treats as Refusal unless context suggests retry.

Never emit a success opener when no operation ran. Never embed a user-directed question — surface a Blocker Report instead.

---

Pattern informed by [MoAI-ADK](https://github.com/modu-ai/moai-adk) (Apache 2.0). Paraphrased; no verbatim text reuse.
