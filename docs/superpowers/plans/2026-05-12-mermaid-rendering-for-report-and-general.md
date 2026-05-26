# Mermaid Rendering for Reports & General HTML Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make ```` ```mermaid ```` blocks render as inline `<svg>` for `report` (pandoc) and `general` (hand-authored HTML) doc types, matching the working `deck` (Marp) pipeline.

**Architecture:** Extend `render-mermaid-inline.sh` with a `--profile {deck|report|general}` flag so the injected SVG style can differ by doc type (decks need 1100×480 px caps to fit a 1280×720 slide; reports/general flow to container width). Wire the same `if grep -q '^```mermaid'` pre-render shim into `build-pandoc.sh` that already exists in `build-marp.sh`. For general HTML, the builder agent runs the script on the authored `.md` to a temp file, then splices the rendered `<div><svg…></svg></div>` blocks into the hand-written `.html` body — the on-disk `.md` companion stays fenced so it remains AI-friendly.

**Tech Stack:** Bash 3.2, awk, sed, jq (unused here), pandoc, marp-cli, mmdc (`@mermaid-js/mermaid-cli`), bats-core for tests.

---

## File Structure

**Modify:**
- `skills/create/scripts/render-mermaid-inline.sh` — add `--profile` flag + profile→CSS lookup, keep default = `deck` (backward compat).
- `skills/create/scripts/build-pandoc.sh` — add `if grep -q '^```mermaid'` shim that invokes `render-mermaid-inline.sh --profile report` to a temp `.md`, then feeds that to pandoc.
- `skills/create/scripts/build-marp.sh` — pass `--profile deck` explicitly (no behaviour change; defends intent).
- `skills/create/recipes/pandoc-reports.md` — add a "Diagrams (Mermaid)" section pointing at the build pipeline.
- `skills/create/recipes/general-html.md` — replace the misleading "embed `<svg id=my-svg>` manually" note with the actual workflow (write fenced mermaid in `.md`, builder pre-renders, paste `<div><svg/></div>` into `.html`).
- `agents/ai-docs-builder.md` — extend Step 6 Phase B for general DOC_TYPE: pre-render to a temp `.md`, splice SVG chunks into `<main>{{CONTENT}}</main>`.

**Create:**
- `tests/skills/create/build-pandoc-mermaid.bats` — end-to-end coverage for the new pandoc + mermaid path.

**Tests added to existing files:**
- `tests/skills/create/render-mermaid-inline.bats` — `--profile` flag cases.
- `tests/skills/create/build-marp.bats` — assert `--profile deck` passed (regression guard).
- `tests/integrity.bats` — static checks: `build-pandoc.sh` must invoke `render-mermaid-inline.sh`; builder agent's Step 6 Phase B must mention pre-render for general.

---

## Task 1: Add `--profile` flag to `render-mermaid-inline.sh`

**Files:**
- Modify: `skills/create/scripts/render-mermaid-inline.sh:24-30` (arg parsing) + `:89-94` (sed style-injection)
- Test: `tests/skills/create/render-mermaid-inline.bats` (append cases)

- [ ] **Step 1.1: Write failing test — default profile (no flag) keeps current `1100px/480px` style**

Append to `tests/skills/create/render-mermaid-inline.bats`:

```bash
@test "default profile (no flag) keeps deck-tuned style for backward compat" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:1100px'
  echo "$svg_line" | grep -q 'max-height:480px'
}

@test "--profile deck injects deck-tuned style (1100×480 caps)" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile deck in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:1100px'
  echo "$svg_line" | grep -q 'max-height:480px'
}

@test "--profile report uses container-flowing style (max-width:100%, no fixed height)" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile report in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:100%'
  echo "$svg_line" | grep -q 'height:auto'
  ! echo "$svg_line" | grep -q 'max-height:480px'
}

@test "--profile general uses the same container-flowing style as report" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile general in.md out.md
  [ "$status" -eq 0 ]
  svg_line="$(grep '<svg ' out.md | head -1)"
  echo "$svg_line" | grep -q 'max-width:100%'
  echo "$svg_line" | grep -q 'height:auto'
}

@test "--profile rejects unknown name with usage on stderr" {
  cat > in.md <<'MD'
no mermaid here
MD
  run "$SCRIPT" --profile bogus in.md out.md
  [ "$status" -ne 0 ]
  [[ "$output" == *"--profile"* ]]
}

@test "--profile flag tolerated in any pre-positional position" {
  cat > in.md <<'MD'
```mermaid
flowchart LR
  X --> Y
