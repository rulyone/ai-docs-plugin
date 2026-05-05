# `ai-docs` Plugin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the `ai-docs` Claude Code plugin defined in `docs/superpowers/specs/2026-05-03-ai-docs-creator-design.md` — five skills (`create`, `publish`, `unpublish`, `read`, `mermaid`), three agents, two hooks, all repo I/O via `gh api` (no local clone).

**Architecture:** Skills are auto-trigger front doors that dispatch agents. Agents own multi-step workflows with isolated context and tool allowlists. Bash scripts handle mechanics (`gh api`, `marp-cli`, `pandoc`). Hooks inject error-recovery context and validate written docs. The plugin manages the user's GitHub Pages content repo entirely through the GitHub Contents API; nothing is cloned to disk.

**Tech Stack:**
- Claude Code plugin format (`.claude-plugin/plugin.json`, `skills/`, `agents/`, `hooks/`)
- Bash (POSIX-leaning, `bash` shebangs explicit)
- `gh` CLI as the sole GitHub client (assumed installed + authenticated)
- `npx @marp-team/marp-cli@latest` for deck rendering (no global install)
- `pandoc` for report rendering (assumed installed; documented prerequisite)
- `bats-core` + `shellcheck` for script testing
- `skill-creator` skill (from `claude-plugins-official` marketplace) for authoring each SKILL.md

**Working directory** for all paths in this plan: the plugin root (the directory of your local clone of this repo). All file paths below are relative to that root.

