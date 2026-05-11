#!/usr/bin/env bats
# Plugin-level integrity checks. Static, fast, deterministic — run on every CI tick.
#
# Catches the kind of drift that only surfaces at runtime in Claude Code (where
# the manual smoke test would otherwise be the first signal of breakage).

load helpers

setup() {
  # BATS_TEST_DIRNAME is set per-test by bats to the directory of this file.
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export REPO_ROOT
}

# Extract the plugin name from .claude-plugin/plugin.json without depending on jq.
plugin_name() {
  grep -E '"name":[[:space:]]*"[^"]+"' "$REPO_ROOT/.claude-plugin/plugin.json" \
    | head -1 \
    | sed -E 's/.*"name":[[:space:]]*"([^"]+)".*/\1/'
}

# Print every `name:` value declared in agents/*.md frontmatter, one per line.
declared_agent_names() {
  local f
  for f in "$REPO_ROOT"/agents/*.md; do
    [ -f "$f" ] || continue
    awk '
      BEGIN { c=0 }
      /^---$/ { c++; if (c==2) exit; next }
      c==1 && /^name:/ { sub(/^name:[[:space:]]*/, ""); print; exit }
    ' "$f"
  done
}

# Print every `subagent_type: "..."` value declared in skills/*/SKILL.md, one per line.
declared_subagent_types() {
  grep -hE '^[[:space:]]*subagent_type:[[:space:]]*"' "$REPO_ROOT"/skills/*/SKILL.md 2>/dev/null \
    | sed -E 's/.*subagent_type:[[:space:]]*"([^"]+)".*/\1/'
}

# Print every `name:` value declared in skills/*/SKILL.md frontmatter, one per line.
declared_skill_names() {
  local f
  for f in "$REPO_ROOT"/skills/*/SKILL.md; do
    [ -f "$f" ] || continue
    awk '
      BEGIN { c=0 }
      /^---$/ { c++; if (c==2) exit; next }
      c==1 && /^name:/ { sub(/^name:[[:space:]]*/, ""); print; exit }
    ' "$f"
  done
}

