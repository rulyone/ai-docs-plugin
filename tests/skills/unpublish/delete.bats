#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/unpublish/scripts/delete.sh)"
}
teardown() { teardown_tmp_test_dir; }

# delete.sh mirrors publish.sh's Git Trees API flow but skips the blob step:
# we already hold the file's SHA (from find-remote.sh upstream) and only need
# to drop entries from the new tree by setting their sha to null.
#
# Flow:
#   1) GET repos/X                          → default_branch
#   2) GET repos/X/git/ref/heads/<branch>   → parent commit SHA
#   3) GET repos/X/git/commits/<sha>        → parent tree SHA
#   4) POST repos/X/git/trees               → new tree SHA
#                                             (entries have sha:null = delete)
#   5) POST repos/X/git/commits             → new commit SHA
#   6) PATCH repos/X/git/refs/heads/<branch> → ref update
#
# Multiple --target flags collapse into ONE tree → ONE commit → ONE Pages
# build → ONE 404 timing window. This is the Option B atomicity contract.

# Captures the tree-POST body so tests can assert that multiple deletions
# were stitched into one tree with sha:null markers.
stub_gh_trees_delete_flow() {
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
  */git/trees)
    cat > '$capture_file.tree'
    echo 'new-tree-sha-bbb'; exit 0
    ;;
  */git/refs/heads/*)
    if [[ \$is_patch -eq 1 ]]; then echo '{}'; exit 0; fi
    ;;
esac
# Default repo lookup: default_branch.
echo 'main'
exit 0
"
}

@test "single --target delete drives the full Trees API flow" {
  capture="$TMP_TEST_DIR/capture"
  stub_gh_trees_delete_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Delete q2" \
    --target "decks/2026-05-03/q2.html:abc123"
  [ "$status" -eq 0 ]
  test -f "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/2026-05-03/q2\.html"' "$capture.tree"
  # Crucial: deletion is signaled by sha:null (not a blob SHA).
  grep -qE '"sha":[[:space:]]*null' "$capture.tree"
  # Tree references the parent so unrelated files survive.
  grep -qE '"base_tree":[[:space:]]*"parent-tree-sha-5678"' "$capture.tree"
}

@test "two --target deletes bundle into ONE tree (one commit, one Pages build)" {
  capture="$TMP_TEST_DIR/capture"
  stub_gh_trees_delete_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "Delete q2" \
    --target "decks/2026-05-03/q2.md:abc111" \
    --target "decks/2026-05-03/q2.html:abc222"
  [ "$status" -eq 0 ]
  # Only ONE tree was POSTed (one commit, one PATCH).
  test -f "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/2026-05-03/q2\.md"' "$capture.tree"
  grep -qE '"path":[[:space:]]*"decks/2026-05-03/q2\.html"' "$capture.tree"
  # Both entries are deletions.
  [ "$(grep -cE '"sha":[[:space:]]*null' "$capture.tree")" -eq 2 ]
}

@test "fails on missing required args" {
  run "$SCRIPT" --repo alice/ai-docs --message "x"
  [ "$status" -ne 0 ]
  run "$SCRIPT" --repo alice/ai-docs --target "x:y"
  [ "$status" -ne 0 ]
  run "$SCRIPT" --message "x" --target "x:y"
  [ "$status" -ne 0 ]
}

@test "rejects malformed --target (no colon)" {
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "no-colon"
  [ "$status" -ne 0 ]
  [[ "$output" == *target* ]]
}

@test "rejects target path with .. segments" {
  capture="$TMP_TEST_DIR/capture"
  stub_gh_trees_delete_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "../../etc/passwd:abc123"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid"* ]] || [[ "$output" == *".."* ]]
}

@test "rejects absolute target path" {
  capture="$TMP_TEST_DIR/capture"
  stub_gh_trees_delete_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "/absolute.html:abc123"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid"* ]] || [[ "$output" == *"absolute"* ]]
}

@test "rejects duplicate --target paths" {
  capture="$TMP_TEST_DIR/capture"
  stub_gh_trees_delete_flow "$capture"
  run "$SCRIPT" --repo alice/ai-docs --message "x" \
    --target "decks/dup.md:aaa" \
    --target "decks/dup.md:bbb"
  [ "$status" -ne 0 ]
  [[ "$output" == *duplicate* ]]
}

@test "emits clear error when repo has no commits (empty)" {
  stub_bin gh '#!/bin/bash
url="$2"
case "$url" in
  */git/ref/heads/*) echo "404 Not Found" >&2; exit 1 ;;
esac
echo "main"
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "decks/q2.md:abc"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no commits"* || "$output" == *empty* || "$output" == *"initial commit"* ]]
}

@test "retries PATCH ref once when first attempt fails (race recovery)" {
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
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "decks/q2.md:abc"
  [ "$status" -eq 0 ]
  [ "$(cat "$patch_counter")" -eq 2 ]
}

@test "uses the repo's default branch (not hard-coded main)" {
  # Custom stub: default_branch is master. Script must request refs/heads/master,
  # never refs/heads/main — both lookup AND patch.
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
  */git/trees)                   cat >/dev/null; echo "new-tree-sha-bbb"; exit 0 ;;
  */git/refs/heads/master)       echo "{}"; exit 0 ;;
esac
echo "master"
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "decks/q2.md:abc"
  [ "$status" -eq 0 ]
}

@test "fails on unknown arg" {
  run "$SCRIPT" --repo alice/ai-docs --message "x" --target "decks/q2.md:abc" --extra-flag whatever
  [ "$status" -ne 0 ]
}
