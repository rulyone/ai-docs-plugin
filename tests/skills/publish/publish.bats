#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/publish.sh)"
}
teardown() { teardown_tmp_test_dir; }

# The new signature uses --pair <src>:<dest> (repeatable) and produces a
# single atomic commit via the Trees API:
#   1) GET repos/X → default_branch
#   2) GET repos/X/git/ref/heads/<branch> → parent commit SHA
#   3) GET repos/X/git/commits/<sha> → parent tree SHA
#   4) POST repos/X/git/blobs (one per file) → blob SHAs
#   5) POST repos/X/git/trees → new tree SHA
#   6) POST repos/X/git/commits → new commit SHA
#   7) PATCH repos/X/git/refs/heads/<branch> → updated
#
# Tests stub gh and bypass jq, so each stub branch emits the post-jq output
# the script captures.

# Build a stub gh that walks the Trees API flow. Captures the tree-POST
# body so tests can assert that multiple blobs were stitched into one
# tree. Patterns are ordered most-specific first; the trailing default
# catches the `repos/<owner>/<repo>` GET (default_branch lookup).
stub_gh_trees_flow() {
  local capture_file="${1:-/dev/null}"
  stub_bin gh "#!/bin/bash
url=\"\$2\"
is_post=0; is_patch=0
for a in \"\$@\"; do
  [[ \"\$a\" == \"POST\" ]] && is_post=1
  [[ \"\$a\" == \"PATCH\" ]] && is_patch=1
done
case \"\$url\" in
  */git/ref/heads/*) echo 'parent-commit-sha-1234'; exit 0 ;;
  */git/commits/*)  echo 'parent-tree-sha-5678'; exit 0 ;;
  */git/commits)    echo 'new-commit-sha-9999'; exit 0 ;;
  */git/blobs)
    cat >> '$capture_file'
    printf '\\n---blob-sep---\\n' >> '$capture_file'
    echo 'blob-sha-aaa'; exit 0
    ;;
  */git/trees)
    cat > '$capture_file.tree'
    echo 'new-tree-sha-bbb'; exit 0
    ;;
  */git/refs/heads/*)
    if [[ \$is_patch -eq 1 ]]; then echo '{}'; exit 0; fi
    ;;
esac
# Default: default_branch GET on repos/<owner>/<repo>.
echo 'main'
exit 0
"
}

@test "single-pair publish drives the full Trees API flow" {
  echo "<html>x</html>" > q2.html
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Add q2" --pair "q2.html:decks/q2.html"
  [ "$status" -eq 0 ]
  # One blob was created (one body before --- separator).
  [ -s "$capture" ]
  [ "$(grep -c -- '---blob-sep---' "$capture")" -eq 1 ]
  # Tree body lists exactly one entry at the expected path.
  # jq pretty-prints `"path": "value"` (with space) — match either form.
  test -f "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/q2\.html"' "$capture.tree"
}

@test "two-pair publish bundles md+html into ONE tree (one commit, one build)" {
  echo "# Q2" > q2.md
  echo "<html>x</html>" > q2.html
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Add q2" \
    --pair "q2.md:decks/2026-05-03/q2.md" \
    --pair "q2.html:decks/2026-05-03/q2.html"
  [ "$status" -eq 0 ]
  # Two blob bodies were posted (two --- separators).
  [ "$(grep -c -- '---blob-sep---' "$capture")" -eq 2 ]
  # Single tree body with both entries.
  test -f "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/2026-05-03/q2\.md"' "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/2026-05-03/q2\.html"' "$capture.tree"
  # Tree references the parent (base_tree).
  grep -qE '"base_tree":[[:space:]]*"parent-tree-sha-5678"' "$capture.tree"
}

@test "single .md-only pair drives the full Trees API flow" {
  echo "# Q2" > q2.md
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Add q2 md" --pair "q2.md:decks/q2.md"
  [ "$status" -eq 0 ]
  [ -s "$capture" ]
  [ "$(grep -c -- '---blob-sep---' "$capture")" -eq 1 ]
  test -f "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/q2\.md"' "$capture.tree"
}

@test "three-pair publish bundles all entries into ONE tree" {
  echo "a" > a.md
  echo "b" > b.md
  echo "c" > c.md
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Add abc" \
    --pair "a.md:decks/a.md" \
    --pair "b.md:decks/b.md" \
    --pair "c.md:decks/c.md"
  [ "$status" -eq 0 ]
  [ "$(grep -c -- '---blob-sep---' "$capture")" -eq 3 ]
  test -f "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/a\.md"' "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/b\.md"' "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/c\.md"' "$capture.tree"
}

@test "binary --pair file is sent as base64-encoded blob" {
  printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' > q2.png
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Add png" --pair "q2.png:img/q2.png"
  [ "$status" -eq 0 ]
  [ -s "$capture" ]
  # jq -n pretty-prints with whitespace between key/value — match either form.
  grep -qE '"encoding":[[:space:]]*"base64"' "$capture"
}

@test "fails when a src file does not exist" {
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "nope.md:decks/x.md"
  [ "$status" -ne 0 ]
}

@test "fails on missing required args" {
  run "$SCRIPT" --repo alice/ai-docs --message "x"
  [ "$status" -ne 0 ]
  run "$SCRIPT" --repo alice/ai-docs --pair "a.md:b.md"
  [ "$status" -ne 0 ]
  run "$SCRIPT" --message "x" --pair "a.md:b.md"
  [ "$status" -ne 0 ]
}

@test "falls back to 'main' when default_branch lookup returns empty" {
  echo "x" > q2.md
  # Stub: the repo lookup (default fallthrough) returns empty stdout.
  # Script should fall back to main and complete successfully.
  stub_bin gh '#!/bin/bash
url="$2"
is_post=0; is_patch=0
for a in "$@"; do
  [[ "$a" == "POST" ]] && is_post=1
  [[ "$a" == "PATCH" ]] && is_patch=1
done
case "$url" in
  */git/ref/heads/main)         echo "parent-commit-sha-1234"; exit 0 ;;
  */git/commits/*)              echo "parent-tree-sha-5678"; exit 0 ;;
  */git/commits)                echo "new-commit-sha-9999"; exit 0 ;;
  */git/blobs)                  cat >/dev/null; echo "blob-sha-aaa"; exit 0 ;;
  */git/trees)                  cat >/dev/null; echo "new-tree-sha-bbb"; exit 0 ;;
  */git/refs/heads/main)
    if [[ $is_patch -eq 1 ]]; then echo "{}"; exit 0; fi
    ;;
  */git/ref/heads/master|*/git/refs/heads/master)
    echo "MUST NOT use master fallback when default_branch is empty" >&2
    exit 1
    ;;