# Print every entry in any `skills:` list found in agents/*.md frontmatter, one
# per line (e.g. "ai-docs:mermaid"). The awk parser tracks frontmatter
# boundaries (--- delimiters) and the start/end of the skills: block (any line
# starting with a non-whitespace character ends the block).
declared_agent_skill_refs() {
  local f
  for f in "$REPO_ROOT"/agents/*.md; do
    [ -f "$f" ] || continue
    awk '
      BEGIN { c=0; in_skills=0 }
      /^---$/ { c++; if (c==2) exit; next }
      c==1 && /^skills:[[:space:]]*$/ { in_skills=1; next }
      c==1 && /^[A-Za-z]/ { in_skills=0 }
      c==1 && in_skills && /^[[:space:]]*-[[:space:]]/ {
        sub(/^[[:space:]]*-[[:space:]]+/, "")
        print
      }
    ' "$f"
  done
}

@test "plugin.json declares a non-empty name" {
  run plugin_name
  [ "$status" -eq 0 ]
  [ -n "$output" ]
}

@test "SKILL.md subagent_type values are plugin-qualified (e.g. ai-docs:agent-name)" {
  # Why: Claude Code's Task tool registers plugin agents only under their
  # qualified `<plugin>:<agent>` form to prevent collisions across installed
  # plugins. A bare name like `ai-docs-builder` resolves in the Agent SDK
  # (which knows the plugin from its `plugins` option) but fails at runtime
  # in Claude Code with "Agent type 'ai-docs-builder' not found".
  local prefix
  prefix="$(plugin_name):"

  local all
  all="$(declared_subagent_types)"
  [ -n "$all" ] || skip "no subagent_type references in any SKILL.md"

  local bad=""
  while IFS= read -r val; do
    [ -z "$val" ] && continue
    case "$val" in
      "$prefix"*) : ;;
      *) bad="$bad
  $val" ;;
    esac
  done <<< "$all"

  if [ -n "$bad" ]; then
    echo "Bare or wrong-prefix subagent_type value(s) found (expected prefix '$prefix'):" >&2
    echo "$bad" >&2
    return 1
  fi
}

@test "SKILL.md subagent_type values reference an agent that exists in agents/" {
  local agents
  agents="$(declared_agent_names)"
  [ -n "$agents" ] || skip "no agents declared"

  local all
  all="$(declared_subagent_types)"
  [ -n "$all" ] || skip "no subagent_type references in any SKILL.md"

  local missing=""
  while IFS= read -r val; do
    [ -z "$val" ] && continue
    # Strip the optional "<plugin>:" prefix to get the agent's bare name.
    local short="${val#*:}"
    # Look for an exact match in the declared agent names.
    if ! printf '%s\n' "$agents" | grep -qx "$short"; then
      missing="$missing
  $val (looking for '$short')"
    fi
  done <<< "$all"

  if [ -n "$missing" ]; then
    echo "subagent_type references unknown agent(s):" >&2
    echo "$missing" >&2
    echo "" >&2
    echo "Declared agents:" >&2
    echo "$agents" | sed 's/^/  /' >&2
    return 1
  fi
}

@test "create skill description lists both creation AND iteration trigger verbs" {
  # Why: Claude Code's skill loader uses keyword matching at the activation
  # layer (per Scott Spence's "Claude Code skills 84→100% activation" study).
  # If SKILL.md's description omits iteration verbs, prompts like "edit the
  # X diagram", "remove the Y section", "update the Z plan" silently miss
  # the skill — the orchestrator falls back to ad-hoc handling and the
  # agent's iteration workflow becomes unreachable. This was a real
  # regression we fixed; the test pins the description so it can't slip
  # back into creation-only.
  local desc
  desc="$(awk '
    BEGIN { c=0 }
    /^---$/ { c++; if (c==2) exit; next }
    c==1 && /^description:/ { sub(/^description:[[:space:]]*/, ""); print }
  ' "$REPO_ROOT/skills/create/SKILL.md")"
  [ -n "$desc" ] || { echo "no description: in skills/create/SKILL.md frontmatter" >&2; return 1; }

  # Creation verbs (representative subset — we only assert a few must be
  # present, not that all are listed).
  local missing_creation=""
  for verb in create build draft write make generate; do
    if ! printf '%s' "$desc" | grep -qiE "[\"' ]${verb}[\"' ,)]"; then
      missing_creation="$missing_creation $verb"
    fi
  done

  # Iteration verbs — these are the ones the regression dropped. Assert at
  # least the four most common are present so a reordering or rephrase that
  # accidentally drops them gets caught.
  local missing_iteration=""
  for verb in edit update modify change; do
    if ! printf '%s' "$desc" | grep -qiE "[\"' ]${verb}[\"' ,)]"; then
      missing_iteration="$missing_iteration $verb"
    fi
  done

  if [ -n "$missing_creation" ] || [ -n "$missing_iteration" ]; then
    echo "skills/create/SKILL.md description is missing trigger verbs:" >&2
    [ -n "$missing_creation" ] && echo "  creation:$missing_creation" >&2
    [ -n "$missing_iteration" ] && echo "  iteration:$missing_iteration" >&2
    echo "" >&2
    echo "Current description:" >&2
    echo "  $desc" >&2
    return 1
  fi
}

@test "agent frontmatter skills: entries reference an existing skill" {
  # Why: subagents preload sibling skills via a `skills:` list in their
  # frontmatter (per https://code.claude.com/docs/en/sub-agents.md). A typo
  # in that list — or referencing a skill we removed — silently no-ops at
  # runtime: the subagent just doesn't get the preloaded content. The bug
  # only surfaces in manual smoke tests when the diagram (or whatever the
  # missing skill provides) is wrong. Static check catches it cheaply.
  local skills
  skills="$(declared_skill_names)"
  [ -n "$skills" ] || skip "no skills declared"

  local refs
  refs="$(declared_agent_skill_refs)"
  [ -n "$refs" ] || skip "no agent skill: references"

  local missing=""
  while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    # Strip the optional "<plugin>:" prefix to get the bare skill name.
    local short="${ref#*:}"
    if ! printf '%s\n' "$skills" | grep -qx "$short"; then
      missing="$missing
  $ref (looking for '$short')"
    fi
  done <<< "$refs"

  if [ -n "$missing" ]; then
    echo "Agent frontmatter skills: references unknown skill(s):" >&2
    echo "$missing" >&2
    echo "" >&2
    echo "Declared skills:" >&2
    echo "$skills" | sed 's/^/  /' >&2
    return 1
  fi
}