```
MD
  default_mmdc_stub
  run "$SCRIPT" --profile report in.md out.md
  [ "$status" -eq 0 ]
}
```

- [ ] **Step 1.2: Run failing tests**

Run: `bats tests/skills/create/render-mermaid-inline.bats -f profile`
Expected: FAIL — `--profile` not recognised, script falls through with "usage:" or argv error.

- [ ] **Step 1.3: Implement `--profile` parsing + style lookup**

Replace `skills/create/scripts/render-mermaid-inline.sh:24-30`:

```bash
set -euo pipefail

PROFILE="deck"
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --profile)
      PROFILE="${2:?usage: --profile {deck|report|general}}"
      shift 2
      ;;
    --) shift; break ;;
    -*) echo "unknown flag: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done

case "$PROFILE" in
  deck)    SVG_STYLE='max-width:1100px;max-height:480px;width:auto;height:auto;display:block;margin:auto;' ;;
  report)  SVG_STYLE='max-width:100%;height:auto;display:block;margin:1rem auto;' ;;
  general) SVG_STYLE='max-width:100%;height:auto;display:block;margin:1rem auto;' ;;
  *) echo "--profile: unknown value '$PROFILE' (want: deck|report|general)" >&2; exit 2 ;;
esac

INPUT="${1:?usage: render-mermaid-inline.sh [--profile NAME] <input.md> <output.md>}"
OUTPUT="${2:?usage: render-mermaid-inline.sh [--profile NAME] <input.md> <output.md>}"
```

Replace `skills/create/scripts/render-mermaid-inline.sh:89-94` (the sed block) with:

```bash
  # Strip mmdc's existing style= attribute from the root <svg> opener BEFORE
  # injecting ours. Profile selects which style to apply: deck = pixel caps
  # for Marp slide-coord space, report/general = container-flowing.
  sed -e 's/<?xml[^?]*?>//' \
      -e 's/ width="[^"]*"//' \
      -e 's/ height="[^"]*"//' \
      -e 's/\(<svg [^>]*\) style="[^"]*"/\1/' \
      -e "s/<svg /<svg style=\"${SVG_STYLE}\" /" \
      "$SVG" > "${SVG}.cleaned"
```

(The change vs current: `-e "s/<svg /<svg style=\"${SVG_STYLE}\" /"` interpolates `$SVG_STYLE` instead of the hard-coded string. Note the surrounding quotes change from single to double so the var expands; the inner CSS has no `$` or `` ` `` characters, so no escaping hazard.)

- [ ] **Step 1.4: Run all render-mermaid-inline tests**

Run: `bats tests/skills/create/render-mermaid-inline.bats`
Expected: PASS — all existing cases (default profile still emits `max-width:1100px`) plus the six new profile cases.

- [ ] **Step 1.5: Commit**

```bash
git add skills/create/scripts/render-mermaid-inline.sh tests/skills/create/render-mermaid-inline.bats
git commit -m "$(cat <<'EOF'
feat(mermaid): add --profile flag to render-mermaid-inline.sh

Default profile is `deck` (keeps the 1100×480 px caps Marp slides need).
`report` and `general` profiles emit `max-width:100%; height:auto` so the
SVG flows with the surrounding container — the deck pixel caps clip
mermaid diagrams in long-form reports where the content column is wider
than 1100 px and there is no per-slide height budget.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Wire mermaid pre-render into `build-pandoc.sh`

**Files:**
- Modify: `skills/create/scripts/build-pandoc.sh:32` (insert pre-render shim) + cleanup branch
- Test: `tests/skills/create/build-pandoc-mermaid.bats` (new)

- [ ] **Step 2.1: Write failing test — pandoc + mermaid → output contains `<svg`**

Create `tests/skills/create/build-pandoc-mermaid.bats`:

```bash
#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/create/scripts/build-pandoc.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "pre-renders mermaid blocks to inline SVG when present" {
  cat > report.md <<'MD'
# April incident

```mermaid
flowchart LR
  A --> B
```

End.
MD
  # Stub npx (mmdc) to emit a fake SVG with a sentinel attribute. The shim
  # in build-pandoc.sh should call render-mermaid-inline.sh, which then
  # invokes mmdc via `npx -p @mermaid-js/mermaid-cli mmdc -i ... -o ...`.
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
cat > "$OUT" <<SVG
<?xml version="1.0"?>
<svg id="my-svg" xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100"><text data-rendered-by-stub="true">STUB</text></svg>
SVG
'
  # Stub pandoc to copy its input .md verbatim into the .html so we can
  # assert the preprocessor wrote the rendered SVG into the file that
  # reached pandoc.
  stub_bin pandoc '#!/bin/bash
INPUT=""
OUT=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    --include-in-header=*) shift ;;
    --include-in-header) shift 2 ;;
    --metadata) shift 2 ;;
    --template=*|--toc-depth=*) shift ;;
    --from|--to) shift 2 ;;
    --standalone|--toc) shift ;;
    -*) shift ;;
    *) INPUT="$1"; shift ;;
  esac
done
{
  echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main><article>"
  cat "$INPUT"
  echo "</article></main></body></html>"
} > "$OUT"
'
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  [ -f report.html ]
  # Stub SVG must appear → preprocessor ran before pandoc.
  grep -q 'data-rendered-by-stub="true"' report.html
  # Mermaid fence must NOT survive to the output.
  ! grep -q '```mermaid' report.html
  # Report profile style (not deck) must be applied.
  grep -q 'max-width:100%' report.html
  ! grep -q 'max-width:1100px' report.html
}

