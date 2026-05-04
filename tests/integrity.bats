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