esac
# Default repo lookup → empty default_branch (real-world flake or odd repo).
echo ""
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "q2.md:q2.md"
  [ "$status" -eq 0 ]
}

@test "rejects dest with .. segments" {
  echo "x" > q2.html
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "q2.html:../../evil.html"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid dest path"* ]]
}

@test "rejects absolute dest" {
  echo "x" > q2.html
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "q2.html:/absolute.html"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid dest path"* ]]
}

@test "emits clear error when repo has no commits (empty)" {
  echo "x" > q2.md
  stub_bin gh '#!/bin/bash
url="$2"
case "$url" in
  */git/ref/heads/*) echo "404 Not Found" >&2; exit 1 ;;
esac
echo "main"
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "q2.md:decks/q2.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no commits"* || "$output" == *empty* || "$output" == *"initial commit"* ]]
}

@test "fails on duplicate --pair dest paths" {
  echo "a" > a.md
  echo "b" > b.md
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  stub_gh_trees_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" \
    --pair "a.md:decks/dup.md" \
    --pair "b.md:decks/dup.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *duplicate* ]]
}

@test "retries PATCH ref once when first attempt fails (race recovery)" {
  echo "x" > q2.md
  capture="$TMP_TEST_DIR/blob-bodies.txt"
  : > "$capture"
  patch_counter="$TMP_TEST_DIR/patch-counter"
  echo 0 > "$patch_counter"
  stub_bin gh "#!/bin/bash
url=\"\$2\"
is_post=0; is_patch=0
for a in \"\$@\"; do
  [[ \"\$a\" == \"POST\" ]] && is_post=1
  [[ \"\$a\" == \"PATCH\" ]] && is_patch=1
done
case \"\$url\" in
  */git/ref/heads/*) echo 'parent-commit-sha-1234'; exit 0 ;;
  */git/commits/*)  echo 'parent-tree-sha-5678'; exit 0 ;;
  */git/commits)    echo 'new-commit-sha-9999'; exit 0 ;;
  */git/blobs)      cat >/dev/null; echo 'blob-sha-aaa'; exit 0 ;;
  */git/trees)      cat >/dev/null; echo 'new-tree-sha-bbb'; exit 0 ;;
  */git/refs/heads/*)
    if [[ \$is_patch -eq 1 ]]; then
      n=\$(cat '$patch_counter')
      n=\$((n+1))
      echo \$n > '$patch_counter'
      if [[ \$n -eq 1 ]]; then
        echo 'race: ref moved' >&2
        exit 1
      fi
      echo '{}'; exit 0
    fi
    ;;
esac
echo 'main'
exit 0
"
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "q2.md:decks/q2.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$patch_counter")" -eq 2 ]
}

@test "uses the repo's default branch (not hard-coded main)" {
  echo "x" > q2.md
  # Custom stub: default_branch is master. Script should read it and use
  # refs/heads/master, never main.
  stub_bin gh '#!/bin/bash
url="$2"
is_post=0; is_patch=0
for a in "$@"; do
  [[ "$a" == "POST" ]] && is_post=1
  [[ "$a" == "PATCH" ]] && is_patch=1
done
case "$url" in
  */git/ref/heads/main)         echo "MUST NOT request main" >&2; exit 1 ;;
  */git/refs/heads/main)
    if [[ $is_patch -eq 1 ]]; then echo "MUST NOT patch main" >&2; exit 1; fi
    ;;
esac
case "$url" in
  */git/ref/heads/master)        echo "parent-commit-sha-1234"; exit 0 ;;
  */git/commits/*)               echo "parent-tree-sha-5678"; exit 0 ;;
  */git/commits)                 echo "new-commit-sha-9999"; exit 0 ;;
  */git/blobs)                   cat >/dev/null; echo "blob-sha-aaa"; exit 0 ;;
  */git/trees)                   cat >/dev/null; echo "new-tree-sha-bbb"; exit 0 ;;
  */git/refs/heads/master)       echo "{}"; exit 0 ;;
esac
echo "master"
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --message "x" --pair "q2.md:decks/q2.md"
  [ "$status" -eq 0 ]
}