@test "skips preprocessor when source has no mermaid blocks" {
  cat > report.md <<'MD'
# April incident

Just prose. No diagrams.
MD
  # If npx is invoked with `-i` (the mmdc shape), the preprocessor ran when
  # it shouldn't have — fail loudly.
  stub_bin npx '#!/bin/bash
for a in "$@"; do
  if [ "$a" = "-i" ]; then
    echo "ERR: mmdc invoked for mermaid-free source" >&2
    exit 99
  fi
done
exit 0
'
  stub_bin pandoc '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main>x</main></body></html>" > "$OUT"
'
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  [ -f report.html ]
}

@test "cleans up the pre-render temp .md on success" {
  cat > report.md <<'MD'
# Hi

```mermaid
flowchart LR
  X --> Y
```
MD
  # Pin the temp .md location by stubbing mktemp. build-pandoc.sh calls
  # mktemp twice (HEADER_INCLUDE + the new preprocess tmpfile); branch on
  # call count.
  HEADER_TMP="$TMP_TEST_DIR/header.tmp"
  PRE_TMP="$TMP_TEST_DIR/pre.md"
  export HEADER_TMP PRE_TMP
  CALL_COUNT_FILE="$TMP_TEST_DIR/mktemp-calls"
  echo "0" > "$CALL_COUNT_FILE"
  export CALL_COUNT_FILE
  stub_bin mktemp '#!/bin/bash
n=$(cat "'"$CALL_COUNT_FILE"'")
n=$((n+1))
echo "$n" > "'"$CALL_COUNT_FILE"'"
if [ "$n" = "1" ]; then
  target="'"$HEADER_TMP"'"
else
  # render-mermaid-inline.sh also calls mktemp internally for its work dir;
  # only the build-pandoc.sh pre-render tmpfile uses the .md suffix, so we
  # only redirect calls whose template asks for that shape.
  for a in "$@"; do
    case "$a" in *ai-docs-pandoc*) target="'"$PRE_TMP"'"; break ;; esac
  done
  if [ -z "${target:-}" ]; then
    # Fall through to real mktemp so render-mermaid-inline.sh keeps working.
    exec /usr/bin/env mktemp "$@"
  fi
fi
touch "$target"
echo "$target"
'
  stub_bin npx '#!/bin/bash
OUT=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  prev="$a"
done
echo "<svg id=\"my-svg\"><text>x</text></svg>" > "$OUT"
'
  stub_bin pandoc '#!/bin/bash
