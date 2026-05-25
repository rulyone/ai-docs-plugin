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

@test "unpublish/SKILL.md uses --target syntax for delete.sh (not --path/--sha)" {
  # Why: delete.sh was rewritten to use the Git Trees API for atomic
  # multi-file deletes (one commit, one Pages build, one 404 window). The
  # skill body MUST call it with bundled --target <path> args; the legacy
  # --path / --sha per-file flags would exit 2 with "unknown arg" and also
  # defeat the bundling design (one commit per file). A revert to the
  # per-file shape is the most likely class of drift here. (Earlier
  # iterations accepted --target <path>:<sha>; the :sha suffix was dropped
  # once we confirmed the Trees API marks deletions via sha:null in the new
  # tree and doesn't require the pre-delete SHA.)
  local skill="$REPO_ROOT/skills/unpublish/SKILL.md"
  [ -f "$skill" ] || { echo "missing $skill" >&2; return 1; }

  # Positive: the skill must call delete.sh with --target somewhere.
  if ! grep -qE 'delete\.sh[^`]*--target' "$skill" && ! awk '/delete\.sh/,/^$/' "$skill" | grep -qE -- '--target'; then
    echo "unpublish/SKILL.md does not call delete.sh with --target" >&2
    grep -nE 'delete\.sh' "$skill" | head -3 >&2
    return 1
  fi

  # Negative: the skill must NOT use --path or --sha as flags to delete.sh.
  if grep -nE 'delete\.sh[^`]*--(path|sha)\b' "$skill"; then
    echo "unpublish/SKILL.md still uses legacy --path/--sha for delete.sh" >&2
    return 1
  fi
}

@test "publish/SKILL.md uses --pair syntax for publish.sh (not --src/--dest)" {
  # Why: publish.sh was rewritten to use the Git Trees API for atomic
  # md+html commits. The skill body MUST call it with --pair <src>:<dest>;
  # the legacy --src / --dest flags would exit 2 with "unknown arg". A
  # well-meaning revert of the prompt back to per-file invocations is the
  # most likely class of drift here, and it would silently break every
  # publish run. Static check catches it cheaply.
  local skill="$REPO_ROOT/skills/publish/SKILL.md"
  [ -f "$skill" ] || { echo "missing $skill" >&2; return 1; }

  # Positive: the skill must call publish.sh with --pair somewhere. The
  # invocation may span lines (multi-line shell block), so accept either a
  # same-line or windowed match.
  if ! grep -qE 'publish\.sh[^`]*--pair' "$skill" && ! awk '/publish\.sh/,/^$/' "$skill" | grep -qE -- '--pair'; then
    echo "publish/SKILL.md does not call publish.sh with --pair" >&2
    grep -nE 'publish\.sh' "$skill" | head -3 >&2
    return 1
  fi

  # Negative: the skill must NOT reference --src or --dest as flags to
  # publish.sh.
  if grep -nE 'publish\.sh[^`]*--(src|dest)\b' "$skill"; then
    echo "publish/SKILL.md still uses legacy --src/--dest for publish.sh" >&2
    return 1
  fi
}