@test "every \${CLAUDE_PLUGIN_ROOT}/skills/.../scripts/*.sh reference in agents/ exists on disk" {
  # Why: agent prompts hard-reference plugin-internal script paths. If a
  # script is renamed, moved between skills, or deleted without updating the
  # prompt, the agent silently fails at runtime (the orchestrator dispatches
  # the agent, the agent calls the missing script, Bash returns 127, and the
  # user sees a vague stall). This was the exact failure mode of the live
  # trace where ai-docs-publisher.md referenced
  # `skills/publish/scripts/delete.sh` but the script lived under
  # `skills/unpublish/scripts/`. Static check catches it cheaply.
  local refs
  refs="$(grep -hoE '\$\{CLAUDE_PLUGIN_ROOT\}/skills/[A-Za-z0-9_-]+/scripts/[A-Za-z0-9_.-]+\.sh' \
    "$REPO_ROOT"/agents/*.md 2>/dev/null | sort -u)"
  [ -n "$refs" ] || skip "no \${CLAUDE_PLUGIN_ROOT}/skills/.../scripts/*.sh references"

  local missing=""
  while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    # Strip ${CLAUDE_PLUGIN_ROOT}/ to get a repo-relative path.
    local rel="${ref#\$\{CLAUDE_PLUGIN_ROOT\}/}"
    if [ ! -f "$REPO_ROOT/$rel" ]; then
      missing="$missing
  $ref (looking for $REPO_ROOT/$rel)"
    fi
  done <<< "$refs"

  if [ -n "$missing" ]; then
    echo "Agent prompt references script(s) that don't exist on disk:" >&2
    echo "$missing" >&2
    return 1
  fi
}

@test "ai-docs-publisher prompt uses --target syntax for delete.sh (not --path/--sha)" {
  # Why: delete.sh was rewritten to use the Git Trees API for atomic
  # multi-file deletes (one commit, one Pages build, one 404 window). The
  # agent prompt MUST call it with bundled --target <path> args; the legacy
  # --path / --sha per-file flags would exit 2 with "unknown arg" and also
  # defeat the bundling design (one commit per file). A revert to the
  # per-file shape is the most likely class of drift here. (Earlier
  # iterations accepted --target <path>:<sha>; the :sha suffix was dropped
  # once we confirmed the Trees API marks deletions via sha:null in the new
  # tree and doesn't require the pre-delete SHA.)
  local agent="$REPO_ROOT/agents/ai-docs-publisher.md"
  [ -f "$agent" ] || skip "publisher agent not present"

  # Positive: the prompt must call delete.sh with --target somewhere.
  if ! grep -qE 'delete\.sh[^`]*--target' "$agent"; then
    echo "publisher prompt does not call delete.sh with --target" >&2
    grep -nE 'delete\.sh' "$agent" | head -3 >&2
    return 1
  fi

  # Negative: the prompt must NOT use --path or --sha as flags to delete.sh
  # on a line that mentions delete.sh.
  if grep -nE 'delete\.sh[^`]*--(path|sha)\b' "$agent"; then
    echo "publisher prompt still uses legacy --path/--sha for delete.sh" >&2
    return 1
  fi
}

@test "ai-docs-publisher prompt uses --pair syntax for publish.sh (not --src/--dest)" {
  # Why: publish.sh was rewritten to use the Git Trees API for atomic
  # md+html commits. The agent prompt MUST call it with --pair <src>:<dest>;
  # the legacy --src / --dest flags would exit 2 with "unknown arg". A
  # well-meaning revert of the prompt back to per-file invocations is the
  # most likely class of drift here, and it would silently break every
  # publish run. Static check catches it cheaply.
  local agent="$REPO_ROOT/agents/ai-docs-publisher.md"
  [ -f "$agent" ] || skip "publisher agent not present"

  # Positive: the prompt must call publish.sh with --pair somewhere.
  if ! grep -qE 'publish\.sh[^`]*--pair' "$agent"; then
    echo "publisher prompt does not call publish.sh with --pair" >&2
    grep -nE 'publish\.sh' "$agent" | head -3 >&2
    return 1
  fi

  # Negative: the prompt must NOT reference --src or --dest as flags to
  # publish.sh anywhere on a line that mentions publish.sh.
  if grep -nE 'publish\.sh[^`]*--(src|dest)\b' "$agent"; then
    echo "publisher prompt still uses legacy --src/--dest for publish.sh" >&2
    return 1
  fi
}