OUT=""
while [[ "$#" -gt 0 ]]; do case "$1" in -o) OUT="$2"; shift 2 ;; *) shift ;; esac; done
echo "<html><head><title>x</title><link rel=\"alternate\" type=\"text/markdown\" href=\"report.md\"></head><body><main>x</main></body></html>" > "$OUT"
'
  run "$SCRIPT" report.md
  [ "$status" -eq 0 ]
  # Preprocess tmpfile must be cleaned up after a successful build.
  [ ! -f "$PRE_TMP" ]
}
```

- [ ] **Step 2.2: Run failing test**

Run: `bats tests/skills/create/build-pandoc-mermaid.bats`
Expected: FAIL — `grep -q 'data-rendered-by-stub="true"' report.html` fails because the shim doesn't exist yet; pandoc receives the raw `.md` and emits `<pre class="mermaid">…</pre>` (or the stub echoes the fence verbatim).

- [ ] **Step 2.3: Add pre-render shim to `build-pandoc.sh`**

Insert after `skills/create/scripts/build-pandoc.sh:22` (before the `HEADER_INCLUDE` setup), this new block:

```bash
# If the source contains mermaid code blocks, pre-render them to inline SVG
# via mmdc (mermaid-cli) before passing the markdown to pandoc. Same pattern
# as build-marp.sh — keeps the build pipeline mermaid-aware for every doc
# type that has its own .md source. Profile `report` flows the SVG to the
# content column instead of clipping it to slide dimensions.
SOURCE_FOR_PANDOC="$INPUT"
PRE_RENDERED=""
if grep -q '^```mermaid' "$INPUT"; then
  PRE_RENDERED="$(mktemp -t ai-docs-pandoc.XXXXXX).md"
  "$SCRIPT_DIR/render-mermaid-inline.sh" --profile report "$INPUT" "$PRE_RENDERED"
  SOURCE_FOR_PANDOC="$PRE_RENDERED"
fi
```

Note: `$SCRIPT_DIR` already exists at line 19. Move the new block AFTER `SCRIPT_DIR=...` (line 19) so the variable is in scope.

Then change `skills/create/scripts/build-pandoc.sh:33` from:

```bash
pandoc "$INPUT" \
```

to:

```bash
pandoc "$SOURCE_FOR_PANDOC" \
```

Also: update the EXIT trap (line 29) to also clean up `$PRE_RENDERED`. Change from:

```bash
trap 'rm -f "$HEADER_INCLUDE" "$LINK_INJECT_TMP"' EXIT
```

to:

```bash
trap 'rm -f "$HEADER_INCLUDE" "$LINK_INJECT_TMP" "$PRE_RENDERED"' EXIT
```

(Bash 3.2-safe: empty `"$PRE_RENDERED"` makes `rm -f ""` a harmless no-op.)

Also for `--metadata "title=$(grep -m1 '^# ' "$INPUT" | …)"` — that should still grep the ORIGINAL `$INPUT` (the rendered file may still have the `# Title` line, but anchoring on the source is robust against future preprocessor changes). Leave the title grep on `$INPUT`.

- [ ] **Step 2.4: Run tests**

Run: `bats tests/skills/create/build-pandoc-mermaid.bats`
Expected: PASS — all three new tests.

Also: `bats tests/skills/create/build-pandoc.bats`
Expected: PASS — existing tests untouched.

- [ ] **Step 2.5: Commit**

```bash
git add skills/create/scripts/build-pandoc.sh tests/skills/create/build-pandoc-mermaid.bats
git commit -m "$(cat <<'EOF'
fix(pandoc): pre-render mermaid blocks to inline SVG before pandoc

Same pattern as build-marp.sh: if the source has ```mermaid fences, run
render-mermaid-inline.sh on a temp .md first, then feed the rewritten
file to pandoc. Without this, pandoc emits `<pre class="mermaid"><code>…
</code></pre>` and the user sees the diagram source as raw text instead
of the rendered diagram. Uses --profile report so the SVG flows to the
content column instead of being clipped to Marp's slide dimensions.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Make `build-marp.sh` pass `--profile deck` explicitly

**Files:**
- Modify: `skills/create/scripts/build-marp.sh:32`
- Test: `tests/skills/create/build-marp.bats:89` (extend existing mermaid case)

This is a defensive change — the script already gets deck-tuned styles because that's the default. Passing the flag explicitly documents intent and guards against a future default-change.

- [ ] **Step 3.1: Write failing test — `build-marp.sh` passes `--profile deck`**