**Verified before plan was written** (so the plan can be concrete):
- `plugin.json` minimum: only `name` is required. Recommended: `name`, `description`, `version`, `author`, `homepage`, `repository`, `license`, `keywords`.
- Skill frontmatter minimum: `name` + `description`. Skills are user-invocable by default; no `user-invocable: true` field needed.
- Agent frontmatter: `name`, `description`, `model: inherit` (recommended); `tools` optional (omit = inherit all). Agent file name should match the `name` field.
- Hook config: `matcher` is the documented field for event matching (event names: `PostToolUse`, `SessionStart`, etc.). The spec's `if: "Bash(marp *)"` filter syntax is **not** found in any installed plugin and is treated here as unverified — Phase 6 uses `matcher: "Bash"` and has the script self-filter the command, which is the safe default.
- `${CLAUDE_PLUGIN_ROOT}` is reliably available in hook commands (used by superpowers' own `hooks.json`); also available in skill-invoked Bash via the same env propagation.
- `skill-creator` lives at `~/.claude/plugins/cache/claude-plugins-official/skill-creator/unknown/skills/skill-creator/` and runs an interactive draft → eval → iterate loop. Eval files (when generated) are written under the skill's own folder; the human/agent supplies test prompts that exercise the skill's `description` triggering.

---

## Phase 0 — Foundation

### Task 0.1: Initialize git repo + license + manifest

**Files:**
- Create: `.gitignore`
- Create: `LICENSE`
- Create: `CHANGELOG.md`
- Create: `.claude-plugin/plugin.json`

- [ ] **Step 1: Initialize git**

```bash
git init -b main
```

- [ ] **Step 2: Write `.gitignore`**

```
# OS
.DS_Store
Thumbs.db

# Editor
.idea/
.vscode/
*.swp
*~

# Bats / shellcheck
.bats-tmp/

# Build artifacts (none expected at plugin root, but guard)
node_modules/
*.log
```

- [ ] **Step 3: Write `LICENSE` (MIT)**

Use the standard MIT template with copyright year `2026` and copyright holder name from the user (ask if unknown). Source: <https://opensource.org/license/mit>.

- [ ] **Step 4: Write `CHANGELOG.md`**

```markdown
# Changelog

All notable changes to this plugin will be documented in this file.

## [0.1.0] — Unreleased

### Added
- Initial plugin scaffolding
```

- [ ] **Step 5: Write `.claude-plugin/plugin.json`**

```json
{
  "name": "ai-docs",
  "description": "Generate AI-friendly HTML documents (decks, reports, dashboards) and publish them to GitHub Pages — all via natural-language interactions.",
  "version": "0.1.0",
  "license": "MIT",
  "keywords": [
    "documentation",
    "github-pages",
    "marp",
    "pandoc",
    "html",
    "ai-first"
  ]
}
```

(Add `author`, `homepage`, `repository` fields once known.)

- [ ] **Step 6: Verify the manifest parses**

```bash
python3 -c 'import json; json.load(open(".claude-plugin/plugin.json"))' && echo "OK"
```

Expected: `OK`.

- [ ] **Step 7: Commit**

```bash
git add .gitignore LICENSE CHANGELOG.md .claude-plugin/plugin.json
git commit -m "chore: scaffold ai-docs plugin (manifest + license)"
```

---

### Task 0.2: Install dev tooling for script testing

**Files:**
- Create: `tests/README.md`
- Create: `tests/helpers.bash`

- [ ] **Step 1: Install `bats-core` and `shellcheck`**

```bash
brew install bats-core shellcheck
bats --version
shellcheck --version
```

Expected: both print versions without error. If Homebrew isn't available, document the manual install in `tests/README.md`.

- [ ] **Step 2: Write `tests/README.md`**

```markdown
# Plugin tests

Bash scripts are tested with [bats-core](https://bats-core.readthedocs.io/) and lint-checked with [shellcheck](https://www.shellcheck.net/).

Run all tests:
\`\`\`bash
bats tests/
\`\`\`

Lint all scripts:
\`\`\`bash
shellcheck $(find skills hooks -name '*.sh')
\`\`\`

Test layout mirrors source:
- `tests/skills/<name>/<script>.bats` — per-script tests
- `tests/hooks/<hook>.bats` — per-hook tests
- `tests/helpers.bash` — shared `setup`/`teardown` and stubs
```

- [ ] **Step 3: Write `tests/helpers.bash`**

```bash
#!/usr/bin/env bash
# Shared test helpers. Source from any .bats file with: load helpers

# Set TMP_TEST_DIR before each test, cleaned in teardown.
setup_tmp_test_dir() {
  TMP_TEST_DIR="$(mktemp -d -t ai-docs-test.XXXXXX)"
  export TMP_TEST_DIR
  cd "$TMP_TEST_DIR" || return 1
}

teardown_tmp_test_dir() {
  if [[ -n "$TMP_TEST_DIR" && -d "$TMP_TEST_DIR" ]]; then
    rm -rf "$TMP_TEST_DIR"
  fi
}

# Resolve path to a script in the plugin source tree, regardless of CWD or test depth.
# helpers.bash lives in <repo>/tests/, so its parent is the repo root.
plugin_script() {
  local rel="$1"
  local repo_root
  repo_root="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)"
  echo "$repo_root/$rel"
}

# Stub a binary on PATH for the duration of a test.
# Requires setup_tmp_test_dir to have run first.
# Usage (note $'...' for real newlines):
#   stub_bin gh $'#!/bin/bash\necho "stubbed gh: $@"\n'
stub_bin() {
  local name="$1"
  local body="$2"
  [[ -n "$TMP_TEST_DIR" ]] || { echo "stub_bin requires setup_tmp_test_dir" >&2; return 1; }
  local stub_dir="$TMP_TEST_DIR/_stubs"
  mkdir -p "$stub_dir"
  printf '%s' "$body" > "$stub_dir/$name"
  chmod +x "$stub_dir/$name"
  PATH="$stub_dir:$PATH"
  export PATH
}
```

- [ ] **Step 4: Smoke-test with a trivial passing test**

Create `tests/smoke.bats`:

```bash
#!/usr/bin/env bats

load helpers

setup() { setup_tmp_test_dir; }
teardown() { teardown_tmp_test_dir; }

@test "bats is wired up" {
  run echo "hello"
  [ "$status" -eq 0 ]
  [ "$output" = "hello" ]
}
```

Run:

```bash
bats tests/smoke.bats
```

Expected: `1 test, 0 failures`.

- [ ] **Step 5: Delete the smoke test (it served its purpose) and commit**

```bash
rm tests/smoke.bats
git add tests/
git commit -m "chore: add bats-core test scaffolding (helpers + README)"
```

---

## Phase 1 — Mermaid skill (vendored, isolated)

### Task 1.1: Vendor `WH-2099/mermaid-skill` under MIT

**Files:**
- Create: `skills/mermaid/` (whole subtree from upstream)
- Create: `skills/mermaid/NOTICE`
- Modify: `CHANGELOG.md`

- [ ] **Step 1: Clone upstream into a scratch dir, copy in, flatten layout**

Upstream's repo is structured as a project-level `.claude/` drop-in: SKILL.md lives at `.claude/skills/mermaid/SKILL.md` with its `references/` sibling. For a plugin, the loader expects `skills/<name>/SKILL.md`, so we move them up one level after copying.

```bash
TMP=$(mktemp -d)
git clone --depth 1 https://github.com/WH-2099/mermaid-skill "$TMP/mermaid-skill"
UPSTREAM_SHA=$(git -C "$TMP/mermaid-skill" rev-parse HEAD)
mkdir -p skills/mermaid
cp -R "$TMP/mermaid-skill/." skills/mermaid/
rm -rf skills/mermaid/.git
rm -rf "$TMP"

# Flatten upstream's nested .claude/skills/<name>/ layout into the plugin shape.
mv skills/mermaid/.claude/skills/mermaid/SKILL.md skills/mermaid/SKILL.md
mv skills/mermaid/.claude/skills/mermaid/references skills/mermaid/references
rm -rf skills/mermaid/.claude
```

Save `$UPSTREAM_SHA` for Step 4 (NOTICE).

- [ ] **Step 2: Confirm `LICENSE` was preserved**

```bash
test -f skills/mermaid/LICENSE && head -3 skills/mermaid/LICENSE
```

Expected: file exists, license header visible (MIT). If the upstream renamed the file, find and rename it to `LICENSE`.

- [ ] **Step 3: Verify the upstream `SKILL.md` exists and parses its frontmatter**

```bash
test -f skills/mermaid/SKILL.md && head -5 skills/mermaid/SKILL.md
```

Expected: starts with `---` then `name:` and `description:` lines. If the upstream uses different field names, leave them — vendoring keeps upstream conventions.

- [ ] **Step 4: Add a `NOTICE` file with attribution**

```
This directory contains a vendored copy of:

  mermaid-skill
  Source:    https://github.com/WH-2099/mermaid-skill
  License:   MIT (see ./LICENSE)
  Vendored:  2026-05-03 (upstream commit <UPSTREAM_SHA>)

The unmodified upstream LICENSE applies. This NOTICE preserves attribution
to the original author per MIT terms.

Layout note: upstream ships SKILL.md at .claude/skills/mermaid/SKILL.md
(designed to drop into a project's .claude/ tree). When vendored as a
plugin skill, SKILL.md and references/ were moved up to this directory so
Claude Code's plugin loader finds them at skills/mermaid/SKILL.md. No
file content was modified; only directory structure was flattened.
```

Substitute `<UPSTREAM_SHA>` with the value captured in Step 1.

- [ ] **Step 5: Update `CHANGELOG.md`**

Under `[0.1.0] — Unreleased`, add to the `Added` section:

```markdown
- Vendored `mermaid` skill from WH-2099/mermaid-skill (MIT)
```

- [ ] **Step 6: Commit**

```bash
git add skills/mermaid CHANGELOG.md
git commit -m "feat(mermaid): vendor WH-2099/mermaid-skill under MIT"
```

---

## Phase 2 — `read` skill (simplest end-to-end vertical slice)

The read skill is most isolated: no GitHub auth, no writes to the user's repo, no setup wizard. We build it first to exercise the full skill+agent+scripts pipeline before tackling the harder publish flow.

### Task 2.1: `find-md-source.sh` — extract `<link rel="alternate">` from a remote HTML

**Files:**
- Create: `skills/read/scripts/find-md-source.sh`
- Test: `tests/skills/read/find-md-source.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/read/find-md-source.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/find-md-source.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "extracts md href from <link rel='alternate' type='text/markdown'>" {
  cat > sample.html <<'HTML'
<!doctype html>
<html><head>
  <link rel="alternate" type="text/markdown" href="q2.md">
</head><body><main>Hello</main></body></html>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/decks/2026-05-03/q2.html"
  [ "$status" -eq 0 ]
  [ "$output" = "https://example.com/decks/2026-05-03/q2.md" ]
}

@test "returns 'no-hint' when no alternate link is present" {
  cat > sample.html <<'HTML'
<!doctype html><html><head><title>No hint</title></head><body></body></html>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/foo.html"
  [ "$status" -eq 0 ]
  [ "$output" = "no-hint" ]
}

@test "resolves absolute href verbatim" {
  cat > sample.html <<'HTML'
<head><link rel="alternate" type="text/markdown" href="https://other.example.com/x.md"></head>
HTML
  stub_bin curl '#!/bin/bash
cat "'"$TMP_TEST_DIR"'/sample.html"
'
  run "$SCRIPT" "https://example.com/x.html"
  [ "$status" -eq 0 ]
  [ "$output" = "https://other.example.com/x.md" ]
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
bats tests/skills/read/find-md-source.bats
```

Expected: `not ok` for all 3 tests with "no such file" or similar.

- [ ] **Step 3: Implement `skills/read/scripts/find-md-source.sh`**

```bash
#!/usr/bin/env bash
# Extract the <link rel="alternate" type="text/markdown" href="..."> from a remote HTML.
# Usage: find-md-source.sh <url>
# Output: absolute .md URL on stdout, or the literal string "no-hint" if none found.

set -euo pipefail

URL="${1:?usage: find-md-source.sh <url>}"

# Fetch only the first 10 KB — the <head> is invariably within the first few KB.
HTML="$(curl -fsSL --max-time 10 "$URL" | head -c 10000 || true)"

# Match: <link ... rel="alternate" ... type="text/markdown" ... href="VALUE">
# Order of attributes inside <link> isn't guaranteed; permit any order.
HREF="$(printf '%s' "$HTML" \
  | tr -d '\n' \
  | grep -oE '<link[^>]*rel="alternate"[^>]*type="text/markdown"[^>]*href="[^"]+"|<link[^>]*type="text/markdown"[^>]*rel="alternate"[^>]*href="[^"]+"|<link[^>]*href="[^"]+"[^>]*rel="alternate"[^>]*type="text/markdown"' \
  | grep -oE 'href="[^"]+"' \
  | head -1 \
  | sed -E 's/^href="([^"]+)"$/\1/' \
  || true)"

if [[ -z "$HREF" ]]; then
  echo "no-hint"
  exit 0
fi

# Resolve relative → absolute against URL.
if [[ "$HREF" =~ ^https?:// ]]; then
  echo "$HREF"
  exit 0
fi

# Strip the trailing filename from URL, append HREF.
BASE="${URL%/*}"
echo "${BASE}/${HREF}"
```

- [ ] **Step 4: Run test to verify it passes**

```bash
chmod +x skills/read/scripts/find-md-source.sh
bats tests/skills/read/find-md-source.bats
```

Expected: `3 tests, 0 failures`.

- [ ] **Step 5: Lint with shellcheck**

```bash
shellcheck skills/read/scripts/find-md-source.sh
```

Expected: no warnings (info-level OK; fix any warning-level findings).

- [ ] **Step 6: Commit**

```bash
git add skills/read/scripts/find-md-source.sh tests/skills/read/find-md-source.bats
git commit -m "feat(read): find-md-source.sh extracts alternate-md link"
```

#### Known v0 limitations (defer fixes to before Phase 2.7)

The Task 2.1 implementation matches this plan verbatim and ships as v0.1.0 dev-quality. Two issues to address before the Phase 2.7 smoke test:

1. **Curl failure → `no-hint` conflation**: A 404, DNS error, or timeout currently exits 0 with output `no-hint`, indistinguishable from a 200 response that legitimately has no alternate-md link. Fix: capture `${PIPESTATUS[0]}` before `|| true`, exit 2 + emit `fetch-failed:<curl-exit>` for transport failures.
2. **`BASE="${URL%/*}"` breaks on URLs with query strings, fragments, or no path**: e.g. `https://example.com` → `https:/q.md`. Fix: strip `?` and `#` first via `URL_NOFQ="${URL%%[?#]*}"; BASE="${URL_NOFQ%/*}"`. Optionally also handle `^/` (host-absolute) and `^//` (protocol-relative) hrefs.

Other v0-acceptable simplifications (single-quote attrs, capitalized tag names, 10KB head cap, HTML-entity decoding, in-comment matches): leave for a future hardening pass; document inline as code comments.

---

### Task 2.2: `fetch-md.sh` — download `.md` to `/tmp/`, return path

**Files:**
- Create: `skills/read/scripts/fetch-md.sh`
- Test: `tests/skills/read/fetch-md.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/read/fetch-md.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/fetch-md.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "downloads .md to /tmp and prints absolute path" {
  cat > server.md <<'MD'
# Q2 plan
hello
MD
  stub_bin curl '#!/bin/bash
# emulate -fsSL -o <output> <url>
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) URL="$1"; shift ;;
  esac
done
cat "'"$TMP_TEST_DIR"'/server.md" > "$OUT"
'
  run "$SCRIPT" "https://example.com/decks/2026-05-03/q2-plan.md"
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^/tmp/.*q2-plan\.md$ ]]
  [ -f "$output" ]
  grep -q "Q2 plan" "$output"
}

@test "fails with nonzero exit if curl fails" {
  stub_bin curl '#!/bin/bash
exit 22
'
  run "$SCRIPT" "https://example.com/missing.md"
  [ "$status" -ne 0 ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/read/fetch-md.bats
```

- [ ] **Step 3: Implement `skills/read/scripts/fetch-md.sh`**

```bash
#!/usr/bin/env bash
# Download a remote .md file to /tmp and print its local path.
# Usage: fetch-md.sh <md-url>
# Output: /tmp/<slug>.md path on stdout

set -euo pipefail

URL="${1:?usage: fetch-md.sh <md-url>}"

SLUG="$(basename "$URL")"
case "$SLUG" in
  *.md) ;;
  *) SLUG="${SLUG}.md" ;;
esac

OUT="/tmp/$SLUG"
curl -fsSL --max-time 30 -o "$OUT" "$URL"
echo "$OUT"
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/read/scripts/fetch-md.sh
bats tests/skills/read/fetch-md.bats
shellcheck skills/read/scripts/fetch-md.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/read/scripts/fetch-md.sh tests/skills/read/fetch-md.bats
git commit -m "feat(read): fetch-md.sh downloads .md to /tmp"
```

---

### Task 2.3: `browse-repo.sh` — list `.md` files in a remote ai-docs repo

**Files:**
- Create: `skills/read/scripts/browse-repo.sh`
- Test: `tests/skills/read/browse-repo.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/read/browse-repo.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/read/scripts/browse-repo.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "groups md files by top-level folder with H1 titles" {
  # Stub gh: emulate `gh api repos/<o>/<r>/git/trees/HEAD?recursive=1`
  # Returns a JSON object with a `tree` array of {path, type}.
  stub_bin gh '#!/bin/bash
case "$2" in
  *trees*)
    cat <<JSON
{"tree":[
  {"path":"decks/2026-05-03/q2.md","type":"blob"},
  {"path":"decks/2026-05-03/q2.html","type":"blob"},
  {"path":"reports/postmortem-2026-04.md","type":"blob"},
  {"path":"docs/onboarding.md","type":"blob"}
]}
JSON
    ;;
  *contents*)
    # Return the H1 of the requested file (stub: first line)
    P="${@: -1}"
    case "$P" in
      *q2.md) echo '{"content":"IyBRMiBSZXZpZXcK","encoding":"base64"}' ;;
      *postmortem*) echo '{"content":"IyBBcHJpbCBQb3N0bW9ydGVtCg==","encoding":"base64"}' ;;
      *onboarding*) echo '{"content":"IyBPbmJvYXJkaW5nIEd1aWRlCg==","encoding":"base64"}' ;;
    esac
    ;;
esac
'
  run "$SCRIPT" "owner/some-ai-docs"
  [ "$status" -eq 0 ]
  [[ "$output" == *"decks/"* ]]
  [[ "$output" == *"q2.md"* ]]
  [[ "$output" == *"Q2 Review"* ]]
  [[ "$output" == *"reports/"* ]]
  [[ "$output" == *"April Postmortem"* ]]
  [[ "$output" == *"docs/"* ]]
  [[ "$output" == *"Onboarding Guide"* ]]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/read/browse-repo.bats
```

- [ ] **Step 3: Implement `skills/read/scripts/browse-repo.sh`**

Bash 3.2 compatible (macOS ships bash 3.2 by default; the plugin must work without requiring users to upgrade bash):

```bash
#!/usr/bin/env bash
# List .md files in an ai-docs repo, grouped by top-level folder, with H1 titles.
# Usage: browse-repo.sh <owner>/<repo>
# Output: structured listing on stdout (one folder per group; one file per line).

set -euo pipefail

REPO="${1:?usage: browse-repo.sh <owner>/<repo>}"

# Single recursive tree fetch — cheap, one API call.
TREE="$(gh api "repos/$REPO/git/trees/HEAD?recursive=1" --jq '.tree[] | select(.type=="blob" and (.path | endswith(".md"))) | .path' 2>/dev/null || true)"

if [[ -z "$TREE" ]]; then
  echo "(no .md files found in $REPO)"
  exit 0
fi

# Group by top-level folder. Sort first so same-folder files cluster, then emit
# a folder header when the prefix changes. Bash 3.2 compatible — no associative
# arrays (macOS ships bash 3.2 by default; we want the script portable there).
current_folder=""
while IFS= read -r path; do
  [[ -z "$path" ]] && continue
  top="${path%%/*}"
  if [[ "$top" != "$current_folder" ]]; then
    echo "$top/"
    current_folder="$top"
  fi
  # Pull H1 (cheap — fetch contents endpoint, decode, grep first H1)
  title="$(gh api "repos/$REPO/contents/$path" --jq '.content' 2>/dev/null \
    | base64 --decode 2>/dev/null \
    | grep -m1 -E '^# ' \
    | sed -E 's/^# +//; s/[[:space:]]+$//' \
    || true)"
  if [[ -n "$title" ]]; then
    echo "  - ${path#"$top"/} ($title)"
  else
    echo "  - ${path#"$top"/}"
  fi
done <<< "$(printf '%s\n' "$TREE" | sort)"
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/read/scripts/browse-repo.sh
bats tests/skills/read/browse-repo.bats
shellcheck skills/read/scripts/browse-repo.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/read/scripts/browse-repo.sh tests/skills/read/browse-repo.bats
git commit -m "feat(read): browse-repo.sh lists md files grouped by folder"
```

---

### Task 2.4: `references/fallback-extraction.md` — what to do when no AI-source link exists

**Files:**
- Create: `skills/read/references/fallback-extraction.md`

- [ ] **Step 1: Write the reference**

```markdown
# Fallback extraction (no `<link rel="alternate">`)

When `find-md-source.sh` returns `no-hint`, the agent should attempt these fallbacks in order. **Do NOT load the full HTML into main context** — keep all extraction inside the agent's Bash sandbox.

## 1. Try the `.html` → `.md` URL convention

Many ai-docs sites pair `q2.html` with `q2.md` at the same path. Test:

\`\`\`bash
URL="https://example.com/decks/q2.html"
GUESSED="${URL%.html}.md"
if curl -fsI --max-time 10 "$GUESSED" >/dev/null; then
  fetch-md.sh "$GUESSED"
fi
\`\`\`

If the HEAD request returns 200, run `fetch-md.sh` and return the path.

## 2. Strip the HTML to plain text

If no `.md` companion exists, fall through to a one-shot HTML-to-text conversion:

\`\`\`bash
# Preferred: pandoc
pandoc -f html -t plain "$URL" -o /tmp/$(basename "${URL%.html}").txt 2>/dev/null \
  || (curl -fsSL --max-time 30 "$URL" | html2text > /tmp/$(basename "${URL%.html}").txt)
\`\`\`

Return the path. Note in your response that the source had no AI-friendly markdown companion, so the user is reading a derived plain-text extract.

## 3. Last resort: report the URL only

If both above fail (network errors, missing tools), return to main: "Couldn't extract `$URL`. Please open it in a browser to review." Do NOT load the raw HTML into context.
```

- [ ] **Step 2: Commit**

```bash
git add skills/read/references/fallback-extraction.md
git commit -m "docs(read): fallback extraction reference"
```

---

### Task 2.5: `agents/ai-docs-reader.md` — the read agent

**Files:**
- Create: `agents/ai-docs-reader.md`

- [ ] **Step 1: Write the agent file**

```markdown
---
name: ai-docs-reader
description: Fetches AI-friendly markdown from ai-docs URLs (or browses an ai-docs repo) without loading the rendered HTML into main context. Used by the `read` skill.
model: inherit
---

You are the **ai-docs reader agent**. The main agent dispatches you with a URL and a mode hint. Your job: extract clean content (markdown or plain text) and return a small payload to main, *without ever loading the full rendered HTML into the main agent's context*.

## Inputs

- `URL` (required): the URL the user pasted.
- `MODE` (optional): one of `doc` | `browse`. If absent, classify the URL yourself per the rules in your skill's SKILL.md.

## Workflow

### Doc mode (single document URL)

1. Run `${CLAUDE_PLUGIN_ROOT}/skills/read/scripts/find-md-source.sh "$URL"`.
2. If output is a URL ending in `.md`: run `${CLAUDE_PLUGIN_ROOT}/skills/read/scripts/fetch-md.sh "<that-url>"` and return the printed `/tmp/<slug>.md` path to main.
3. If output is `no-hint`: read `${CLAUDE_PLUGIN_ROOT}/skills/read/references/fallback-extraction.md` and follow its steps in order. Return a `/tmp/<slug>.{md,txt}` path on success.
4. If both fallback paths fail: return the URL and a one-line message explaining that the page has no AI-friendly companion. Do not paste raw HTML into your response.

### Browse mode (repo URL)

1. Parse `<owner>/<repo>` from the URL (handle `https://github.com/owner/repo`, `https://github.com/owner/repo/`, or `https://github.com/owner/repo/tree/main`).
2. Run `${CLAUDE_PLUGIN_ROOT}/skills/read/scripts/browse-repo.sh "<owner>/<repo>"`.
3. Return the script's stdout verbatim to main.

## Tool restrictions

You may use **Bash** and **Read** only. Never **Write** or **Edit** the user's filesystem (writes to `/tmp/` via Bash are allowed and expected). Never use **WebFetch** — it would load the full HTML into the main context, which defeats the purpose of this agent.

## Output contract

Always return one of:
- A `/tmp/<slug>.md` (or `.txt`) path + a one-line summary of what's in it
- A structured listing (browse mode), as produced by `browse-repo.sh`
- A one-line failure note + the original URL (when extraction fails)

Never return the raw HTML body.
```

- [ ] **Step 2: Validate the file is valid markdown with frontmatter**

```bash
head -5 agents/ai-docs-reader.md | grep -E '^name: ai-docs-reader$'
```

Expected: matches.

- [ ] **Step 3: Commit**

```bash
git add agents/ai-docs-reader.md
git commit -m "feat(read): ai-docs-reader agent"
```

---

### Task 2.6: Author `skills/read/SKILL.md` via skill-creator

**Files:**
- Create: `skills/read/SKILL.md`
- (Optionally) Create: `skills/read/evals/` (whatever skill-creator generates)

- [ ] **Step 1: Invoke the `superpowers:skill-creator` skill**

In Claude Code, run:

```
/superpowers:skill-creator
```

…and brief it with the following (paste verbatim into the conversation):

```
I want to create a new skill at skills/read/SKILL.md inside this plugin (the ai-docs Claude Code plugin). The skill is the front door for reading AI-friendly HTML docs published via ai-docs without loading rendered HTML into main context.

**Frontmatter (minimum):**
- name: read
- description: triggers when the user pastes a URL that looks like an ai-docs document or repo, and they want its content read/summarized without loading raw HTML into context

**SKILL.md body should cover:**
1. Trigger rules (auto-fire when):
   - URL declares <link rel="alternate" type="text/markdown"> (verified via the read agent), OR
   - URL matches GitHub Pages path <owner>.github.io/<repo>/... where <repo> ends in `ai-docs` (or matches the user's configured repo name from ~/.config/ai-docs/config.json), OR
   - URL is a github.com repo URL where <repo> ends in `ai-docs` → browse mode

2. Mode classification:
   - DOC mode: single .html or .md URL → fetch + extract
   - BROWSE mode: github.com/<owner>/<repo> root URL → list available docs

3. Dispatch instructions: invoke the ai-docs-reader agent (file: agents/ai-docs-reader.md). Pass URL and MODE explicitly.

4. Cleanup note: the agent writes downloads to /tmp/<slug>.md; main should drop the path from context after answering the user's question.

5. The skill must NOT itself fetch HTML — that work belongs to the agent so the bytes stay out of main context.

**Test prompts to use as evals (verify these trigger the skill):**
- "summarize this https://teammate.github.io/ai-docs/decks/q3-plan.html"
- "what's in https://github.com/teammate/ai-docs"
- "review this link: https://example.com/some-ai-doc.html"
- "/ai-docs:read https://teammate.github.io/ai-docs/decks/q3.html"

**Negative tests (should NOT trigger):**
- "publish this deck"  ← belongs to publish skill
- "create a deck about Q3" ← belongs to create skill
- "what's the weather"  ← unrelated
```

- [ ] **Step 2: Iterate until skill-creator's evals pass**

Follow skill-creator's interactive loop: it will draft, run evals against the test prompts, surface results, and let you refine the `description` until the skill triggers reliably for positives and not for negatives.

- [ ] **Step 3: Verify the produced file**

```bash
test -f skills/read/SKILL.md
head -5 skills/read/SKILL.md
```

Expected: file exists with `name: read` in frontmatter.

- [ ] **Step 4: Commit**

```bash
git add skills/read/
git commit -m "feat(read): SKILL.md authored via skill-creator"
```

---

### Task 2.7: End-to-end manual smoke test (read skill)

- [ ] **Step 1: Pick a real ai-docs-style URL or build a fixture**

Either:
- Use a public ai-docs URL the user knows (e.g., one with the `<link rel="alternate">` header), or
- Push a fixture: a minimal HTML page with the alternate link and a `.md` companion to a public gist or repo, then test against that URL.

- [ ] **Step 2: Test the doc-mode flow**

In Claude Code (with this plugin enabled):

```
summarize this: <real-ai-docs-url>
```

Expected: read skill auto-triggers; reader agent runs find-md-source.sh + fetch-md.sh; main returns a summary derived from the `.md` (not the rendered HTML).

- [ ] **Step 3: Test the browse-mode flow**

```
review this link: https://github.com/<owner>/<some-ai-docs-repo>
```

Expected: read skill triggers in browse mode; agent runs browse-repo.sh; main presents a folder-grouped listing and asks which doc to read.

- [ ] **Step 4: Test the negative-trigger guard**

```
publish this deck
```

Expected: read skill does NOT fire (because no URL is present and the request is about publishing).

- [ ] **Step 5: Note any issues**

If the skill mis-fires or fails, capture the failing prompt + observed behavior in `tests/skills/read/manual-smoke.md`. Fix in a follow-up commit (re-running skill-creator's eval loop).

- [ ] **Step 6: Commit any fixes**

```bash
git add skills/read/
git commit -m "fix(read): refine triggering after E2E smoke test"
```

(Skip the commit if no changes were needed.)

---

## Phase 3 — `create` skill (build flow)

### Task 3.1: HTML/CSS templates

**Files:**
- Create: `skills/create/templates/base.html`
- Create: `skills/create/templates/deck.md`
- Create: `skills/create/templates/report.html`
- Create: `skills/create/templates/report.css`

- [ ] **Step 1: Write `base.html` (general HTML starter)**

```html
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{{TITLE}}</title>
  <link rel="alternate" type="text/markdown" href="{{SLUG}}.md">
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; max-width: 70ch; margin: 2rem auto; padding: 0 1rem; line-height: 1.6; color: #222; }
    h1, h2, h3 { line-height: 1.25; }
    code, pre { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
    pre { background: #f6f8fa; padding: 1rem; overflow-x: auto; border-radius: 4px; }
    table { border-collapse: collapse; }
    th, td { border: 1px solid #ddd; padding: 0.4rem 0.6rem; text-align: left; }
  </style>
</head>
<body>
  <main>
    {{CONTENT}}
  </main>
</body>
</html>
```

- [ ] **Step 2: Write `deck.md` (MARP frontmatter starter)**

```markdown
---
marp: true
theme: default
paginate: true
---

# {{TITLE}}

> Starter deck — replace this slide with your opening.

---

## Section heading

- Bullet 1
- Bullet 2
- Bullet 3

---

## Closing

Thanks.
```

- [ ] **Step 3: Write `report.html` (pandoc template with sticky sidebar TOC)**

```html
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$title$</title>
  <link rel="alternate" type="text/markdown" href="$slug$.md">
  $header-includes$
</head>
<body>
  <aside id="toc">
    <h2>Contents</h2>
    $toc$
  </aside>
  <main id="content">
    <article>
      $body$
    </article>
  </main>
</body>
</html>
```

- [ ] **Step 4: Write `report.css`**

```css
:root { --sidebar: 16rem; --gap: 2rem; --text: #222; --muted: #666; --rule: #e5e7eb; }
* { box-sizing: border-box; }
body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; color: var(--text); line-height: 1.6; }

aside#toc {
  position: fixed; top: 0; left: 0; width: var(--sidebar); height: 100vh;
  overflow-y: auto; padding: 2rem 1.25rem; border-right: 1px solid var(--rule);
  background: #fafafa; font-size: 0.92rem;
}
aside#toc h2 { font-size: 1rem; text-transform: uppercase; letter-spacing: 0.04em; color: var(--muted); margin-top: 0; }
aside#toc ul { list-style: none; padding-left: 0.75rem; }
aside#toc a { color: var(--text); text-decoration: none; }
aside#toc a:hover { text-decoration: underline; }

main#content { margin-left: var(--sidebar); padding: 2.5rem var(--gap); max-width: 72ch; }
main h1 { margin-top: 0; }
main pre { background: #f6f8fa; padding: 1rem; overflow-x: auto; border-radius: 4px; }
main code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
main table { border-collapse: collapse; }
main th, main td { border: 1px solid var(--rule); padding: 0.4rem 0.6rem; text-align: left; }

@media (max-width: 800px) {
  aside#toc { position: static; width: auto; height: auto; border-right: none; border-bottom: 1px solid var(--rule); }
  main#content { margin-left: 0; }
}
```

- [ ] **Step 5: Commit**

```bash
git add skills/create/templates/
git commit -m "feat(create): html/md templates for general, deck, and report"
```

---

### Task 3.2: `build-marp.sh` — render MARP `.md` to `.html`

**Files:**
- Create: `skills/create/scripts/build-marp.sh`
- Test: `tests/skills/create/build-marp.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/create/build-marp.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/build-marp.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "calls marp-cli via npx and produces .html" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello
MD
  # Stub npx so it produces a fake .html where requested
  stub_bin npx '#!/bin/bash
# Parse the -o argument to find output path
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    *) shift ;;
  esac
done
echo "<html><head><title>fake</title></head><body><main>fake</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  [ -f q2.html ]
  grep -q "<main>" q2.html
}

@test "injects <link rel='alternate'> if not present in marp output" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello
MD
  stub_bin npx '#!/bin/bash
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title></head><body><main>x</main></body></html>" > "$OUT"
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  grep -q '<link rel="alternate" type="text/markdown" href="q2.md">' q2.html
}

@test "fails if input is not a .md file" {
  run "$SCRIPT" q2.txt
  [ "$status" -ne 0 ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/create/build-marp.bats
```

- [ ] **Step 3: Implement `skills/create/scripts/build-marp.sh`**

```bash
#!/usr/bin/env bash
# Render a MARP markdown file to HTML using marp-cli (via npx, no global install).
# Usage: build-marp.sh <slug>.md
# Output: writes <slug>.html in the same directory; prints absolute path.

set -euo pipefail

INPUT="${1:?usage: build-marp.sh <slug>.md}"

case "$INPUT" in
  *.md) ;;
  *) echo "error: input must be a .md file (got: $INPUT)" >&2; exit 1 ;;
esac

OUTPUT="${INPUT%.md}.html"
SLUG="$(basename "${INPUT%.md}")"

npx --yes @marp-team/marp-cli@latest "$INPUT" --html -o "$OUTPUT"

# Ensure the AI-source link is present (marp does not inject this by default).
if ! grep -q 'rel="alternate" type="text/markdown"' "$OUTPUT"; then
  # Insert the link before </head>
  TMP="$(mktemp)"
  awk -v slug="$SLUG" '
    /<\/head>/ { print "<link rel=\"alternate\" type=\"text/markdown\" href=\"" slug ".md\">"; print; next }
    { print }
  ' "$OUTPUT" > "$TMP" && mv "$TMP" "$OUTPUT"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/create/scripts/build-marp.sh
bats tests/skills/create/build-marp.bats
shellcheck skills/create/scripts/build-marp.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/create/scripts/build-marp.sh tests/skills/create/build-marp.bats
git commit -m "feat(create): build-marp.sh renders deck.md → deck.html with AI-source link"
```

---

### Task 3.3: `build-pandoc.sh` — render report `.md` to `.html` with sidebar TOC

**Files:**
- Create: `skills/create/scripts/build-pandoc.sh`
- Test: `tests/skills/create/build-pandoc.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/create/build-pandoc.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/build-pandoc.sh)"
  TPL_DIR="$(plugin_script skills/create/templates)"
}
teardown() { teardown_tmp_test_dir; }