@test "publish/SKILL.md declares main-thread orchestration contract" {
  # Why: post-B3, the publisher subagent is gone. publish/SKILL.md drives
  # every phase from main thread directly. After the batched-publish
  # follow-up, Phase E lands every slug's pairs in ONE publish.sh call.
  # The tokens pinned here are the load-bearing contract bits — a
  # careless refactor that drops them would either silently reintroduce
  # the per-slug subagent dispatch (~16k-per-dispatch tax B3 removed) or
  # split the bundle back into N calls (re-opening the PATCH-ref race).
  local skill="$REPO_ROOT/skills/publish/SKILL.md"
  [ -f "$skill" ] || { echo "missing $skill" >&2; return 1; }

  local missing=""
  for token in "main thread" "needs_confirm" "stale_paths" "bundled" "find-remote.sh"; do
    if ! grep -qF "$token" "$skill"; then
      missing="$missing $token"
    fi
  done
  if [ -n "$missing" ]; then
    echo "publish/SKILL.md missing required contract tokens:$missing" >&2
    return 1
  fi

  # Negative: must NOT dispatch a publisher subagent.
  if grep -qE 'subagent_type:.*ai-docs-publisher' "$skill"; then
    echo "publish/SKILL.md still dispatches the (removed) ai-docs-publisher subagent" >&2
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

@test "build-pandoc.sh wires the mermaid preprocessor" {
  # Why: build-pandoc.sh must invoke render-mermaid-inline.sh on inputs
  # that contain ```mermaid fences, otherwise pandoc emits
  # <pre class="mermaid"><code>…</code></pre> and the diagram appears as
  # raw text. Static check catches a regression that would otherwise
  # only surface when a user tries a report with a diagram.
  local script="$REPO_ROOT/skills/create/scripts/build-pandoc.sh"
  [ -f "$script" ]
  if ! grep -qE 'render-mermaid-inline\.sh' "$script"; then
    echo "build-pandoc.sh does not invoke render-mermaid-inline.sh" >&2
    return 1
  fi
  if ! grep -qE -- '--profile[[:space:]]+report' "$script"; then
    echo "build-pandoc.sh invokes render-mermaid-inline.sh without --profile report" >&2
    return 1
  fi
}

@test "build-marp.sh passes --profile deck to the preprocessor" {
  # Why: deck rendering relies on the 1100×480 px caps. The default in
  # render-mermaid-inline.sh is deck today, but pinning the flag at the
  # call site prevents a silent break if that default ever flips.
  local script="$REPO_ROOT/skills/create/scripts/build-marp.sh"
  [ -f "$script" ]
  if ! grep -qE 'render-mermaid-inline\.sh' "$script"; then
    echo "build-marp.sh does not invoke render-mermaid-inline.sh" >&2
    return 1
  fi
  if ! grep -qE -- '--profile[[:space:]]+deck' "$script"; then
    echo "build-marp.sh invokes render-mermaid-inline.sh without --profile deck" >&2
    return 1
  fi
}

@test "ai-docs-builder.md describes mermaid pre-render for general HTML" {
  # Why: general HTML is hand-authored — the build script can't render
  # mermaid on the agent's behalf. The agent must run render-mermaid-
  # inline.sh and splice the SVG chunks into the .html. If this
  # instruction is lost, general-HTML mermaid silently breaks again.
  local agent="$REPO_ROOT/agents/ai-docs-builder.md"
  [ -f "$agent" ]
  if ! grep -qE 'render-mermaid-inline\.sh.+--profile[[:space:]]+general' "$agent"; then
    echo "ai-docs-builder.md doesn't describe the general-HTML mermaid pre-render step" >&2
    return 1
  fi
}

@test "pandoc-reports.md and general-html.md document mermaid handling" {
  # Why: silent recipes were the original symptom — users authored a
  # mermaid block expecting it to render and got raw text instead. The
  # recipes must point at the build pipeline so that gap is visible to
  # any reader (human or LLM) BEFORE they hit the bug.
  local pandoc_recipe="$REPO_ROOT/skills/create/recipes/pandoc-reports.md"
  local general_recipe="$REPO_ROOT/skills/create/recipes/general-html.md"
  if ! grep -qE -i 'mermaid' "$pandoc_recipe"; then
    echo "pandoc-reports.md has no mermaid documentation" >&2
    return 1
  fi
  if ! grep -qE -i 'mermaid' "$general_recipe"; then
    echo "general-html.md has no mermaid documentation" >&2
    return 1
  fi
}

@test "every themes/<slug>.md has a matching themes/<slug>.css" {
  # Why: apply-theme.sh looks up themes by `themes/<slug>.css`, but the user-
  # facing list-themes.sh and SKILL.md descriptions walk `themes/<slug>.md`.
  # A theme advertised in the .md catalog but missing its .css would surface
  # as "unknown theme" when the user picks it. Pin the pair-coupling.
  local themes_dir="$REPO_ROOT/skills/theme/themes"
  [ -d "$themes_dir" ] || skip "no theme skill installed"

  local missing=""
  for md in "$themes_dir"/*.md; do
    [ -f "$md" ] || continue
    local slug; slug="$(basename "$md" .md)"
    if [ ! -f "$themes_dir/$slug.css" ]; then
      missing="$missing $slug"
    fi
  done
  for css in "$themes_dir"/*.css; do
    [ -f "$css" ] || continue
    local slug; slug="$(basename "$css" .css)"
    if [ ! -f "$themes_dir/$slug.md" ]; then
      missing="$missing $slug(.css orphan)"
    fi
  done
  if [ -n "$missing" ]; then
    echo "theme .md/.css pair coupling broken for:$missing" >&2
    return 1
  fi
}

@test "every themes/<slug>.css declares the required theme + mermaid tokens" {
  # Why: the shared mermaid-overrides.css.tpl uses var(--theme-*) and
  # var(--mermaid-section-N) tokens. A theme that forgets one of these tokens
  # ships with broken mermaid overrides (the var() falls back to its default,
  # usually browser-black/white, which clashes with the theme palette).
  # Pinning the canonical token list catches this before a manual smoke.
  local themes_dir="$REPO_ROOT/skills/theme/themes"
  [ -d "$themes_dir" ] || skip "no theme skill installed"

  local required="--theme-bg --theme-fg --theme-accent --theme-muted --theme-rule --theme-code-bg --mermaid-section-1 --mermaid-section-2 --mermaid-section-3 --mermaid-section-4"

  local bad=""
  for css in "$themes_dir"/*.css; do
    [ -f "$css" ] || continue
    local slug; slug="$(basename "$css" .css)"
    for tok in $required; do
      if ! grep -qF -- "$tok:" "$css"; then
        bad="$bad
  $slug missing $tok"
      fi
    done
  done
  if [ -n "$bad" ]; then
    echo "theme(s) missing required CSS custom properties:" >&2
    echo "$bad" >&2
    return 1
  fi
}

@test "theme SKILL.md description names every theme slug" {
  # Why: Claude Code's skill loader keyword-matches on description (per the
  # same study cited in the create-skill description test). If theme/SKILL.md
  # advertises only "themes" generically, prompts like "apply forest-canopy"
  # silently miss the skill. Force the description to enumerate every slug.
  local skill="$REPO_ROOT/skills/theme/SKILL.md"
  [ -f "$skill" ] || skip "no theme skill installed"

  local desc
  desc="$(awk '
    BEGIN { c=0 }
    /^---$/ { c++; if (c==2) exit; next }
    c==1 && /^description:/ { sub(/^description:[[:space:]]*/, ""); print }
  ' "$skill")"
  [ -n "$desc" ] || { echo "no description: in theme/SKILL.md frontmatter" >&2; return 1; }

  local themes_dir="$REPO_ROOT/skills/theme/themes"
  local missing=""
  for md in "$themes_dir"/*.md; do
    [ -f "$md" ] || continue
    local slug; slug="$(basename "$md" .md)"
    if ! printf '%s' "$desc" | grep -qF -- "$slug"; then
      missing="$missing $slug"
    fi
  done
  if [ -n "$missing" ]; then
    echo "theme/SKILL.md description does not mention slug(s):$missing" >&2
    echo "Current description: $desc" >&2
    return 1
  fi
}

@test "theme shared mermaid override template targets the load-bearing selectors" {
  # Why: mmdc embeds <style> rules inside each <svg> with #my-svg !important.
  # Our shared template beats them via `section svg#my-svg` (specificity bump)
  # + !important. If a refactor accidentally drops the section/body prefix or
  # the #my-svg id, the override loses specificity and the diagrams revert to
  # mmdc's default palette while the rest of the deck recolors. The bug is
  # visible only in browser smoke tests — pin the contract here.
  local tpl="$REPO_ROOT/skills/theme/templates/mermaid-overrides.css.tpl"
  [ -f "$tpl" ] || skip "no theme skill installed"

  # Must target #my-svg (mmdc's default svg id) AND use section/body ancestor.
  grep -q 'section svg#my-svg' "$tpl" || { echo "template missing 'section svg#my-svg' selector" >&2; return 1; }
  grep -q 'body svg#my-svg' "$tpl" || { echo "template missing 'body svg#my-svg' selector — general/report HTML won't theme" >&2; return 1; }
  # Must include !important on at least the node fill selector.
  grep -qE 'fill:[[:space:]]*var\(--theme-bg\)[[:space:]]*!important' "$tpl" \
    || { echo "template missing !important on --theme-bg fill — specificity won't beat mmdc" >&2; return 1; }
  # Sequence diagrams use inline fill= attrs; class selector + !important is
  # what beats them. Verify rect.actor is targeted.
  grep -q 'rect.actor' "$tpl" || { echo "template missing rect.actor selector — sequence diagrams won't theme" >&2; return 1; }
}