Append to `tests/skills/create/build-marp.bats`:

```bash
@test "passes --profile deck to render-mermaid-inline.sh when invoking the preprocessor" {
  cat > q2.md <<'MD'
---
marp: true
---
# Hello

```mermaid
flowchart LR
  X --> Y
```
MD
  # Stub render-mermaid-inline.sh by shimming PATH with a wrapper that
  # records its argv and then no-ops the file copy. We can't easily stub
  # a script the build invokes by absolute path, so instead capture the
  # argv via an env-export wrapper script in $TMP_TEST_DIR/bin and front
  # of PATH … but the build calls "$HERE/render-mermaid-inline.sh"
  # directly, bypassing PATH. Approach: replace the rendered.md write
  # with a sentinel by intercepting the script through a file rename
  # within the test. Simpler approach: rely on the stub_bin npx pattern
  # used above to detect mmdc was invoked, AND post-assert that the
  # rendered SVG carries the deck style (max-width:1100px). The style is
  # the observable behaviour `--profile deck` causes — that is what we
  # actually need to guard, not the literal flag presence.
  stub_bin npx '#!/bin/bash
INPUT=""
OUT=""
HAS_INPUT_FLAG=false
prev=""
for a in "$@"; do
  case "$a" in
    -i) HAS_INPUT_FLAG=true ;;
  esac
  if [ "$prev" = "-o" ]; then OUT="$a"; fi
  if [ "$prev" = "-i" ]; then INPUT="$a"; fi
  prev="$a"
done
if $HAS_INPUT_FLAG; then
  cat > "$OUT" <<SVG
<?xml version="1.0"?>
<svg id="my-svg" width="200" height="100" viewBox="0 0 200 100"><g/></svg>
SVG
else
  for a in "$@"; do
    case "$a" in *.md) INPUT="$a"; break ;; esac
  done
  {
    echo "<html><head><title>x</title></head><body><main>"
    cat "$INPUT"
    echo "</main></body></html>"
  } > "$OUT"
fi
'
  run "$SCRIPT" q2.md
  [ "$status" -eq 0 ]
  # `--profile deck` is the default, but we pass it explicitly in
  # build-marp.sh so a future default-flip in render-mermaid-inline.sh
  # can't silently change deck rendering. The observable signal is the
  # deck-tuned style on the inlined SVG.
  grep -q 'max-width:1100px' q2.html
  grep -q 'max-height:480px' q2.html
}
```

- [ ] **Step 3.2: Run failing test**

Run: `bats tests/skills/create/build-marp.bats -f "passes --profile deck"`
Expected: PASS already — the deck style is the current default. (The test pins behaviour, not the literal flag; it will catch regressions from either side.)

- [ ] **Step 3.3: Pass `--profile deck` explicitly in `build-marp.sh`**

Change `skills/create/scripts/build-marp.sh:32` from:

```bash
  "$HERE/render-mermaid-inline.sh" "$INPUT" "$TMP_PROCESSED"
```

to:

```bash
  "$HERE/render-mermaid-inline.sh" --profile deck "$INPUT" "$TMP_PROCESSED"
```

- [ ] **Step 3.4: Run all build-marp tests**

Run: `bats tests/skills/create/build-marp.bats`
Expected: PASS — including the existing "pre-renders mermaid blocks" case and the new explicit-flag case.

- [ ] **Step 3.5: Commit**

```bash
git add skills/create/scripts/build-marp.sh tests/skills/create/build-marp.bats
git commit -m "$(cat <<'EOF'
chore(marp): pass --profile deck explicitly to render-mermaid-inline

No behaviour change — `deck` is the script's default. Naming the profile
at the call site documents that Marp needs the 1100×480 px caps and
prevents a future default-change in render-mermaid-inline.sh from
silently breaking deck rendering.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Update builder agent (`agents/ai-docs-builder.md`) — general-HTML pre-render workflow

**Files:**
- Modify: `agents/ai-docs-builder.md:88-104` (Step 6 Phase A + B)

Reports now render mermaid via the build script — no agent-side change. General HTML is hand-authored, so the agent itself needs to invoke the preprocessor and splice SVG chunks into the `.html` body. The `.md` companion stays fenced (preserves AI-friendliness).

- [ ] **Step 4.1: Read current Step 6 block**

Open `agents/ai-docs-builder.md` and re-read lines 88-104 to confirm the surrounding structure.

- [ ] **Step 4.2: Edit Step 6 Phase B**

Replace this block in `agents/ai-docs-builder.md:98-103`:

```markdown
**Phase B — Build `.html`:**