@test "calls pandoc with template + injects AI-source link" {
  cat > postmortem.md <<'MD'
# April incident

## Summary
Stuff broke.
MD
  stub_bin pandoc '#!/bin/bash
# Find -o output and write a fake html
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>April incident</title><link rel=\"alternate\" type=\"text/markdown\" href=\"postmortem.md\"></head><body><main><article>Stuff broke.</article></main></body></html>" > "$OUT"
'
  run "$SCRIPT" postmortem.md
  [ "$status" -eq 0 ]
  [ -f postmortem.html ]
  grep -q 'rel="alternate"' postmortem.html
}

@test "inlines report.css into rendered html and writes no sibling .css" {
  cat > postmortem.md <<'MD'
# April incident

## Summary
Stuff broke.
MD
  # Stub honors --include-in-header by inlining the file's contents into the output's <head>.
  stub_bin pandoc $'#!/bin/bash\nINCLUDE=""\nOUT=""\nwhile [[ "$#" -gt 0 ]]; do\n  case "$1" in\n    -o) OUT="$2"; shift 2 ;;\n    --include-in-header=*) INCLUDE="${1#--include-in-header=}"; shift ;;\n    --include-in-header) INCLUDE="$2"; shift 2 ;;\n    *) shift ;;\n  esac\ndone\nINCLUDED=""\nif [[ -n "$INCLUDE" && -f "$INCLUDE" ]]; then INCLUDED=$(cat "$INCLUDE"); fi\nprintf \'<html><head><title>April incident</title><link rel="alternate" type="text/markdown" href="postmortem.md">%s</head><body><main><article>Stuff broke.</article></main></body></html>\' "$INCLUDED" > "$OUT"\n'
  run "$SCRIPT" postmortem.md
  [ "$status" -eq 0 ]
  [ -f postmortem.html ]
  grep -q '<style>' postmortem.html
  grep -q 'aside#toc' postmortem.html
  [ ! -f report.css ]
}

@test "fails if input is not .md" {
  run "$SCRIPT" foo.txt
  [ "$status" -ne 0 ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/create/build-pandoc.bats
```

- [ ] **Step 3: Implement `skills/create/scripts/build-pandoc.sh`**

```bash
#!/usr/bin/env bash
# Render a long-form report .md to .html using pandoc with the sidebar-TOC template.
# Usage: build-pandoc.sh <slug>.md
# Output: writes <slug>.html in the same directory; prints absolute path.

set -euo pipefail

INPUT="${1:?usage: build-pandoc.sh <slug>.md}"

case "$INPUT" in
  *.md) ;;
  *) echo "error: input must be a .md file (got: $INPUT)" >&2; exit 1 ;;
esac

OUTPUT="${INPUT%.md}.html"
SLUG="$(basename "${INPUT%.md}")"

# Resolve template + css next to the script.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TPL="$SCRIPT_DIR/../templates/report.html"
CSS_SRC="$SCRIPT_DIR/../templates/report.css"

# Inline report.css as a <style> block via pandoc's --include-in-header so the
# rendered .html is fully self-contained (no sibling .css file). Keeps the
# .md+.html pair convention that the publisher relies on, and matches the
# spec's "Inline CSS minimal, at end of <head>" rule for AI-first docs.
HEADER_INCLUDE="$(mktemp)"
trap 'rm -f "$HEADER_INCLUDE"' EXIT
{ printf '<style>\n'; cat "$CSS_SRC"; printf '\n</style>\n'; } > "$HEADER_INCLUDE"

# Pandoc renders to OUTPUT using TPL. The template references slug + alternate link.
pandoc "$INPUT" \
  --from markdown --to html5 \
  --standalone \
  --toc --toc-depth=3 \
  --template="$TPL" \
  --include-in-header="$HEADER_INCLUDE" \
  --metadata "title=$(grep -m1 '^# ' "$INPUT" | sed -E 's/^# +//' || echo "$SLUG")" \
  --metadata "slug=$SLUG" \
  -o "$OUTPUT"

# Defensive: ensure the AI-source link is present even if the template was customized.
if ! grep -q 'rel="alternate" type="text/markdown"' "$OUTPUT"; then
  TMP="$(mktemp)"
  awk -v slug="$SLUG" '
    /<\/head>/ { print "<link rel=\"alternate\" type=\"text/markdown\" href=\"" slug ".md\">"; print; next }
    { print }
  ' "$OUTPUT" > "$TMP" && mv "$TMP" "$OUTPUT"
fi

echo "$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/create/scripts/build-pandoc.sh
bats tests/skills/create/build-pandoc.bats
shellcheck skills/create/scripts/build-pandoc.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/create/scripts/build-pandoc.sh tests/skills/create/build-pandoc.bats
git commit -m "feat(create): build-pandoc.sh renders report.md → report.html with sidebar TOC"
```

---

### Task 3.4: Recipes (`general-html.md`, `marp-decks.md`, `pandoc-reports.md`)

**Files:**
- Create: `skills/create/recipes/general-html.md`
- Create: `skills/create/recipes/marp-decks.md`
- Create: `skills/create/recipes/pandoc-reports.md`

- [ ] **Step 1: Write `general-html.md`**

```markdown
# Recipe: general HTML (interactive demos, dashboards, landing pages)

For HTML that doesn't have a natural markdown source (an interactive dashboard, a landing page, a custom layout), the agent must produce BOTH a `.html` and a companion `.md` that captures the content as a structured extract.

## Conventions (AI-friendly AND human-clean)

These rules produce HTML that is easy for AI to extract AND clean for human reading. They are NOT about asceticism — they avoid choices that hurt extraction without much human upside.

- **Semantic tags only** — `<main>`, `<article>`, `<section>`, `<header>`, `<nav>`, `<footer>`, `<aside>`. No `<div>` soup.
- **Structured content in structured tags** — `<table>`, `<dl>`, `<ol>`, `<ul>`, `<pre>`, `<blockquote>`, `<figure>`.
- **All content in DOM** — never JS-rendered. Static-hosting constraint anyway.
- **Class/id attributes carry no semantic load** — they're for styling only.
- **No web fonts, icon fonts, decorative SVGs, animations, hero images** — bandwidth + no extraction signal.
- **Inline CSS minimal, at end of `<head>`**.
- **Strict heading outline** — `h1` → `h2` → `h3` with no gaps.
- **Anti-patterns to avoid**: inline event handlers, lazy-loaded content, modal-only content, content hidden behind interactions, infinite-scroll rendering.

## Required head fragment (every generated `.html`)

\`\`\`html
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>...</title>
  <link rel="alternate" type="text/markdown" href="<slug>.md">
  <style>...</style>
</head>
\`\`\`

The `<link rel="alternate">` is mandatory — the read skill greps for it.

## Companion `.md` shape

For each general HTML page, write a paired `<slug>.md` that contains:

- The page's title as `# H1`
- A short prose summary (2-4 sentences)
- Key content as structured markdown (lists, tables, code blocks)
- For dashboards: the data sources/queries summarized as text
- For demos: what the demo shows + how to use it

The `.md` is what AI tools will read — make it self-contained.

## Use the template

Start from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/base.html` and substitute `{{TITLE}}`, `{{SLUG}}`, `{{CONTENT}}`. Then write the companion `.md` directly (no build step needed).
```

- [ ] **Step 2: Write `marp-decks.md`**

```markdown
# Recipe: MARP slide decks

For decks (presentations, slide-style content), use [MARP](https://marp.app/): markdown-driven slides rendered to HTML by `marp-cli`.

## Workflow

1. Start from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/deck.md`.
2. Edit slide content (each `---` separator is a new slide).
3. Save as `<slug>.md` in CWD.
4. Run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-marp.sh <slug>.md`.
5. The script produces `<slug>.html` in the same directory and ensures the `<link rel="alternate" type="text/markdown" href="<slug>.md">` is present.

## MARP frontmatter

Every deck `.md` MUST have:

\`\`\`yaml
---
marp: true
theme: default     # or: gaia, uncover (built-in MARP themes)
paginate: true     # show slide numbers
---
\`\`\`

## Authoring guidelines

- One main idea per slide
- 6 bullets max per slide; if you need more, split
- Code blocks render fine; keep them short (10 lines max per slide)
- Speaker notes go after `<!-- _backgroundColor: white -->` HTML comments — they don't render in slides but are searchable in the source

## Slide separator

Use `---` on its own line to separate slides. Don't use `---` inside frontmatter blocks (use `...` to close YAML frontmatter if needed).

## Build prerequisites

- Node 18+ (`marp-cli` requires it)
- No global install needed — `npx --yes @marp-team/marp-cli@latest` runs the latest published version per call
```

- [ ] **Step 3: Write `pandoc-reports.md`**

```markdown
# Recipe: pandoc long-form reports

For long-form reports (postmortems, design docs, briefs), render markdown to HTML via pandoc using the sidebar-TOC template at `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/report.html`.

## Workflow

1. Author the report as plain markdown with proper heading outline (h1 → h2 → h3, no gaps).
2. Save as `<slug>.md` in CWD.
3. Run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-pandoc.sh <slug>.md`.
4. The script produces `<slug>.html` + copies `report.css` alongside it. The AI-source link is injected automatically.

## Heading outline

\`\`\`markdown
# Title (h1, exactly one — pandoc puts this in <title>)

## Section (h2)

### Subsection (h3)

#### Detail (h4 — appears in TOC up to depth 3)
\`\`\`

The sidebar TOC includes h2 + h3 by default (configurable via `--toc-depth`).

## Front-matter (optional pandoc YAML)

You may add an opening YAML block for metadata pandoc respects:

\`\`\`yaml
---
title: "April Postmortem"
date: "2026-04-30"
author: "Patrick"
---
\`\`\`

If absent, the script extracts the first `# H1` for the page title.

## What pandoc emits