@test "ai-docs-publisher prompt declares STAGE-based input contract" {
  # Why: F refactor moved user interaction to the skill main thread. The
  # publisher subagent now accepts STAGE=propose|commit and refuses to
  # commit destructive ops without explicit confirmation tokens
  # (PUBLIC_CONFIRMED, OVERWRITE_CONFIRMED, SLUG_CONFIRMED). A revert that
  # drops STAGE would silently re-engage the old multi-dispatch UI flow
  # and re-open the auto-mode-classifier denial we hit on the previous
  # subagent-owns-config-write design.
  #
  # Also pins the multi-value `needs_confirm` shape and the `stale_paths`
  # output line, both added so the orchestrator can fire combined gates
  # (public+overwrite) and surface legacy nested-path orphans without
  # improvising contract semantics in main.
  local agent="$REPO_ROOT/agents/ai-docs-publisher.md"
  [ -f "$agent" ] || skip "publisher agent not present"

  local missing=""
  for token in "STAGE" "propose" "commit" "PUBLIC_CONFIRMED" "SLUG_CONFIRMED" "Blocker" "stale_paths" "comma-separated"; do
    if ! grep -qF "$token" "$agent"; then
      missing="$missing $token"
    fi
  done
  if [ -n "$missing" ]; then
    echo "publisher prompt missing required STAGE-contract tokens:$missing" >&2
    return 1
  fi
}

@test "skills/askuser-protocol/SKILL.md exists, defines Blocker Report, and is preloaded by every agent" {
  # Why: canonical orchestrator/subagent boundary rule lives in one
  # skill, preloaded into every subagent via `skills:` frontmatter
  # (the same mechanism the builder uses for ai-docs:mermaid).
  # Removing this skill or dropping the preload would orphan agent
  # references and re-open the AskUserQuestion-in-subagent failure mode.
  local rule="$REPO_ROOT/skills/askuser-protocol/SKILL.md"
  [ -f "$rule" ] || { echo "missing $rule" >&2; return 1; }
  grep -qF "Blocker Report" "$rule" || { echo "askuser-protocol must define Blocker Report" >&2; return 1; }
  grep -qF "AskUserQuestion" "$rule" || { echo "askuser-protocol must mention AskUserQuestion" >&2; return 1; }
  grep -qE "^user-invocable:[[:space:]]*false" "$rule" || { echo "askuser-protocol must be user-invocable: false" >&2; return 1; }

  # Every agent in agents/ must preload it.
  local missing=""
  for agent in "$REPO_ROOT"/agents/*.md; do
    [ -f "$agent" ] || continue
    local name
    name="$(basename "$agent" .md)"
    if ! awk '
      BEGIN { c=0 }
      /^---$/ { c++; if (c==2) exit; next }
      c==1 && /ai-docs:askuser-protocol/ { found=1 }
      END { exit (found ? 0 : 1) }
    ' "$agent"; then
      missing="$missing $name"
    fi
  done
  if [ -n "$missing" ]; then
    echo "agents missing 'ai-docs:askuser-protocol' in skills: frontmatter:$missing" >&2
    return 1
  fi
}

@test "report.html template substitutes pandoc's \$header-includes\$ variable" {
  # Why: build-pandoc.sh passes --include-in-header=<tmp> with the inlined
  # report.css. Pandoc populates the $header-includes$ template variable
  # from that file. If the custom template doesn't substitute the variable,
  # pandoc silently drops the include and the rendered .html ships with no
  # styling (sidebar TOC collapses to a top-of-page list, body is unstyled).
  # We hit this exact bug post-CSS-inlining: the bats stub didn't model
  # template-variable substitution and gave false green. This static check
  # catches the regression cheaply.
  local tpl="$REPO_ROOT/skills/create/templates/report.html"
  [ -f "$tpl" ] || { echo "missing template: $tpl" >&2; return 1; }
  if ! grep -q '\$header-includes\$' "$tpl"; then
    echo "report.html must contain \$header-includes\$ for --include-in-header to work" >&2
    echo "current <head> block:" >&2
    awk '/<head>/,/<\/head>/' "$tpl" | sed 's/^/  /' >&2
    return 1
  fi
}