- Deck → `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-marp.sh ./<slug>.md`
- Report → `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-pandoc.sh ./<slug>.md`
- General → Write `./<slug>.html` from `${CLAUDE_PLUGIN_ROOT}/skills/create/templates/base.html`, substituting `{{TITLE}}`, `{{SLUG}}`, `{{CONTENT}}`.
```

with:

```markdown
**Phase B — Build `.html`:**

- Deck → `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-marp.sh ./<slug>.md`
- Report → `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/build-pandoc.sh ./<slug>.md`
- General → see Phase B' below — the agent writes the `.html` hand-authored, but a mermaid-aware sub-step is required.

**Phase B' — General HTML mermaid handling (general only):**

If `./<slug>.md` contains no `\`\`\`mermaid` fences, skip this sub-step and write `./<slug>.html` directly from `base.html` as before.

Otherwise:

1. Run `${CLAUDE_PLUGIN_ROOT}/skills/create/scripts/render-mermaid-inline.sh --profile general ./<slug>.md /tmp/<slug>.rendered.md` (the temp path lives outside CWD on purpose — it's a build artefact, not a deliverable).
2. Read `/tmp/<slug>.rendered.md`. Wherever the original `.md` had a `\`\`\`mermaid` block, the rendered file now has a `<div><svg id="my-svg" …>…</svg></div>` line (single line — the preprocessor flattens the SVG).
3. When writing `./<slug>.html` from `base.html`, paste each `<div><svg…>…</svg></div>` block into the body verbatim where the diagram belongs. Treat them as opaque content — do NOT re-indent, re-wrap, or split across lines (markdown-it/CommonMark rules don't apply here, but breaking the SVG up risks rendering glitches downstream and confuses the theme CSS selectors).
4. Keep `./<slug>.md` itself unmodified — the `.md` companion remains fenced (`\`\`\`mermaid …`) so it stays AI-friendly. Only `.html` carries the rendered SVG.
5. After writing `.html`, delete `/tmp/<slug>.rendered.md`.
```

- [ ] **Step 4.3: Verify the diagrams section still applies**

`agents/ai-docs-builder.md:139-145` (Diagrams section) already says "BRIEF mentions a diagram → Mermaid code block, never ASCII art" and points at the mermaid reference. No change needed; it applies to every DOC_TYPE.

- [ ] **Step 4.4: Smoke-run integrity check**

Run: `bats tests/integrity.bats`
Expected: PASS — none of the existing static checks are affected by this prose change. (Task 6 adds new integrity checks that cover this new prose.)

- [ ] **Step 4.5: Commit**

```bash
git add agents/ai-docs-builder.md
git commit -m "$(cat <<'EOF'
fix(builder): wire mermaid pre-render into general-HTML build step

Previously Step 6 Phase B only ran the mermaid preprocessor for decks
(via build-marp.sh) and silently let reports + general render mermaid
as raw text. build-pandoc.sh now handles reports; this commit adds the
analogous explicit sub-step for general HTML (Phase B'): the builder
runs render-mermaid-inline.sh --profile general on the authored .md to
a temp path, then splices the rendered <div><svg/></div> blocks into
the hand-written .html body. The .md companion stays fenced so AI
consumers still get the diagram source.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Update recipes (`pandoc-reports.md`, `general-html.md`)

**Files:**
- Modify: `skills/create/recipes/pandoc-reports.md` (insert Diagrams section)
- Modify: `skills/create/recipes/general-html.md:52-58` (replace stale assumption)

- [ ] **Step 5.1: Add Diagrams section to `pandoc-reports.md`**

Insert this section in `skills/create/recipes/pandoc-reports.md` after the existing "What pandoc emits" section (currently at line 40-45) and before "Build prerequisites" (line 47):

```markdown
## Diagrams (Mermaid)

For sequence diagrams, flowcharts, ER diagrams, state machines, etc., write a Mermaid code block — NOT ASCII art:

````markdown
```mermaid
flowchart TD
  Start --> Decision{Did it work?}
  Decision -->|Yes| Done
  Decision -->|No| Retry
  Retry --> Decision
```
````

`build-pandoc.sh` pre-renders each mermaid block to inline SVG via `mmdc` (`@mermaid-js/mermaid-cli`) BEFORE passing the markdown to pandoc — same build-time approach used for decks. The resulting HTML contains plain `<svg>` elements (no client-side JS) styled with `max-width:100%; height:auto` so the diagram flows with the content column.

**Cost note:** mmdc's first run downloads Chromium (~150MB, cached after that). Subsequent renders are fast.

**Dependency footprint:** `pandoc` plus `npx` (Node 18+). `mmdc` is fetched on demand by `npx -y`; the pre-processor itself is pure bash + awk + sed.

**Themes apply automatically.** The shared `mermaid-overrides.css.tpl` targets `body svg#my-svg` selectors, so themed reports recolour mermaid diagrams without per-diagram tweaking.
```

- [ ] **Step 5.2: Replace the misleading "embed `<svg>` manually" note in `general-html.md`**

Replace `skills/create/recipes/general-html.md:52-58`:

```markdown
For general HTML, themes mostly affect:
- `body` background + text color (the theme `.css` sets both)
- Heading colors + fonts
- Code blocks, blockquotes, tables, list markers
- Any inline `<svg id="my-svg">` you embed (mermaid, custom diagrams) — the shared `mermaid-overrides.css.tpl` uses both `section svg#my-svg` and `body svg#my-svg` selectors so general HTML is covered

The `<style>` block in `base.html` provides sensible defaults; the theme `<style>` block injected before `</head>` overrides them. The `.md` companion stays untouched.
```

with:

```markdown
For general HTML, themes mostly affect:
- `body` background + text color (the theme `.css` sets both)
- Heading colors + fonts
- Code blocks, blockquotes, tables, list markers
- Inline mermaid diagrams (see "Diagrams" below) — the shared `mermaid-overrides.css.tpl` targets `body svg#my-svg` selectors so general HTML is covered

The `<style>` block in `base.html` provides sensible defaults; the theme `<style>` block injected before `</head>` overrides them. The `.md` companion stays untouched.

## Diagrams (Mermaid)

Write diagrams as fenced `\`\`\`mermaid` blocks in the `.md` companion, NOT as raw `<svg>` you author by hand. The builder pre-renders them via `render-mermaid-inline.sh --profile general` to a throwaway temp `.md`, then splices the resulting `<div><svg id="my-svg">…</svg></div>` line into the hand-written `.html` where the diagram belongs.

````markdown
```mermaid
flowchart LR
  Input --> Process --> Output
```
````

This keeps the `.md` companion AI-friendly (fenced source preserved) while the `.html` carries the rendered SVG. Themes apply through `body svg#my-svg` selectors automatically.

The fragment style is `max-width:100%; height:auto; display:block; margin:1rem auto` — the SVG flows with the surrounding container. Don't wrap the spliced `<div>` in additional containers or add CSS overrides; the theme CSS expects the structure unchanged.
```

- [ ] **Step 5.3: Commit**

```bash
git add skills/create/recipes/pandoc-reports.md skills/create/recipes/general-html.md
git commit -m "$(cat <<'EOF'
docs(recipes): document mermaid pipeline for reports + general HTML

pandoc-reports.md previously made no mention of mermaid, leaving authors
to assume diagrams "just worked" — they didn't. general-html.md said
"embed inline <svg id=my-svg>" without explaining how to produce it.
Both recipes now describe the build-time render path (decks-style) and
the resulting `body svg#my-svg` selectors the theme CSS already targets.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Add integrity checks

**Files:**
- Modify: `tests/integrity.bats` (append three @test cases)

Static checks that catch future drift (a refactor that removes the shim, a recipe that loses its mermaid section, etc.) cheaply at CI time without spinning up a real mmdc.

- [ ] **Step 6.1: Write the integrity tests**

Append to `tests/integrity.bats`:

```bash
@test "build-pandoc.sh wires the mermaid preprocessor" {
  # Why: build-pandoc.sh must invoke render-mermaid-inline.sh on inputs
  # that contain ```mermaid fences, otherwise pandoc emits
  # <pre class="mermaid"><code>…</code></pre> and the diagram appears as
  # raw text. This static check catches a regression that would
  # otherwise only surface when a user tries a report with a diagram.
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
  if ! grep -qE -- 'render-mermaid-inline\.sh.+--profile[[:space:]]+deck|--profile[[:space:]]+deck.+render-mermaid-inline\.sh' "$script"; then
    if grep -qE 'render-mermaid-inline\.sh' "$script" && ! grep -qE -- '--profile[[:space:]]+deck' "$script"; then
      echo "build-marp.sh invokes render-mermaid-inline.sh without --profile deck" >&2
      return 1
    fi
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
```

- [ ] **Step 6.2: Run integrity tests**

Run: `bats tests/integrity.bats`
Expected: PASS — all new cases plus the existing suite. (If Task 1-5 commits are out of order, these will catch it.)

- [ ] **Step 6.3: Commit**

```bash
git add tests/integrity.bats
git commit -m "$(cat <<'EOF'
test(integrity): pin mermaid pipeline coverage across all 3 doc types

Static checks: build-pandoc.sh must invoke render-mermaid-inline.sh
with --profile report; build-marp.sh must pass --profile deck; the
builder agent must describe the general-HTML pre-render step; both
recipes must mention mermaid. Catches a silent regression where any
of the three doc-type paths drops mermaid awareness — cheap CI-time
guard, no mmdc/Chromium required.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Real-system smoke verification

Optional but valuable. Requires `pandoc` installed and `npx` available; first run downloads Chromium via mmdc (~150MB, ~1-2 min). Skip if smoke isn't trusted in the dev environment.

- [ ] **Step 7.1: Build a real report with a mermaid block**

```bash
cd /tmp
cat > smoke-report.md <<'MD'
# Smoke Report

Some prose.

```mermaid
flowchart LR
  A --> B --> C
```

End prose.
MD
"$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-pandoc.sh" /tmp/smoke-report.md
```

Expected: `/tmp/smoke-report.html` exists, `grep -c '<svg' /tmp/smoke-report.html` ≥ 1, and `grep -c '<pre class="mermaid"' /tmp/smoke-report.html` == 0.

- [ ] **Step 7.2: Build a real deck with a mermaid block (regression)**

```bash
cd /tmp
cat > smoke-deck.md <<'MD'
---
marp: true
---

# Smoke Deck

---

```mermaid
sequenceDiagram
  A->>B: hi
```
MD
"$CLAUDE_PLUGIN_ROOT/skills/create/scripts/build-marp.sh" /tmp/smoke-deck.md
```

Expected: `/tmp/smoke-deck.html` exists, contains `<svg`, contains `max-width:1100px`. (No regression on deck rendering.)

- [ ] **Step 7.3: Cleanup**

```bash
rm -f /tmp/smoke-report.{md,html} /tmp/smoke-deck.{md,html}
```

No commit — smoke runs leave no repo changes.

---

## Out of scope

- **Custom diagram sizes per block.** A future enhancement could let authors annotate a mermaid block with desired width/height (e.g. `\`\`\`mermaid {width=600}`). Not needed for this fix.
- **CSS extraction.** Theme-derived diagram colours live in the existing `mermaid-overrides.css.tpl`; no changes needed.
- **Mermaid 12+ migration.** Renderer stays on `@mermaid-js/mermaid-cli@latest` (Mermaid 11.14+).
- **Marp emphasis bug from 87a45d2.** Already fixed; this plan doesn't touch the `<div>` wrapper logic.

## Self-review

**Spec coverage:**
- pandoc no-render → covered by Tasks 2 + 5 + 6.
- general-HTML no-render → covered by Tasks 1 (profile flag), 4 (builder workflow), 5 (recipe), 6 (integrity).
- Deck regression risk → covered by Tasks 3 + 7.2 + integrity in 6.
- Theme compatibility → existing `mermaid-overrides.css.tpl` already targets `body svg#my-svg` (verified in earlier review); recipes now document this.

**Placeholder scan:** none — every step contains code or a concrete file path + line range.

**Type consistency:** the `--profile <name>` arg is used identically across `build-marp.sh`, `build-pandoc.sh`, and the builder agent — same flag name, same three values, same default.