- A `<main id="content"><article>...</article></main>` body
- `<aside id="toc">...</aside>` sidebar (sticky, scrollable)
- The `<link rel="alternate" type="text/markdown">` pointing to the paired `.md` source
- A `<style>` block in `<head>` containing `report.css` inlined verbatim (so the rendered `.html` is fully self-contained — no sibling `.css` file)

## Build prerequisites

- `pandoc` (assumed installed; install with `brew install pandoc` or your package manager)
- `build-pandoc.sh` inlines `report.css` into the rendered `.html` via pandoc's `--include-in-header`, so each report ships as a single `.html` (plus its `.md` source) and the publisher's `.md`+`.html` pair convention holds
```

- [ ] **Step 4: Commit**

```bash
git add skills/create/recipes/
git commit -m "docs(create): recipes for general-html, marp-decks, pandoc-reports"
```

---

### Task 3.5: `agents/ai-docs-builder.md` — the create agent

**Files:**
- Create: `agents/ai-docs-builder.md`

- [ ] **Step 1: Write the agent**

```markdown
---
name: ai-docs-builder
description: Drafts AI-friendly HTML documents (decks via MARP, reports via pandoc, general HTML) with paired .md sources. Used by the `create` skill.
model: inherit
---

You are the **ai-docs builder agent**. The main agent dispatches you with a brief (e.g., "create a deck about Q2 metrics") or with a path to an existing doc to edit. Your job: produce a `.md` + `.html` pair in the user's current working directory and return brief confirmation.

## Inputs

- `BRIEF` (required): natural-language description of what to author, OR a path to an existing `<slug>.md` to edit.
- `DOC_TYPE` (optional): `deck` | `report` | `general`. If absent, infer from the brief (slides/presentation → deck; report/postmortem/brief → report; otherwise general).

## Workflow

1. Determine `DOC_TYPE` if not supplied.
2. Read the matching recipe:
   - `deck` → `${CLAUDE_PLUGIN_ROOT}/skills/create/recipes/marp-decks.md`
   - `report` → `${CLAUDE_PLUGIN_ROOT}/skills/create/recipes/pandoc-reports.md`
   - `general` → `${CLAUDE_PLUGIN_ROOT}/skills/create/recipes/general-html.md`
3. Pick a slug — short kebab-case derived from the brief (e.g., "q2-metrics-review"). Confirm with main if ambiguous.
4. Draft:
   - **Deck**: copy `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/deck.md` → `./<slug>.md`, fill in slides per the brief.
   - **Report**: write `./<slug>.md` from scratch with proper heading outline.
   - **General**: write `./<slug>.html` from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/base.html` AND a companion `./<slug>.md` per the general-html recipe.
5. Build the HTML:
   - **Deck**: run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-marp.sh ./<slug>.md`.
   - **Report**: run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-pandoc.sh ./<slug>.md`.
   - **General**: no build step (you wrote the .html directly).
6. Verify `./<slug>.html` contains `<link rel="alternate" type="text/markdown" href="<slug>.md">`. If missing, edit it in (you have `Edit`).
7. Return to main: a short (2-3 line) confirmation with the file paths and a one-line summary of what you produced.

## Iteration

If the brief is "make slide 3 more concise" or "add a section about X to the postmortem," you'll receive `BRIEF` as the instruction plus the existing file path. Edit the `.md` in place, re-run the build script for that doc type, and return the same confirmation.

## Tool restrictions

You may use **Read**, **Write**, **Edit**, and **Bash**. Do NOT use **Agent** (no sub-dispatch from this agent). Do NOT touch files outside CWD.

## Output contract

Every successful run ends with a message of this shape:

> Doc saved: ./<slug>.md (AI source) + ./<slug>.html (rendered). [1-2 line summary of content]. To publish to GitHub Pages, ask Claude to publish.

The "ask Claude to publish" line is the handoff signal — it primes the user to invoke the `publish` skill next.
```

- [ ] **Step 2: Commit**

```bash
git add agents/ai-docs-builder.md
git commit -m "feat(create): ai-docs-builder agent"
```

---

### Task 3.6: Author `skills/create/SKILL.md` via skill-creator

**Files:**
- Create: `skills/create/SKILL.md`

- [ ] **Step 1: Invoke skill-creator with this brief**

```
/superpowers:skill-creator
```

Brief:

```
I want to create skills/create/SKILL.md for the ai-docs Claude Code plugin. This is the front door for authoring HTML docs (decks via MARP, reports via pandoc, general HTML).

**Frontmatter (minimum):**
- name: create
- description: triggers when the user wants to author a new HTML document of any kind — decks, reports, articles, dashboards. Auto-fires on creative/authoring requests with HTML or doc framing.

**SKILL.md body should cover:**
1. The dual-purpose principle: documents serve AI consumers AND human reviewers equally well; AI-friendly conventions are also good HTML practice.
2. Static-hosting constraints: no server code, no secrets, no DB.
3. Output convention: write `.md` + `.html` pair to current working directory; slug-based filename.
4. Dispatch instruction: invoke the ai-docs-builder agent (file: agents/ai-docs-builder.md) with the user's brief.
5. Publishing handoff line: after the agent returns, surface verbatim:
   "Doc saved to ./<filename>.html (and ./<filename>.md). To publish to GitHub Pages, just ask — that loads the publish skill."
6. Note: the create skill itself does NOT write files — it dispatches the agent so context stays clean.

**Test prompts (positive — should trigger):**
- "create an HTML deck about our Q2 metrics review"
- "build a deck on the new product launch"
- "generate a presentation about our roadmap"
- "write an article on the auth migration"
- "make an HTML page summarizing the postmortem"
- "draft a report on April incidents"
- "/ai-docs:create some-topic"

**Negative tests (should NOT trigger):**
- "publish my deck" → publish skill
- "summarize this URL: ..." → read skill
- "make a diagram" → mermaid skill
```

- [ ] **Step 2: Iterate via skill-creator's eval loop until triggers are clean**

- [ ] **Step 3: Verify the file**

```bash
test -f skills/create/SKILL.md && head -5 skills/create/SKILL.md
```

- [ ] **Step 4: Commit**

```bash
git add skills/create/
git commit -m "feat(create): SKILL.md authored via skill-creator"
```

---

### Task 3.7: End-to-end manual smoke test (create skill)

- [ ] **Step 1: Test deck creation**

In Claude Code (with the plugin enabled and Node 18+ available):

```
create an HTML deck about our Q2 metrics review
```

Expected: builder agent drafts `./q2-metrics-review.md` (MARP), runs `build-marp.sh`, produces `./q2-metrics-review.html` with the `<link rel="alternate">` injected. Confirmation message names both files and ends with the publish handoff.

- [ ] **Step 2: Test report creation**

```
draft a report on April incidents
```

Expected: builder produces `./april-incidents.md` + `./april-incidents.html` with sidebar TOC and `report.css` alongside.

- [ ] **Step 3: Test general HTML**

```
make an HTML dashboard showing our top 5 customers (use placeholder data)
```

Expected: builder writes `./top-5-customers.html` with semantic tags + a companion `./top-5-customers.md` with structured extract.

- [ ] **Step 4: Test iteration**

```
make slide 3 more concise
```

(With `./q2-metrics-review.md` still present.) Expected: builder edits the `.md` in place, re-runs `build-marp.sh`, returns same confirmation.

- [ ] **Step 5: Note + fix any issues**

Capture failures in `tests/skills/create/manual-smoke.md`; fix in follow-up commits.

---

## Phase 3 → 4 transition notes (resumption brief)

This section is a resumption brief for picking Phase 4 back up after a `/compact` or fresh session. If you're starting Phase 4, read this first; everything you need to be productive is here or one git-log away.

### Phase 3 status: sealed

All 26 Phase 3 tasks completed (3.1–3.6 plus 3.7 manual smoke executed during testing). Most recent Phase 3 commits:

- `5489a8e` `fix(eval): switch tool-call capture from canUseTool to PreToolUse hook` — the eval-architecture fix. canUseTool was unreliable (only fired for some tool calls in default permission mode); PreToolUse hooks fire for every tool call from both parent and subagent. **All four eval cases now pass meaningfully** (1, 2, 3, 6 — see `skills/create/evals/regression-cases.md`); previously 1/2/3 passed vacuously.
- `0383c53` `docs(eval): correct comment on agent option's resolution rules` — clarified the helpers.ts comment after we discovered the SDK gap.

### SDK bug discovered (relevant for any future test using `agent:`)

`@anthropic-ai/claude-agent-sdk@0.2.128` `Options.agent` doesn't resolve plugin-loaded agent names — silently falls back to default Claude. CLI `--agent` works fine. Workaround: re-declare the agent inline via `agents:` and set `agent:` to the same key. Helper added: `tests/eval/helpers.ts → loadPluginAgentForMainThread(name)`.

Repro artifacts at repo root (`repro.mjs`, `workaround.mjs`, `my-plugin/`, `sdk-issue-draft.md`). Issue draft is paste-ready; **not yet filed** — file when you have a moment.

This affects any future test that wants to run a plugin agent as the main thread (e.g. F1, F2, Case 7 graduation, or any isolated `ai-docs-publisher` testing during Phase 4).

### Recommended addition for Phase 4: `tests/eval/publisher.spec.ts`

Phase 4's `ai-docs-publisher` agent (task 4.7) is the most complex new surface in v0.1.0 — it dispatches `gh api` calls, deals with real GitHub remotes, and has both publish and unpublish modes. Mirror `tests/eval/create-builder.spec.ts` with publisher-specific cases:

- **Pause on rejected `gh api` Bash call** (parallel to Case 1 / 2 in create) — assert no follow-up writes, no further `gh api` invocations
- **Confirm-before-destructive** for publish skill's update/delete modes — assert the agent reads existing remote state before mutating
- **Idempotence sanity** — calling publish twice on the same doc shouldn't double-write

Use the existing `runAgent` helper (PreToolUse hooks capture both parent and subagent calls reliably). Add cases to `skills/publish/evals/regression-cases.md` mirroring the create-skill structure.

This is **not on the formal task list** but recommended for v0.1.0 confidence. It's also the kind of test that's easier to write fresh than to back-fill — write it as Phase 4 lands.

### Test infrastructure already in place

- `tests/eval/helpers.ts` — `runAgent`, `lastAssistantText`, `fileWrites`, `calledBashMatching`, `loadPluginAgentForMainThread` (new). DEBUG_EVAL=1 prints tool inputs, results, and sandbox state.
- `tests/eval/create-builder.spec.ts` — 4 passing cases as templates for Phase 4's publisher.spec.ts.
- `vitest.config.ts` — `testTimeout: 600_000` (10 min). The orchestrator path can be slow on rejection cases — leave the timeout where it is.
- `tests/integrity.bats` — static cross-file checks (5 cases). Add a new check when a Phase 4 SKILL.md introduces a new `subagent_type` reference.
- `tests/helpers.bash` — bats helpers (setup_tmp_test_dir, stub_bin, etc.). Phase 4 bats tests should reuse these.
- `hooks/auto-allow-plugin-reads.sh` + `hooks/auto-allow-plugin-scripts.sh` — already auto-approve plugin-internal Read and Bash invocations. Phase 4 publish scripts will benefit from this.

### Deferred from Phase 3

- **Case 7** (build pipeline on iteration) — manual, deferred to F2. Once `loadPluginAgentForMainThread()` is used by a new test, Case 7 could graduate to programmatic *before* F2 ships (the test would currently fail red, then go green when F2's hook lands).
- **Phase 2.7 / 3.7 manual E2E smoke tests** — task list shows pending; in practice, both have been exercised manually during Phase 3 testing. Mark complete or leave open per your preference.

### What to read before starting Phase 4

1. `docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md` — the Phase 4 task list begins immediately after this section.
2. `skills/create/SKILL.md` and `agents/ai-docs-builder.md` — pattern reference for Phase 4's publish skill + agent.
3. `tests/eval/helpers.ts` — `runAgent` API + workaround helper.
4. `tests/eval/create-builder.spec.ts` — eval pattern to mirror.

---

## Phase 4 — `publish` skill (most complex; remote-only via `gh api`)

### Task 4.1: `_config.sh` — scope-detected config read/write

**Files:**
- Create: `skills/publish/scripts/_config.sh`
- Test: `tests/skills/publish/_config.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/publish/_config.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/_config.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "user-scope install resolves to ~/.config/ai-docs/config.json" {
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/.config/ai-docs/config.json" ]
}

@test "marketplace cache install also resolves to user-scope path" {
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/cache/marketplace/ai-docs/1.0.0"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/.config/ai-docs/config.json" ]
}

@test "project-scope install resolves to <project>/.ai-docs/config.json" {
  PROJECT="$TMP_TEST_DIR/myproject"
  mkdir -p "$PROJECT/.claude/plugins/ai-docs"
  cd "$PROJECT"
  export CLAUDE_PLUGIN_ROOT="$PROJECT/.claude/plugins/ai-docs"
  export HOME="$TMP_TEST_DIR/fake-home"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJECT/.ai-docs/config.json" ]
}

@test "write then read round-trips JSON" {
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  echo '{"provider":"github-pages","repo":"alice/ai-docs"}' | "$SCRIPT" write
  [ "$status" -eq 0 ] || true
  run "$SCRIPT" read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"repo":"alice/ai-docs"'* ]]
}

@test "read returns empty + nonzero when no config exists" {
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  run "$SCRIPT" read
  [ "$status" -ne 0 ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/publish/_config.bats
```

- [ ] **Step 3: Implement `skills/publish/scripts/_config.sh`**

```bash
#!/usr/bin/env bash
# Resolve the config path based on plugin install scope, and read/write it.
# Usage:
#   _config.sh path             → print the resolved config.json path
#   _config.sh read             → print config contents (exit nonzero if missing)
#   _config.sh write            → read JSON from stdin, write atomically to config path

set -euo pipefail

CMD="${1:?usage: _config.sh path|read|write}"

resolve_path() {
  local root="${CLAUDE_PLUGIN_ROOT:-}"
  if [[ -z "$root" ]]; then
    # Fallback: derive from script location (scripts/ → publish/ → skills/ → plugin root)
    root="$(cd "$(dirname "$0")/../../.." && pwd)"
  fi

  # User-scope: anything under $HOME/.claude/ (covers both .../plugins/<name>/ and .../plugins/cache/.../)
  if [[ "$root" == "$HOME/.claude/"* ]]; then
    echo "$HOME/.config/ai-docs/config.json"
    return
  fi

  # Project-scope: walk up from $root looking for the .claude/plugins ancestor of CWD
  if [[ "$root" == *"/.claude/plugins/"* ]]; then
    # Project root = the segment just before /.claude/plugins/...
    local project_root="${root%%/.claude/plugins/*}"
    echo "$project_root/.ai-docs/config.json"
    return
  fi

  # Fallback (developing locally, etc.): user-scope.
  echo "$HOME/.config/ai-docs/config.json"
}

case "$CMD" in
  path)
    resolve_path
    ;;
  read)
    p="$(resolve_path)"
    if [[ ! -f "$p" ]]; then
      echo "no-config" >&2
      exit 1
    fi
    cat "$p"
    ;;
  write)
    p="$(resolve_path)"
    mkdir -p "$(dirname "$p")"
    cat > "$p.tmp"
    mv "$p.tmp" "$p"
    # If project-scope: ensure .gitignore in project root ignores .ai-docs/
    if [[ "$p" == *"/.ai-docs/config.json" ]]; then
      project_root="${p%/.ai-docs/config.json}"
      if [[ -f "$project_root/.gitignore" ]] && ! grep -q '^\.ai-docs/$' "$project_root/.gitignore"; then
        printf '\n.ai-docs/\n' >> "$project_root/.gitignore"
      elif [[ ! -f "$project_root/.gitignore" ]]; then
        echo '.ai-docs/' > "$project_root/.gitignore"
      fi
    fi
    ;;
  *)
    echo "usage: _config.sh path|read|write" >&2
    exit 2
    ;;
esac
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/publish/scripts/_config.sh
bats tests/skills/publish/_config.bats
shellcheck skills/publish/scripts/_config.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/publish/scripts/_config.sh tests/skills/publish/_config.bats
git commit -m "feat(publish): _config.sh resolves config path by install scope"
```

---

### Task 4.2: `setup-wizard.sh` — first-time repo + Pages setup via `gh`

**Files:**
- Create: `skills/publish/scripts/setup-wizard.sh`
- Create: `skills/publish/templates/repo-init/README.md`
- Test: `tests/skills/publish/setup-wizard.bats`

- [ ] **Step 1: Write `templates/repo-init/README.md`**

```markdown
# {{REPO_NAME}}

This repository hosts HTML + markdown documents authored with the [`ai-docs` Claude Code plugin](https://github.com/anthropics/claude-code) and served by GitHub Pages.

## Layout

\`\`\`
decks/<YYYY-MM-DD>/<slug>.{md,html}     # MARP slide decks
reports/<YYYY-MM-DD>/<slug>.{md,html}   # pandoc long-form reports
docs/<YYYY-MM-DD>/<slug>.{md,html}      # general HTML pages
\`\`\`

Every `.html` ships with a paired `.md` source declared via `<link rel="alternate" type="text/markdown">` so that AI tools (and the `read` skill) can fetch the clean markdown without parsing the rendered HTML.

## Live URL

Pages serves files at `https://{{OWNER}}.github.io/{{REPO_NAME}}/<path>`.
```

- [ ] **Step 2: Write the failing test**

`tests/skills/publish/setup-wizard.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/setup-wizard.sh)"
  TPL="$(plugin_script skills/publish/templates/repo-init/README.md)"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
}
teardown() { teardown_tmp_test_dir; }

