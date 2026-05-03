#!/usr/bin/env bash
# Shared test helpers. Source from any .bats file with: load helpers

# Set TMP_TEST_DIR before each test, cleaned in teardown.
setup_tmp_test_dir() {
  TMP_TEST_DIR="$(mktemp -d -t ai-docs-test.XXXXXX)"
  export TMP_TEST_DIR
  cd "$TMP_TEST_DIR" || exit 1
}

teardown_tmp_test_dir() {
  if [[ -n "$TMP_TEST_DIR" && -d "$TMP_TEST_DIR" ]]; then
    rm -rf "$TMP_TEST_DIR"
  fi
}

# Resolve path to a script in the plugin source tree, regardless of CWD.
plugin_script() {
  local rel="$1"
  echo "$BATS_TEST_DIRNAME/../../$rel"
}

# Stub a binary on PATH for the duration of a test.
# Usage: stub_bin gh '#!/bin/bash\necho "stubbed gh: $@"\n'
stub_bin() {
  local name="$1"
  local body="$2"
  local stub_dir="$TMP_TEST_DIR/_stubs"
  mkdir -p "$stub_dir"
  printf '%s' "$body" > "$stub_dir/$name"
  chmod +x "$stub_dir/$name"
  PATH="$stub_dir:$PATH"
  export PATH
}