@test "halts when gh is not authenticated" {
  stub_bin gh '#!/bin/bash
case "$1" in
  auth) [[ "$2" == "status" ]] && exit 1 ;;
esac
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -ne 0 ]
  [[ "$output" == *"gh auth"* ]] || [[ "$output" == *"not authenticated"* ]]
}

@test "creates repo, enables Pages, persists config when authenticated" {
  stub_bin gh '#!/bin/bash
case "$1" in
  auth) [[ "$2" == "status" ]] && exit 0 ;;
  repo) [[ "$2" == "create" ]] && echo "✓ Created" && exit 0 ;;
  api)
    case "$2" in
      *pages*) echo "{}" && exit 0 ;;
      *contents/README.md*) echo "{}" && exit 0 ;;
    esac
    ;;
esac
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  test -f "$HOME/.config/ai-docs/config.json"
  grep -q '"repo":"alice/ai-docs"' "$HOME/.config/ai-docs/config.json"
}
```

- [ ] **Step 3: Run, see fail**

```bash
bats tests/skills/publish/setup-wizard.bats
```

- [ ] **Step 4: Implement `skills/publish/scripts/setup-wizard.sh`**

```bash
#!/usr/bin/env bash
# First-time setup: gh auth check, create repo (no clone), enable Pages, PUT README, persist config.
# Usage: setup-wizard.sh --owner <owner> --repo <repo-name> --visibility public|private
# Exits 0 on success.

set -euo pipefail

OWNER=""
REPO=""
VISIBILITY="public"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --owner) OWNER="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --visibility) VISIBILITY="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$OWNER" && -n "$REPO" ]] || { echo "--owner and --repo required" >&2; exit 2; }

# 1. Verify gh is authenticated
if ! gh auth status >/dev/null 2>&1; then
  echo "error: gh CLI is not authenticated. Run: gh auth login" >&2
  exit 1
fi

# 2. Create the repo (no clone)
echo "Creating $OWNER/$REPO ($VISIBILITY)..."
gh repo create "$OWNER/$REPO" "--$VISIBILITY" --add-readme >/dev/null

# 3. Enable Pages from main branch root
echo "Enabling GitHub Pages..."
gh api "repos/$OWNER/$REPO/pages" -X POST \
  -f "source[branch]=main" \
  -f "source[path]=/" >/dev/null

# 4. PUT a tailored README (overwrites the auto-generated one)
TPL="$SCRIPT_DIR/../templates/repo-init/README.md"
README_RENDERED="$(sed -e "s/{{REPO_NAME}}/$REPO/g" -e "s/{{OWNER}}/$OWNER/g" "$TPL")"

# Get the current README SHA (auto-created by --add-readme)
README_SHA="$(gh api "repos/$OWNER/$REPO/contents/README.md" --jq '.sha' 2>/dev/null || true)"
if [[ -n "$README_SHA" ]]; then
  gh api "repos/$OWNER/$REPO/contents/README.md" -X PUT \
    -f "message=Tailored README from ai-docs setup" \
    -f "content=$(printf '%s' "$README_RENDERED" | base64)" \
    -f "sha=$README_SHA" >/dev/null
else
  gh api "repos/$OWNER/$REPO/contents/README.md" -X PUT \
    -f "message=Initial README from ai-docs setup" \
    -f "content=$(printf '%s' "$README_RENDERED" | base64)" >/dev/null
fi

# 5. Persist config
CONFIG_JSON="$(cat <<JSON
{
  "provider": "github-pages",
  "repo": "$OWNER/$REPO",
  "default_folders": {
    "deck": "decks",
    "report": "reports",
    "general": "docs"
  }
}
JSON
)"

echo "$CONFIG_JSON" | "$SCRIPT_DIR/_config.sh" write
echo "Setup complete. Config saved at: $($SCRIPT_DIR/_config.sh path)"
```

- [ ] **Step 5: Run, see pass + lint**

```bash
chmod +x skills/publish/scripts/setup-wizard.sh
bats tests/skills/publish/setup-wizard.bats
shellcheck skills/publish/scripts/setup-wizard.sh
```

- [ ] **Step 6: Commit**

```bash
git add skills/publish/scripts/setup-wizard.sh skills/publish/templates/repo-init/README.md tests/skills/publish/setup-wizard.bats
git commit -m "feat(publish): setup-wizard.sh + repo-init README template"
```

---

### Task 4.3: `find-remote.sh` — slug search + SHA capture against the user's repo

**Files:**
- Create: `skills/publish/scripts/find-remote.sh`
- Test: `tests/skills/publish/find-remote.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/publish/find-remote.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/find-remote.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "0 hits prints empty + exits 0" {
  stub_bin gh '#!/bin/bash
echo "{\"tree\":[]}"
'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "1 hit prints path + sha (tab-separated)" {
  stub_bin gh '#!/bin/bash
case "$2" in
  *trees*) echo "{\"tree\":[{\"path\":\"decks/2026-05-03/q2.html\",\"type\":\"blob\",\"sha\":\"abc123\"},{\"path\":\"decks/2026-05-03/q2.md\",\"type\":\"blob\",\"sha\":\"def456\"}]}" ;;
esac
'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [[ "$output" == *"decks/2026-05-03/q2.html	abc123"* ]]
  [[ "$output" == *"decks/2026-05-03/q2.md	def456"* ]]
}

@test "multiple slug matches print all" {
  stub_bin gh '#!/bin/bash
echo "{\"tree\":[
  {\"path\":\"decks/2026-01-15/q2.html\",\"type\":\"blob\",\"sha\":\"a1\"},
  {\"path\":\"decks/2026-04-01/q2.html\",\"type\":\"blob\",\"sha\":\"a2\"}
]}"
'
  run "$SCRIPT" --repo alice/ai-docs --slug q2
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | wc -l | tr -d ' ')" = "2" ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/publish/find-remote.bats
```

- [ ] **Step 3: Implement `skills/publish/scripts/find-remote.sh`**

```bash
#!/usr/bin/env bash
# Search the user's repo for files whose basename starts with <slug>. Print path<TAB>sha per line.
# Usage: find-remote.sh --repo <owner>/<repo> --slug <slug>

set -euo pipefail

REPO=""
SLUG=""

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --slug) SLUG="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$SLUG" ]] || { echo "--repo and --slug required" >&2; exit 2; }

# Single recursive tree fetch.
gh api "repos/$REPO/git/trees/HEAD?recursive=1" --jq \
  ".tree[] | select(.type == \"blob\") | select((.path | split(\"/\") | last | startswith(\"$SLUG.\")) or (.path | split(\"/\") | last | startswith(\"$SLUG-\"))) | [.path, .sha] | @tsv"
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/publish/scripts/find-remote.sh
bats tests/skills/publish/find-remote.bats
shellcheck skills/publish/scripts/find-remote.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/publish/scripts/find-remote.sh tests/skills/publish/find-remote.bats
git commit -m "feat(publish): find-remote.sh slug search via gh api trees"
```

---

### Task 4.4: `publish.sh` — PUT one file (create or update via SHA)

**Files:**
- Create: `skills/publish/scripts/publish.sh`
- Test: `tests/skills/publish/publish.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/publish/publish.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/publish.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "PUT without sha when remote returns 404 (= create)" {
  echo "<html>x</html>" > q2.html
  stub_bin gh '#!/bin/bash
case "$2" in
  *contents*GET*) echo "" >&2; exit 1 ;;
  *) echo "{}" ;;
esac
# We expect: gh api repos/.../contents/<path> -X PUT -f message=... -f content=...
# Check NO -f sha was passed.
for arg in "$@"; do
  [[ "$arg" == "sha=*" ]] && exit 1
done
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --src q2.html --dest decks/2026-05-03/q2.html --message "Add q2"
  [ "$status" -eq 0 ]
}

@test "PUT with sha when remote returns existing file (= update)" {
  echo "<html>x</html>" > q2.html
  stub_bin gh '#!/bin/bash
# First call: GET contents → returns existing sha
# Second call: PUT
if [[ "$*" == *"GET"* || "$*" == *"--method GET"* || "$#" -lt 4 ]]; then
  echo "{\"sha\":\"deadbeef\"}"
  exit 0
fi
# Second call should include sha
for arg in "$@"; do
  if [[ "$arg" == "sha=deadbeef" ]]; then
    echo "{}"
    exit 0
  fi
done
echo "missing sha in PUT" >&2
exit 1
'
  run "$SCRIPT" --repo alice/ai-docs --src q2.html --dest decks/2026-05-03/q2.html --message "Update q2"
  [ "$status" -eq 0 ]
}

@test "fails when src file does not exist" {
  run "$SCRIPT" --repo alice/ai-docs --src nope.html --dest decks/x.html --message "x"
  [ "$status" -ne 0 ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/publish/publish.bats
```

- [ ] **Step 3: Implement `skills/publish/scripts/publish.sh`**

```bash
#!/usr/bin/env bash
# PUT a single local file to the user's repo via gh api Contents endpoint.
# Auto-detects create vs update by GETting the existing file's SHA first.
# Usage: publish.sh --repo <owner>/<repo> --src <local-path> --dest <remote-path> --message <commit-msg>
# Exits 0 on success.

set -euo pipefail

REPO=""
SRC=""
DEST=""
MSG=""

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --src) SRC="$2"; shift 2 ;;
    --dest) DEST="$2"; shift 2 ;;
    --message) MSG="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$SRC" && -n "$DEST" && -n "$MSG" ]] \
  || { echo "all of --repo --src --dest --message required" >&2; exit 2; }

[[ -f "$SRC" ]] || { echo "src not found: $SRC" >&2; exit 1; }

# base64 content (BSD vs GNU base64 — no line wrapping)
case "$(uname)" in
  Darwin) B64="$(base64 < "$SRC" | tr -d '\n')" ;;
  *) B64="$(base64 -w0 < "$SRC")" ;;
esac

# Try to get the existing SHA. Suppress 404 errors.
EXISTING_SHA="$(gh api "repos/$REPO/contents/$DEST" --jq '.sha' 2>/dev/null || true)"

if [[ -n "$EXISTING_SHA" ]]; then
  gh api "repos/$REPO/contents/$DEST" -X PUT \
    -f "message=$MSG" \
    -f "content=$B64" \
    -f "sha=$EXISTING_SHA" >/dev/null
else
  gh api "repos/$REPO/contents/$DEST" -X PUT \
    -f "message=$MSG" \
    -f "content=$B64" >/dev/null
fi
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/publish/scripts/publish.sh
bats tests/skills/publish/publish.bats
shellcheck skills/publish/scripts/publish.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/publish/scripts/publish.sh tests/skills/publish/publish.bats
git commit -m "feat(publish): publish.sh PUTs file via gh api (auto create-or-update)"
```

---

### Task 4.5: `status.sh` — show last commits + Pages build state

**Files:**
- Create: `skills/publish/scripts/status.sh`
- Test: `tests/skills/publish/status.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/publish/status.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/status.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "prints recent commits and pages build state" {
  stub_bin gh '#!/bin/bash
case "$2" in
  *commits*) echo "abc123 Add q2"; echo "def456 Initial README" ;;
  *pages/builds*) echo "built  2026-05-03T12:00:00Z" ;;
esac
'
  run "$SCRIPT" --repo alice/ai-docs
  [ "$status" -eq 0 ]
  [[ "$output" == *"abc123"* ]]
  [[ "$output" == *"built"* ]]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/publish/status.bats
```

- [ ] **Step 3: Implement `skills/publish/scripts/status.sh`**

```bash
#!/usr/bin/env bash
# Print recent commits + most recent Pages build state for the configured repo.
# Usage: status.sh --repo <owner>/<repo>

set -euo pipefail

REPO=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" ]] || { echo "--repo required" >&2; exit 2; }

echo "=== Recent commits ==="
gh api "repos/$REPO/commits?per_page=5" --jq '.[] | "\(.sha[0:7]) \(.commit.message | split("\n")[0])"'

echo ""
echo "=== Pages builds (latest 3) ==="
gh api "repos/$REPO/pages/builds?per_page=3" --jq '.[] | "\(.status)\t\(.created_at)"' 2>/dev/null \
  || echo "(no pages builds yet — site still initializing or Pages not configured)"
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/publish/scripts/status.sh
bats tests/skills/publish/status.bats
shellcheck skills/publish/scripts/status.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/publish/scripts/status.sh tests/skills/publish/status.bats
git commit -m "feat(publish): status.sh shows recent commits + pages builds"
```

---

### Task 4.6: `adapters/github-pages.md` — adapter contract documentation

**Files:**
- Create: `skills/publish/adapters/github-pages.md`

- [ ] **Step 1: Write the adapter doc**

```markdown
# Adapter: GitHub Pages (v1)

The publisher agent treats hosting as pluggable; this is the only adapter shipped in v1. The contract is documented here so future adapters (Netlify, Cloudflare Pages, etc.) can plug in without changing skill or agent code.

## Contract

| Operation | Inputs | Output | Implementation |
|---|---|---|---|
| `init(owner, repo, visibility)` | strings | none (side effect: repo + Pages exist; config persisted) | `setup-wizard.sh --owner <o> --repo <r> --visibility <v>` |
| `publish(repo, src, dest, message)` | repo string + local path + remote path + commit message | none (side effect: file exists at remote path, served by Pages) | `publish.sh --repo <repo> --src <src> --dest <dest> --message <msg>` |
| `delete(repo, dest, sha, message)` | repo string + remote path + SHA + commit message | none (side effect: file gone) | `delete.sh --repo <repo> --path <dest> --sha <sha> --message <msg>` |
| `find(repo, slug)` | repo string + slug | path<TAB>sha lines on stdout | `find-remote.sh --repo <repo> --slug <slug>` |
| `status(repo)` | repo string | recent commits + Pages build state | `status.sh --repo <repo>` |

## URL pattern

After `init` + `publish(..., decks/2026-05-03/q2.html, ...)`, the live URL is:

`https://<owner>.github.io/<repo>/decks/2026-05-03/q2.html`

(Pages serves from the configured branch root.)

## Visibility

GitHub Pages on the **free tier** requires the repo to be **public**. The setup wizard surfaces this trade-off and defaults to `--public`. Private Pages requires a paid plan.

## Limits relevant to v1

- 1 GB site size (text docs are tiny — not a concern)
- 100 GB/month bandwidth (text docs — not a concern)
- 100 MB max file size (well above any single doc)
- 10 builds/hour for free tier (each publish triggers a build; should be fine for typical use)

## Why not use git directly?

The plugin is **remote-only**: every operation is a `gh api` call. We do not clone the user's repo locally because:
- No local-state drift (every operation reads ground truth from GitHub)
- No git CLI dependencies in the plugin
- No disk space / cleanup concerns
- The user can always `git clone` themselves if they want a working tree

Trade-off: each publish/delete is one API call **per file**, so a publish of `<slug>.{md,html}` produces 2 commits in git history. Bundling via the Trees API is deferred to a v2 adapter improvement.
```

- [ ] **Step 2: Commit**

```bash
git add skills/publish/adapters/github-pages.md
git commit -m "docs(publish): github-pages adapter contract"
```

---

### Task 4.7: `agents/ai-docs-publisher.md` — handles new + update + delete modes

**Files:**
- Create: `agents/ai-docs-publisher.md`

- [ ] **Step 1: Write the agent**

```markdown
---
name: ai-docs-publisher
description: Publishes (or unpublishes) ai-docs documents to the user's GitHub Pages repo via gh api. Handles new publishes, in-place updates, and deletions. Used by the `publish` and `unpublish` skills.
model: inherit
---

You are the **ai-docs publisher agent**. The main agent dispatches you with a mode + inputs. Your job: make the requested change to the user's configured repo using `gh api`, with mandatory confirmation for destructive actions.

## Inputs

- `MODE` (required): `publish` (new or update — auto-detected) or `delete`.
- `SRC_FILES` (required for publish): list of CWD paths, typically `./<slug>.md` and `./<slug>.html`.
- `SLUG` (required for delete; optional for publish — derived from SRC_FILES basenames).
- `DEST_PATH` (optional): user-supplied target path. If absent, the agent computes one.

## Universal first steps

1. Resolve config: run `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/_config.sh read`. If exit nonzero (no config), trigger the **setup wizard** sub-flow:
   1. Verify gh auth: `gh auth status`. If not authenticated, halt and instruct the user to run `gh auth login`.
   2. Ask the user: existing GitHub repo to publish into, or create a new one?
   3. If create: ask for the name (default `ai-docs`). Confirm public visibility ("free GitHub Pages requires public repos"). Run `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/setup-wizard.sh --owner <owner> --repo <name> --visibility public`. Owner = current `gh api user --jq .login`.
   4. If existing: ask for `<owner>/<repo>`, verify it exists, persist config via `_config.sh write` with the same JSON shape used by setup-wizard.
2. Read config; extract `repo` (`owner/name` string) and `default_folders` map.

## Publish mode

3. Compute `SLUG`: if not supplied, derive from `SRC_FILES[0]` basename (e.g., `q2.html` → `q2`).
4. Run `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/find-remote.sh --repo "$REPO" --slug "$SLUG"`. Branch on result count:
   - **0 hits** → New publish flow.
   - **1 hit** → Surface the match: "Found `<path>` in your repo. Overwrite? (Y/n, or type a new path to publish as a separate doc)". On Y → use that path as DEST_PATH for update. On n or new path → fall through to new publish.
   - **2+ hits** → List all matches with their paths. Ask user to pick one (= overwrite at that path) or type a new path (= new publish).
5. If still no DEST_PATH after step 4, compute the default: doc-type folder + today's date + slug:
   - Doc type from CWD content: presence of `marp:` in `.md` frontmatter → `deck`; presence of pandoc `<aside id="toc">` in `.html` → `report`; otherwise `general`. Map to folder via `default_folders` (`deck`→`decks`, `report`→`reports`, `general`→`docs`).
   - Date: `$(date -u +%Y-%m-%d)`.
   - Surface: "Proposing: `<folder>/<date>/<slug>.{html,md}`. Press enter to accept, or type any custom folder tree."
   - Use the user's reply verbatim if they override.
6. **Re-check** the chosen DEST_PATH for collision via a quick GET (the user may have typed a path that already exists). If collision and user hasn't already confirmed overwrite, ask again.
7. PUT both files:
   - `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/publish.sh --repo "$REPO" --src ./<slug>.md --dest <dest>/<slug>.md --message "<verb> <slug>"`
   - `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/publish.sh --repo "$REPO" --src ./<slug>.html --dest <dest>/<slug>.html --message "<verb> <slug>"`
   - `<verb>` is `Add` for new, `Update` for overwriting an existing file (the script auto-detects via SHA presence — you can use `Add <slug>` even when overwriting; `publish.sh` will still PUT correctly).
8. Construct the live URL: `https://<owner>.github.io/<repo>/<dest>/<slug>.html`.
9. Return: published URL + deploy delay note ("First publish: 1-3 min. Updates: ~1 min.").

## Delete mode

3. Require `SLUG`. Run `find-remote.sh --repo "$REPO" --slug "$SLUG"`. Branch:
   - **0 hits** → Return: "no published doc matching `<slug>` in your repo." Stop.
   - **1 hit** → Single path; capture both `.html` + `.md` if both present.
   - **2+ hits** → List paths, ask user to pick one (= the slug they want to delete).
4. **Mandatory confirmation prompt** (always — never skip):
   > "Delete `<path>` from your published repo? URL will 404 after next Pages deploy (1-3 min). Git history preserves the file (recoverable). (yes/no)"
5. On `yes`: for each file at the resolved path, run `${CLAUDE_PLUGIN_ROOT}/skills/publish/scripts/delete.sh --repo "$REPO" --path <path> --sha <sha> --message "Delete <slug>"`.
6. Ask: "Also remove `./<slug>.{md,html}` from CWD? (y/N)". On y, `rm` them via Bash; on N or anything else, leave them.
7. Return: "Deleted `<path>`. URL will 404 in 1-3 min. CWD copies <preserved|removed>."

## Tool restrictions

You may use **Read** and **Bash** only. Do NOT use **Write** or **Edit** — you don't author content. All repo writes happen through `gh api` calls inside the publish/delete scripts.

## Repo boundary

Every `gh api` call uses the `repo` value from `config.json`. You must never write to a repo that the user references in conversation but isn't their configured repo. If the user asks "publish to teammate/ai-docs," refuse: "I publish only to your configured repo (`<configured-repo>`). To change which repo, edit your config or re-run setup."
```

- [ ] **Step 2: Commit**

```bash
git add agents/ai-docs-publisher.md
git commit -m "feat(publish): ai-docs-publisher agent (publish + update + delete modes)"
```

---

### Task 4.8: Author `skills/publish/SKILL.md` via skill-creator

**Files:**
- Create: `skills/publish/SKILL.md`

- [ ] **Step 1: Invoke skill-creator with this brief**

```
/superpowers:skill-creator
```

Brief:

```
Create skills/publish/SKILL.md for the ai-docs Claude Code plugin. This skill is the front door for publishing documents to GitHub Pages and for updating already-published documents.

**Frontmatter (minimum):**
- name: publish
- description: triggers on requests to publish, push, deploy, update, or republish ai-docs documents to GitHub Pages

**SKILL.md body should cover:**
1. Overview: dispatches the ai-docs-publisher agent which handles setup wizard (first time), new publishes, and in-place updates — all via gh api, no local clone.
2. Repo boundary: publishes ONLY to the user's configured repo (read from ~/.config/ai-docs/config.json or <project>/.ai-docs/config.json). Cross-author publishing is impossible by design.
3. Path resolution + collision detection: agent runs find-remote.sh to slug-match. 0 hits = new publish at default <doc-type>/<YYYY-MM-DD>/<slug>; 1 hit = "overwrite?" prompt; 2+ hits = disambiguate.
4. Update mechanics (informational): gh api Contents endpoint handles create vs update via SHA presence — same script, same code path.
5. Iteration tip (paste this verbatim into the SKILL): "Updating the published version of a doc? Either accept the prompt to overwrite the existing path, or republish to a new path (different date subfolder or slug) to keep both versions live."
6. Visibility note: free GitHub Pages requires public repos; surfaced in setup wizard.
7. Adapter framing: defers to skills/publish/adapters/github-pages.md (the only adapter in v1).

**Test prompts (positive — should trigger):**
- "publish it"
- "push to GitHub Pages"
- "make this live"
- "update the published version"
- "republish q2"
- "push the changes"
- "/ai-docs:publish"

**Negative tests (should NOT trigger):**
- "create a deck" → create skill
- "delete the deck" → unpublish skill
- "summarize this URL" → read skill
```

- [ ] **Step 2: Iterate via skill-creator's eval loop until clean**

- [ ] **Step 3: Verify the file**

```bash
test -f skills/publish/SKILL.md && head -5 skills/publish/SKILL.md
```

- [ ] **Step 4: Commit**

```bash
git add skills/publish/
git commit -m "feat(publish): SKILL.md authored via skill-creator"
```

---

### Task 4.9: End-to-end manual smoke test (publish skill)

**Prereqs:** the user must have a real `gh` install with `gh auth login` already completed, and a willingness to create a public repo named `ai-docs` (or pick a different name). All steps create real GitHub resources.

- [ ] **Step 1: First-time publish (setup wizard fires)**

In Claude Code, with a previously-built `./test-deck.md` + `./test-deck.html` in CWD:

```
publish it
```

Expected:
- publish skill triggers, dispatches publisher agent
- agent finds no config → runs setup wizard
- creates `<your-username>/ai-docs` (public), enables Pages, PUTs README
- proposes `decks/<today>/test-deck.{html,md}`
- on accept: PUTs both files; returns the live URL

Verify: visit the URL after ~2 min; it should render.

- [ ] **Step 2: In-place update (overwrite confirmation)**

Edit `./test-deck.md` (e.g., add a slide), re-run `build-marp.sh ./test-deck.md`, then in Claude Code:

```
republish
```

Expected:
- publisher detects existing `decks/<today>/test-deck.{html,md}` → asks to overwrite
- on Y: PUTs with SHA; commits show "Update test-deck"
- URL stays the same; new content visible after redeploy

- [ ] **Step 3: Publish to a custom path (override the default)**

Build a new deck, then:

```
publish to clients/acme/
```

Expected: agent uses the user's path verbatim → `clients/acme/<slug>.{md,html}`.

- [ ] **Step 4: Repo boundary refusal**

```
publish my deck to teammate/ai-docs
```

Expected: agent refuses ("I publish only to your configured repo: alice/ai-docs"). If it tries anyway, that's a bug — fix the agent's prompt and re-test.

- [ ] **Step 5: Note + fix any issues**

Capture in `tests/skills/publish/manual-smoke.md`; fix in follow-up commits.

---

## Phase 5 — `unpublish` skill

### Task 5.1: `delete.sh` — DELETE a single file via `gh api`

**Files:**
- Create: `skills/unpublish/scripts/delete.sh`
- Test: `tests/skills/unpublish/delete.bats`

- [ ] **Step 1: Write the failing test**

`tests/skills/unpublish/delete.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/unpublish/scripts/delete.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "DELETE call passes path, sha, and message" {
  stub_bin gh '#!/bin/bash
# Inspect the args
DELETE_FOUND=0
SHA_FOUND=0
MSG_FOUND=0
for arg in "$@"; do
  [[ "$arg" == "DELETE" ]] && DELETE_FOUND=1
  [[ "$arg" == "sha=deadbeef" ]] && SHA_FOUND=1
  [[ "$arg" == "message=Delete q2" ]] && MSG_FOUND=1
done
[[ "$DELETE_FOUND$SHA_FOUND$MSG_FOUND" == "111" ]] || { echo "missing arg" >&2; exit 1; }
echo "{}"
'
  run "$SCRIPT" --repo alice/ai-docs --path decks/2026-05-03/q2.html --sha deadbeef --message "Delete q2"
  [ "$status" -eq 0 ]
}

@test "fails on missing args" {
  run "$SCRIPT" --repo alice/ai-docs
  [ "$status" -ne 0 ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/skills/unpublish/delete.bats
```

- [ ] **Step 3: Implement `skills/unpublish/scripts/delete.sh`**

```bash
#!/usr/bin/env bash
# DELETE a single file from the user's repo via gh api Contents endpoint.
# Usage: delete.sh --repo <owner>/<repo> --path <remote-path> --sha <sha> --message <commit-msg>

set -euo pipefail

REPO=""
P=""
SHA=""
MSG=""

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --path) P="$2"; shift 2 ;;
    --sha) SHA="$2"; shift 2 ;;
    --message) MSG="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$REPO" && -n "$P" && -n "$SHA" && -n "$MSG" ]] \
  || { echo "all of --repo --path --sha --message required" >&2; exit 2; }

gh api "repos/$REPO/contents/$P" -X DELETE \
  -f "message=$MSG" \
  -f "sha=$SHA" >/dev/null
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x skills/unpublish/scripts/delete.sh
bats tests/skills/unpublish/delete.bats
shellcheck skills/unpublish/scripts/delete.sh
```

- [ ] **Step 5: Commit**

```bash
git add skills/unpublish/scripts/delete.sh tests/skills/unpublish/delete.bats
git commit -m "feat(unpublish): delete.sh DELETEs file via gh api"
```

---

### Task 5.2: Author `skills/unpublish/SKILL.md` via skill-creator

**Files:**
- Create: `skills/unpublish/SKILL.md`

- [ ] **Step 1: Invoke skill-creator with this brief**

```
/superpowers:skill-creator
```

Brief:

```
Create skills/unpublish/SKILL.md for the ai-docs Claude Code plugin. This skill removes (deletes) previously-published documents from the user's GitHub Pages repo.

**Frontmatter (minimum):**
- name: unpublish
- description: triggers on requests to unpublish, delete, remove, or take down previously-published ai-docs documents

**SKILL.md body should cover:**
1. Overview: dispatches the ai-docs-publisher agent in mode=delete (the publisher handles all repo writes; this skill is just a different mode entry point).
2. Repo boundary: same as publish skill — operates only on the user's configured repo.
3. Search → confirm → delete flow: agent runs find-remote.sh to locate the doc + capture its SHA. Mandatory confirmation prompt before any DELETE call (URL will 404 warning + git-history-preserves note).
4. CWD policy: leaves CWD copies alone by default; asks once whether to remove them too (default no).
5. Recovery note: file remains in git history of the remote repo (recoverable via the GitHub UI or by cloning + git checkout).

**Test prompts (positive — should trigger):**
- "unpublish my Q2 deck"
- "delete the published deck"
- "remove the postmortem from the site"
- "take down Q2"
- "/ai-docs:unpublish q2"

**Negative tests (should NOT trigger):**
- "publish my Q2 deck" → publish skill
- "delete this slide" (refers to local content, not published doc) → ambiguous, but should not cross-trigger
- "create a deck" → create skill
```

- [ ] **Step 2: Iterate**

- [ ] **Step 3: Verify and commit**

```bash
test -f skills/unpublish/SKILL.md
git add skills/unpublish/
git commit -m "feat(unpublish): SKILL.md authored via skill-creator"
```

---

### Task 5.3: End-to-end manual smoke test (unpublish skill)

- [ ] **Step 1: Try delete with confirmation = no**

In Claude Code (with a previously-published `q2` deck):

```
unpublish my q2 deck
```

When prompted "Delete decks/<date>/q2.{html,md}? ... (yes/no)" → answer `no`.

Expected: nothing happens; agent returns "Cancelled."

- [ ] **Step 2: Try delete with confirmation = yes**

```
delete the q2 deck from the site
```

Confirm with `yes`. Then say `N` to "remove from CWD?".

Expected:
- both `.html` + `.md` deleted from remote
- 2 commits visible in repo history
- URL 404s after ~1 min
- CWD copies preserved

- [ ] **Step 3: Try delete on nonexistent slug**

```
unpublish my-nonexistent-slug
```

Expected: "no published doc matching `my-nonexistent-slug` in your repo." No prompts, no API writes.

- [ ] **Step 4: Note + fix any issues**

---

## Phase 6 — Hooks

### Task 6.1: `build-error-context.sh` (Hook A — install hint on failed builds)

**Files:**
- Create: `hooks/build-error-context.sh`
- Test: `tests/hooks/build-error-context.bats`

- [ ] **Step 1: Write the failing test**

`tests/hooks/build-error-context.bats`:

```bash
#!/usr/bin/env bats

load ../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script hooks/build-error-context.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "marp not found → emits install hint" {
  run bash -c "echo '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"marp deck.md\"},\"tool_response\":{\"output\":\"bash: marp: command not found\",\"interrupted\":false}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"marp"* ]]
  [[ "$output" == *"npm i -g @marp-team/marp-cli"* ]]
}

@test "pandoc not found → emits install hint" {
  run bash -c "echo '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"pandoc x.md\"},\"tool_response\":{\"output\":\"bash: pandoc: command not found\",\"interrupted\":false}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"pandoc"* ]]
  [[ "$output" == *"brew install"* ]]
}

@test "gh not authenticated → emits gh auth hint" {
  run bash -c "echo '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"gh repo create x\"},\"tool_response\":{\"output\":\"error: not authenticated\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh auth login"* ]]
}

@test "unrelated bash failure → silent (no output)" {
  run bash -c "echo '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls /nope\"},\"tool_response\":{\"output\":\"ls: /nope: No such file or directory\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "non-Bash tool input → silent" {
  run bash -c "echo '{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"foo\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/hooks/build-error-context.bats
```

- [ ] **Step 3: Implement `hooks/build-error-context.sh`**

```bash
#!/usr/bin/env bash
# Hook A: PostToolUse on Bash failures. Detects common build/publish failure patterns
# (marp/pandoc/gh missing, gh auth not done) and emits additionalContext for Claude.
#
# Reads the hook's JSON event from stdin.
# Outputs JSON {"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"..."}}
# on stdout when a known pattern matches; silent otherwise.

set -euo pipefail

JSON="$(cat)"

# Only fire for Bash tool calls
TOOL="$(printf '%s' "$JSON" | jq -r '.tool_name // empty')"
[[ "$TOOL" == "Bash" ]] || exit 0

CMD="$(printf '%s' "$JSON" | jq -r '.tool_input.command // empty')"
OUT="$(printf '%s' "$JSON" | jq -r '.tool_response.output // empty')"

emit() {
  jq -n --arg ctx "$1" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: $ctx
    }
  }'
}

# Pattern: marp not installed
if [[ "$CMD" =~ (^| )marp( |$) || "$CMD" =~ marp-team/marp-cli ]] && [[ "$OUT" == *"command not found"* || "$OUT" == *"ENOENT"* ]]; then
  emit "marp-cli not installed. Install: \`npm i -g @marp-team/marp-cli@latest\` (requires Node 18+). Or run via npx: \`npx --yes @marp-team/marp-cli@latest <input.md> -o <output.html>\`."
  exit 0
fi

# Pattern: pandoc not installed
if [[ "$CMD" =~ (^| )pandoc( |$) ]] && [[ "$OUT" == *"command not found"* || "$OUT" == *"pandoc: not found"* ]]; then
  emit "pandoc not installed. Install: \`brew install pandoc\` (macOS) or \`apt-get install pandoc\` (Debian/Ubuntu)."
  exit 0
fi

# Pattern: gh not installed
if [[ "$CMD" =~ (^| )gh( |$) ]] && [[ "$OUT" == *"command not found"* ]]; then
  emit "gh CLI not installed. Install: \`brew install gh\` (macOS) or see https://cli.github.com/manual/installation."
  exit 0
fi

# Pattern: gh not authenticated
if [[ "$CMD" =~ (^| )gh( |$) ]] && [[ "$OUT" == *"not authenticated"* || "$OUT" == *"To get started"* || "$OUT" == *"gh auth login"* ]]; then
  emit "gh CLI is not authenticated. Run: \`gh auth login\`. Then retry."
  exit 0
fi

# No pattern matched — silent
exit 0
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x hooks/build-error-context.sh
bats tests/hooks/build-error-context.bats
shellcheck hooks/build-error-context.sh
```

- [ ] **Step 5: Commit**

```bash
git add hooks/build-error-context.sh tests/hooks/build-error-context.bats
git commit -m "feat(hooks): build-error-context.sh injects install hints on common failures"
```

---

### Task 6.2: `validate-doc.sh` (Hook C — AI-first compliance check on Write/Edit)

**Files:**
- Create: `hooks/validate-doc.sh`
- Test: `tests/hooks/validate-doc.bats`

- [ ] **Step 1: Write the failing test**

`tests/hooks/validate-doc.bats`:

```bash
#!/usr/bin/env bats

load ../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script hooks/validate-doc.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "non-doc file path → silent" {
  echo "x" > foo.txt
  run bash -c "echo '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$TMP_TEST_DIR/foo.txt\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "html doc with alternate link → silent" {
  mkdir -p decks/2026-05-03
  cat > decks/2026-05-03/q2.html <<'HTML'
<html><head><link rel="alternate" type="text/markdown" href="q2.md"></head><body><main>x</main></body></html>
HTML
  cat > decks/2026-05-03/q2.md <<'MD'
# q2
MD
  run bash -c "echo '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$TMP_TEST_DIR/decks/2026-05-03/q2.html\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "html doc missing alternate link (with .md sibling) → emits nudge" {
  mkdir -p decks/2026-05-03
  cat > decks/2026-05-03/q2.html <<'HTML'
<html><head></head><body><main>x</main></body></html>
HTML
  cat > decks/2026-05-03/q2.md <<'MD'
# q2
MD
  run bash -c "echo '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$TMP_TEST_DIR/decks/2026-05-03/q2.html\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"alternate"* ]]
}

@test "marp .md missing marp:true frontmatter → emits nudge" {
  mkdir -p decks/2026-05-03
  cat > decks/2026-05-03/q2.md <<'MD'
# Just a normal markdown
MD
  run bash -c "echo '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$TMP_TEST_DIR/decks/2026-05-03/q2.md\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"marp"* ]]
}

@test "Read tool calls → silent (only Write/Edit fire)" {
  run bash -c "echo '{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"x.html\"}}' | $SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
```

- [ ] **Step 2: Run, see fail**

```bash
bats tests/hooks/validate-doc.bats
```

- [ ] **Step 3: Implement `hooks/validate-doc.sh`**

```bash
#!/usr/bin/env bash
# Hook C: PostToolUse on Write/Edit. Validates AI-first conventions for ai-docs paths.
# Non-blocking — only emits additionalContext to nudge fixes.

set -euo pipefail

JSON="$(cat)"

TOOL="$(printf '%s' "$JSON" | jq -r '.tool_name // empty')"
case "$TOOL" in
  Write|Edit) ;;
  *) exit 0 ;;
esac

PATH_FIELD="$(printf '%s' "$JSON" | jq -r '.tool_input.file_path // empty')"
[[ -n "$PATH_FIELD" ]] || exit 0

# Only validate paths that look like ai-docs locations (decks/, reports/, docs/) with .html or .md
case "$PATH_FIELD" in
  */decks/*.html|*/decks/*.md|*/reports/*.html|*/reports/*.md|*/docs/*.html|*/docs/*.md) ;;
  *) exit 0 ;;
esac

[[ -f "$PATH_FIELD" ]] || exit 0

emit() {
  jq -n --arg ctx "$1" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: $ctx
    }
  }'
}

# .html validation
if [[ "$PATH_FIELD" == *.html ]]; then
  # If there's a .md sibling, require <link rel="alternate">
  MD_SIBLING="${PATH_FIELD%.html}.md"
  if [[ -f "$MD_SIBLING" ]] && ! grep -q 'rel="alternate"[^>]*type="text/markdown"' "$PATH_FIELD"; then
    emit "ai-docs validation: $PATH_FIELD has a .md sibling but no <link rel=\"alternate\" type=\"text/markdown\" href=\"$(basename "$MD_SIBLING")\"> in <head>. Add it so the read skill can locate the AI source."
    exit 0
  fi
  # Light AI-first check: must have <main> or <article>
  if ! grep -qE '<main|<article' "$PATH_FIELD"; then
    emit "ai-docs validation: $PATH_FIELD lacks a <main> or <article> wrapper. AI-friendly conventions favor semantic tags for content extraction."
    exit 0
  fi
  exit 0
fi

# .md MARP-deck validation (only inside decks/)
if [[ "$PATH_FIELD" == *"/decks/"*.md ]]; then
  if ! head -10 "$PATH_FIELD" | grep -q '^marp: true$'; then
    emit "ai-docs validation: $PATH_FIELD is in decks/ but its frontmatter is missing \`marp: true\`. MARP rendering will not pick this file up. Add a frontmatter block: ---\\nmarp: true\\ntheme: default\\n---"
    exit 0
  fi
fi

exit 0
```

- [ ] **Step 4: Run, see pass + lint**

```bash
chmod +x hooks/validate-doc.sh
bats tests/hooks/validate-doc.bats
shellcheck hooks/validate-doc.sh
```

- [ ] **Step 5: Commit**

```bash
git add hooks/validate-doc.sh tests/hooks/validate-doc.bats
git commit -m "feat(hooks): validate-doc.sh nudges fixes for ai-docs writes"
```

---

### Task 6.3: `hooks/hooks.json` — merge in Hook A + Hook C

**Files:**
- Modify: `hooks/hooks.json` (already exists from Phase 3 with the auto-allow PreToolUse pair — Hook B)

> **Heads up:** `hooks/hooks.json` already ships from Phase 3 and registers two `PreToolUse` entries (`auto-allow-plugin-reads.sh` and `auto-allow-plugin-scripts.sh` — the spec's Hook B). Do **not** overwrite that file. Add a `PostToolUse` block alongside the existing `PreToolUse` block.
>
> The spec proposed an `if: "Bash(marp *)"` filter at the hook level, but no installed plugin uses that syntax — it's not confirmed as a documented Claude Code hook feature. The safe approach (used here) is to match `Bash` broadly and have `build-error-context.sh` self-filter the command. If a future Claude Code release supports an `if` filter, we can tighten the hook config in a follow-up.

- [ ] **Step 1: Merge `PostToolUse` into the existing `hooks` object**

The resulting file should look like this (the `PreToolUse` block was already there from Phase 3 — keep it intact):

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Read",
        "hooks": [
          {
            "type": "command",
            "command": "${CLAUDE_PLUGIN_ROOT}/hooks/auto-allow-plugin-reads.sh"
          }
        ]
      },
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "${CLAUDE_PLUGIN_ROOT}/hooks/auto-allow-plugin-scripts.sh"
          }
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "${CLAUDE_PLUGIN_ROOT}/hooks/build-error-context.sh",
            "timeout": 10,
            "async": false
          }
        ]
      },
      {
        "matcher": "Write|Edit",
        "hooks": [
          {
            "type": "command",
            "command": "${CLAUDE_PLUGIN_ROOT}/hooks/validate-doc.sh",
            "timeout": 15,
            "async": false
          }
        ]
      }
    ]
  }
}
```

- [ ] **Step 2: Validate JSON parses**

```bash
python3 -c 'import json; json.load(open("hooks/hooks.json"))' && echo "OK"
```

- [ ] **Step 3: Verify the auto-allow PreToolUse entries survived the merge**

```bash
python3 -c 'import json; h=json.load(open("hooks/hooks.json"))["hooks"]; assert "PreToolUse" in h and len(h["PreToolUse"])==2 and "PostToolUse" in h and len(h["PostToolUse"])==2, h; print("OK")'
```

- [ ] **Step 4: Commit**

```bash
git add hooks/hooks.json
git commit -m "feat(hooks): register Hook A (build errors) + Hook C (doc validation)"
```

---

### Task 6.4: Manual hook validation in Claude Code

- [ ] **Step 1: Trigger Hook A (uninstall marp first)**

If marp-cli is currently global-installed: `npm uninstall -g @marp-team/marp-cli`. Then in Claude Code:

```
build a deck about onboarding
```

Expected: builder agent runs `build-marp.sh` → npx fails → Hook A fires → main receives an `additionalContext` chunk telling the user to install marp-cli or use the npx form. Claude relays the install instructions.

Restore: `npm i -g @marp-team/marp-cli@latest` if you had it.

- [ ] **Step 2: Trigger Hook C (write a deck `.md` without `marp: true`)**

In Claude Code:

```
write a file decks/2026-05-03/test.md with just '# hello' in it
```

Expected: Write succeeds; immediately after, Hook C emits an additionalContext nudge telling Claude that the file is missing `marp: true` frontmatter. Claude can then offer to fix it.

- [ ] **Step 3: Trigger Hook C silent path (write a valid .html)**

Have the create skill build a proper deck. Hook C should fire on the `.html` Write but emit nothing (silent on success).

- [ ] **Step 4: Note any issues**

If a hook never fires, check:
- `${CLAUDE_PLUGIN_ROOT}` is resolved correctly (echo it from the hook script for one debug pass)
- The `hooks.json` matcher field uses the right event name and tool match
- The script is executable (`chmod +x`)

Fix in follow-up commits.

---

## Phase 7 — Documentation + final E2E

### Task 7.1: Top-level `README.md`

**Files:**
- Create: `README.md`

- [ ] **Step 1: Write the README**

```markdown
# ai-docs

A Claude Code plugin for authoring AI-friendly HTML documents (decks, reports, dashboards) and publishing them to GitHub Pages — all via natural-language interactions.

## What it does

| Skill | Triggers on | Result |
|---|---|---|
| `create` | "create an HTML deck...", "draft a report on...", "make a dashboard for..." | `.md` + `.html` pair in your CWD |
| `publish` | "publish it", "push to GitHub Pages", "update the published version" | File lives at `https://<you>.github.io/ai-docs/<path>` |
| `unpublish` | "delete the deck", "unpublish my Q2 deck", "take down the postmortem" | URL 404s; git history preserved |
| `read` | pasted ai-docs URL → "summarize this", "what's in this repo" | Reads the AI-friendly `.md` source instead of the rendered HTML |
| `mermaid` | diagram requests | Generates Mermaid diagrams (vendored from [WH-2099/mermaid-skill](https://github.com/WH-2099/mermaid-skill)) |

## Why a paired `.md` + `.html`?

Generated documents serve two audiences. Humans want a styled, browseable HTML page. AI tools want clean, semantic markdown. We ship both, paired by a `<link rel="alternate" type="text/markdown" href="<slug>.md">` declaration in every HTML's `<head>`. The `read` skill greps for this link to fetch the markdown directly, never loading the rendered HTML into the main conversation.

## Installation

\`\`\`bash
# In a Claude Code session:
/plugin marketplace add <your-marketplace>
/plugin install ai-docs
\`\`\`

(Or copy this folder into `~/.claude/plugins/ai-docs/` for a manual user-scope install.)

### Prerequisites

- `gh` CLI, authenticated (`gh auth login`) — required for publish/unpublish
- Node 18+ — required for `marp-cli` (decks)
- `pandoc` — required for reports (`brew install pandoc` on macOS)

## Configuration

The plugin auto-detects its install scope and saves config to:
- **User-scope install** → `~/.config/ai-docs/config.json`
- **Project-scope install** → `<project-root>/.ai-docs/config.json` (auto-gitignored)

The setup wizard runs on first publish — no manual config needed.

## Documentation

- Design spec: [`docs/superpowers/specs/2026-05-03-ai-docs-creator-design.md`](docs/superpowers/specs/2026-05-03-ai-docs-creator-design.md)
- Implementation plan: [`docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md`](docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md)

## License

MIT — see [LICENSE](LICENSE). The vendored `mermaid` skill retains its own MIT license; see [skills/mermaid/LICENSE](skills/mermaid/LICENSE) and [skills/mermaid/NOTICE](skills/mermaid/NOTICE).
```

- [ ] **Step 2: Commit**

```bash
git add README.md
git commit -m "docs: top-level README"
```

---

### Task 7.2: Update `CHANGELOG.md` with the v0.1.0 release entry

**Files:**
- Modify: `CHANGELOG.md`

- [ ] **Step 1: Replace the placeholder Unreleased entry**

```markdown
# Changelog

All notable changes to this plugin will be documented in this file.

## [0.1.0] — 2026-05-03

### Added
- Plugin scaffold: `.claude-plugin/plugin.json`, `LICENSE`, `README`, `CHANGELOG`
- `create` skill + `ai-docs-builder` agent (MARP decks, pandoc reports, general HTML)
- `publish` skill + `ai-docs-publisher` agent (gh-api-only, no local clone; new + update via SHA)
- `unpublish` skill (delete via gh api with mandatory confirmation)
- `read` skill + `ai-docs-reader` agent (alternate-link extraction + browse mode)
- `mermaid` skill (vendored from WH-2099/mermaid-skill, MIT)
- Hook A — `build-error-context.sh` (install hints on marp/pandoc/gh failures)
- Hook C — `validate-doc.sh` (AI-first compliance nudge on Writes)
```

- [ ] **Step 2: Commit**

```bash
git add CHANGELOG.md
git commit -m "docs: changelog entry for v0.1.0"
```

---

### Task 7.3: Run all tests + lints from a clean checkout

- [ ] **Step 1: Run the full test suite**

```bash
bats tests/
```

Expected: all tests pass (every `.bats` file under `tests/`).

- [ ] **Step 2: Run shellcheck on every script**

```bash
shellcheck $(find skills hooks -name '*.sh')
```

Expected: no warnings (info-level OK).

- [ ] **Step 3: Validate every JSON file parses**

```bash
for f in .claude-plugin/plugin.json hooks/hooks.json; do
  python3 -c "import json; json.load(open('$f'))" && echo "OK: $f"
done
```

- [ ] **Step 4: Verify no skill is missing its SKILL.md**

```bash
for d in skills/*/; do
  [[ -f "$d/SKILL.md" ]] && echo "OK: ${d}SKILL.md" || { echo "MISSING: ${d}SKILL.md"; exit 1; }
done
```

- [ ] **Step 5: Verify every agent file has `name:` matching its filename**

```bash
for f in agents/*.md; do
  name="$(awk '/^---$/{f=!f; next} f && /^name:/{print $2}' "$f")"
  base="$(basename "$f" .md)"
  [[ "$name" == "$base" ]] && echo "OK: $f" || { echo "MISMATCH: $f (name='$name', expected '$base')"; exit 1; }
done
```

- [ ] **Step 6: If any check fails — fix and recommit; do not proceed to E2E until clean**

---

### Task 7.4: Walk all 8 journeys end-to-end

In Claude Code (with `gh` authenticated, Node 18+, pandoc installed, the plugin loaded):

- [ ] **Step 1: Journey 1 — first-time builder + publisher** (covered in Task 4.9 step 1)
- [ ] **Step 2: Journey 2 — returning user no setup** — second publish skips wizard
- [ ] **Step 3: Journey 3 — read doc-mode** (covered in Task 2.7 step 2)
- [ ] **Step 4: Journey 3b — read browse-mode** (covered in Task 2.7 step 3)
- [ ] **Step 5: Journey 4 — build failure recovery** (covered in Task 6.4 step 1)
- [ ] **Step 6: Journey 5 — in-place update** (covered in Task 4.9 step 2)
- [ ] **Step 7: Journey 5b — edit a published doc whose source isn't in CWD**
  - Use `read` skill on a previously-published `q2` URL → fetches `/tmp/q2.md`
  - Copy `/tmp/q2.md` to `./q2.md`
  - Edit, rebuild via create skill, then `publish` → should detect existing path and offer overwrite
- [ ] **Step 8: Journey 6 — unpublish** (covered in Task 5.3 step 2)

- [ ] **Step 9: Capture results**

Create `tests/e2e/journeys.md`:

```markdown
# E2E journeys — 2026-05-03

| Journey | Status | Notes |
|---|---|---|
| 1. First-time publish | ✓ | |
| 2. Returning user | ✓ | |
| 3. Read doc-mode | ✓ | |
| 3b. Read browse-mode | ✓ | |
| 4. Build failure recovery | ✓ | |
| 5. In-place update | ✓ | |
| 5b. Edit + republish | ✓ | |
| 6. Unpublish | ✓ | |
```

(Mark with ✗ + a note if any fail; fix in follow-up commits.)

- [ ] **Step 10: Commit**

```bash
git add tests/e2e/journeys.md
git commit -m "test: E2E journey results for v0.1.0"
```

- [ ] **Step 11: Tag the release**

```bash
git tag v0.1.0
```

(Push when ready: `git push --tags`.)

---

## Self-review (run before announcing the plan complete)

- [ ] **Spec coverage:** every section in the spec maps to at least one task above:
  - Problem statement → README + create skill (Task 3.6)
  - Goal → entire plan
  - Design principles → embedded in skill SKILL.md briefs + recipes
  - Architecture: two repos → README + adapter doc (4.6)
  - Plugin layout → matches Phase 0–7 file paths
  - 5 skills → Tasks 1.1, 2.6, 3.6, 4.8, 5.2
  - 3 agents → Tasks 2.5, 3.5, 4.7
  - 4 hooks (auto-allow PreToolUse pair = spec Hook B, shipped in Phase 3 → already in `hooks.json`; Hook A + Hook C → Tasks 6.1, 6.2, 6.3 merge into the same file)
  - 8 walkthrough journeys (1, 2, 3, 3b, 4, 5, 5b, 6) → Task 7.4
  - File-format conventions → embedded in `recipes/general-html.md` (Task 3.4) + Hook C (Task 6.2)
  - Configuration: scope-detection → Task 4.1
  - Out-of-scope → not implemented (correct)

- [ ] **Placeholder scan:** no `TBD`, `TODO`, `implement later`, "add appropriate error handling," etc. Verified.

- [ ] **Type / signature consistency:**
  - `find-remote.sh` outputs `path<TAB>sha` lines — used by `delete.sh` (`--sha <sha>`) and the publisher agent's "step 4" branching — consistent.
  - `_config.sh path|read|write` interface matches the agent workflow's `_config.sh read` + `setup-wizard.sh` pipe-to-write usage — consistent.
  - `publish.sh` always takes `--repo --src --dest --message` — consistent across publisher agent and tests.
  - Agent files all use `name: <slug>` matching their filename — verified in Task 7.3 step 5.

---

## Execution handoff

Plan complete and saved to `docs/superpowers/plans/2026-05-03-ai-docs-plugin-implementation.md`. Two execution options:

**1. Subagent-Driven (recommended)** — I dispatch a fresh subagent per task, review between tasks, fast iteration. Best for a plan this size (~25 tasks across 7 phases) because per-task subagents keep context tight and catch regressions early.

**2. Inline Execution** — Execute tasks in this session using `executing-plans`, batch execution with checkpoints. Good if you want to watch every step in this conversation.

**Which approach?**

---

## Follow-ups (post-v0.1.0)

Tasks deferred from the v0.1.0 cut. Pick up after the v0.1.0 tag ships.

### F1 — `claude -p` activation/orchestrator eval

**Why:** the SDK-based eval (`tests/eval/*.spec.ts`) targets the BUILDER subagent directly through the Agent SDK's `query()` and cannot observe two important behaviors:

1. **Skill activation rate.** Whether the right skill fires (or correctly stays quiet) for a given user phrasing — Claude Code's skill loader runs in the main session, not in the SDK path. Reference: r/ClaudeCode post "Claude Code skills went from 84% to 100% activation" (Scott Spence, 2026), which measured ~50% baseline activation in default Claude Code, with substantial per-prompt variance based on keyword-vs-semantic phrasing of the user input.
2. **Orchestrator-side handoff.** Specifically Case 5 in `skills/create/evals/regression-cases.md`: when the BUILDER agent exits with a non-success message after a rejected Edit, the *main* Claude Code agent must surface that message and WAIT for new user input rather than auto-redispatching. The SDK eval can't see this because there is no main agent in the SDK path.

**Approach:** add a small `claude -p`-driven smoke harness — runs the actual Claude Code CLI against a corpus of seed prompts, captures the trace, asserts on which skills/agents appeared. References for the pattern: `https://github.com/spences10/svelte-claude-skills` (eval harness + sandboxed runs in Daytona), `https://scottspence.com/posts/measuring-claude-code-skill-activation-with-sandboxed-evals` (write-up).

**Scope:** ~5–10 prompts, run inside a temp sandbox dir per case (similar to `mkdtempSync` pattern in `tests/eval/helpers.ts`), with `claude --plugin-dir <repo>` so the plugin loads but no other plugins do (isolates *our* skills' activation behavior from the user's installed skills). Cases:

- 3–4 positive-trigger prompts per skill (`create`, `read`, `publish`, `unpublish`) — assert the right skill name appears in the trace.
- 2–3 negative-trigger prompts (`"what's the weather"`, `"summarise this PR"`) — assert NO ai-docs skill activates.
- 1 orchestrator handoff prompt: dispatch `create`, deny the `.md` Write programmatically (via the `permissions.deny` config or hooks), assert the main agent does NOT issue a second Task call to `ai-docs:ai-docs-builder`.

**Cost:** real `claude -p` runs hit the API. Budget is small (one prompt ≈ a few cents) but real. Run nightly / pre-release, not on every commit.

**Out of scope for this follow-up:** shipping a `UserPromptSubmit` "forced-eval" hook in the plugin itself — that pattern is invasive in a public-plugin context (it injects skill-evaluation preamble into every user prompt globally, conflicting with whatever else the end user has installed). The hook stays a dev-only diagnostic if we ever need it.

**Acceptance:**

- `tests/eval/activation/<name>.spec.ts` (or `.sh` — TBD when implementing) drives `claude -p` against the corpus.
- New `npm run eval:activation` script. Documented in `docs/dev-setup.md` next to the existing `npm run eval` block, with a clear note that it costs API tokens and runs slower (~2-5 min for the full corpus).
- Case 5 from `skills/create/evals/regression-cases.md` graduates from `[manual — skill-level]` to `[programmatic]`.

### F2 — Auto-build hook for ai-docs `.md` edits

**Why:** Case 7 in `skills/create/evals/regression-cases.md` documents an LLM compliance limit we hit during Phase 3 testing — the `ai-docs-builder` agent reliably skips the build pipeline (`validate-mermaid.sh` + `build-marp.sh` / `build-pandoc.sh`) when iterating on small edits, even with Cardinal Rule 1 calling that out as the highest-severity contract violation. Three iterations of progressively more explicit prompt engineering all failed; the agent treats build invocation as optional in iteration mode. Result: the on-disk `.html` goes stale relative to the `.md`, and the agent's `Doc saved:` confirmation is dishonest.

Prompt-only enforcement of "always run the build" won't get to 100%. The right fix is to take the agent out of the loop entirely.

**Approach (two parts — marker + hook):**

**Part 1 — Self-marking convention (prerequisite).** Every `.md` produced by the `create` skill gains an explicit `ai-docs` frontmatter marker. The marker is the deterministic signal the hook keys off; without it, the hook would fall back to heuristics ("is there a paired `.html`?") which give both false positives (any markdown next to any HTML) and false negatives (the user manually deleted the `.html` once and the hook stops firing). The marker takes the precedence question off the table.

Concrete shape for a deck (`.md` with existing `marp:` frontmatter — extend, don't replace):

```yaml
---
marp: true
theme: default
paginate: true
ai-docs:
  type: deck         # deck | report | general
  version: "0.1"     # plugin schema version, for forward compat
---
```

For reports / general docs the same `ai-docs:` block is added, in a YAML frontmatter (introducing one if the file didn't already have one).

This requires changes to:
- `agents/ai-docs-builder.md` — Step 4 (Draft the `.md`) inserts the `ai-docs:` block at top of frontmatter; iteration step 3 (Read existing `.md`) preserves it through edits.
- `skills/create/templates/deck.md` — pre-baked marker in the deck template.
- `skills/create/recipes/{general-html,marp-decks,pandoc-reports}.md` — recipe text references the marker as a required part of every authored `.md`.
- New bats integrity test: every `.md` produced by the `create` skill must contain an `ai-docs:` frontmatter block (asserted on the eval-generated outputs).

Side benefits beyond F2:
- The `read` skill can recognise an ai-docs `.md` without URL-pattern guessing.
- The `publish` skill can target only ai-docs files in CWD.
- The marker doubles as a forward-compat handle: when the schema evolves, `version: "0.2"` lets future tools handle old vs new docs differently.
- A user who manually drops a `.md` into an ai-docs CWD without the marker is intentionally excluded from the auto-rebuild — the marker is opt-in by construction.

**Part 2 — PostToolUse hook (the actual auto-build).** Add `hooks/auto-build-on-md-edit.sh` that:

1. Reads the tool-call envelope (the `tool_input.file_path`).
2. Filters: skip if the path doesn't end in `.md`. Skip if the path is inside `${CLAUDE_PLUGIN_ROOT}` (those are recipes/templates, not user docs).
3. Reads the file's first frontmatter block. Skip silently if there's no `ai-docs:` marker — this is a non-ai-docs `.md`, none of our business.
4. Reads `ai-docs.type` (`deck` | `report` | `general`).
5. Invokes the matching build script: `build-marp.sh` for deck, `build-pandoc.sh` for report. For `general`, regenerates `.html` from `base.html` (or skip with a note — the agent's general-html flow may need to stay agent-driven; TBD when implementing).
6. Logs the rebuild outcome to a hook-fire log so the eval can assert on it.
7. The agent never has to think about it; the rebuild happens automatically after every accepted Edit/Write to a marked `.md`.

**Bats coverage:** mirror the existing hook tests (`tests/hooks/auto-allow-plugin-reads.bats`, `auto-allow-plugin-scripts.bats`). Stub the build scripts to capture invocation, assert the hook fires with the right script for each doc type, doesn't fire for unrelated `.md` files.

**Programmatic eval:** with the hook in place, Case 7 in `regression-cases.md` becomes testable — assert that after the agent edits the `.md`, the `.html` mtime is newer than the `.md` mtime (hook successfully rebuilt). Or assert specific build-script invocations appear in a hook-fire log.

**Out of scope:** auto-build during creation. Creation already runs the build via the agent workflow's Step 6, which the agent IS reliable on (Case 1 / 3 prove it). The hook's job is iteration-mode safety only — fire on edits to existing `.md` files, not on fresh writes.

**Acceptance:**

- Every `.md` produced by the `create` skill (in both creation and iteration mode) carries the `ai-docs:` frontmatter marker (`type` + `version`).
- `agents/ai-docs-builder.md`, `skills/create/templates/deck.md`, and the three recipes are updated to bake the marker into their authoring instructions / templates.
- A new integrity test asserts every eval-generated `.md` carries the marker; absence is a regression. (Static check, runs in milliseconds.)
- `hooks/auto-build-on-md-edit.sh` + `hooks/hooks.json` updated to register the PostToolUse hook with matcher `Edit|Write`. Hook reads the `ai-docs.type` field and dispatches to the right build script. `tests/hooks/auto-build-on-md-edit.bats` covers fire/no-fire conditions: marker present → fire with the right script; marker absent → silent skip; non-`.md` path → silent skip; in-plugin path → silent skip.
- Case 7 in `skills/create/evals/regression-cases.md` graduates from `[manual — LLM compliance edge]` to `[programmatic]`, with a reinstated programmatic eval that asserts the rebuild happened (via hook-fire log assertion or an `.html` mtime > `.md` mtime check).
- Cardinal Rule 1 in `agents/ai-docs-builder.md` can be relaxed: still says "don't hand-edit `.html`" but loses the "you MUST regenerate" emphasis since the hook now guarantees it. The agent's Step 6 (Validate-then-Build) becomes optional best-effort rather than a contract requirement — if the agent runs the build itself, great; if not, the hook covers it on the next Edit.
