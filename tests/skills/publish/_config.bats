#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/_config.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "user-scope install resolves to ~/.config/ai-docs/config.json" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/.config/ai-docs/config.json" ]
}

@test "marketplace cache install also resolves to user-scope path" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/cache/marketplace/ai-docs/1.0.0"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/.config/ai-docs/config.json" ]
}

@test "project-scope install resolves to <project>/.ai-docs/config.json" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  PROJECT="$TMP_TEST_DIR/myproject"
  mkdir -p "$PROJECT/.claude/plugins/ai-docs"
  cd "$PROJECT"
  export CLAUDE_PLUGIN_ROOT="$PROJECT/.claude/plugins/ai-docs"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJECT/.ai-docs/config.json" ]
}

@test "write then read round-trips JSON" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  echo '{"provider":"github-pages","repo":"alice/ai-docs"}' | "$SCRIPT" write
  run "$SCRIPT" read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"repo":"alice/ai-docs"'* ]]
}

@test "read returns nonzero when no config exists" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  run "$SCRIPT" read
  [ "$status" -ne 0 ]
}

@test "project-scope write appends .ai-docs/ to existing .gitignore" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  PROJECT="$TMP_TEST_DIR/myproj"
  mkdir -p "$PROJECT/.claude/plugins/ai-docs"
  echo "node_modules/" > "$PROJECT/.gitignore"
  cd "$PROJECT"
  export CLAUDE_PLUGIN_ROOT="$PROJECT/.claude/plugins/ai-docs"
  echo '{"x":1}' | "$SCRIPT" write
  grep -q '^\.ai-docs/$' "$PROJECT/.gitignore"
  grep -q '^node_modules/$' "$PROJECT/.gitignore"
}

@test "project-scope write creates .gitignore if absent" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  PROJECT="$TMP_TEST_DIR/myproj2"
  mkdir -p "$PROJECT/.claude/plugins/ai-docs"
  cd "$PROJECT"
  export CLAUDE_PLUGIN_ROOT="$PROJECT/.claude/plugins/ai-docs"
  echo '{"x":1}' | "$SCRIPT" write
  test -f "$PROJECT/.gitignore"
  grep -q '^\.ai-docs/$' "$PROJECT/.gitignore"
}

@test "walk-up: .ai-docs/ at CWD root returns project-scope under user-scope install" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  PROJECT="$TMP_TEST_DIR/walkup-cwd"
  mkdir -p "$PROJECT/.ai-docs"
  cd "$PROJECT"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJECT/.ai-docs/config.json" ]
}

@test "walk-up: .ai-docs/ in ancestor returns project-scope from subdir" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  PROJECT="$TMP_TEST_DIR/walkup-sub"
  mkdir -p "$PROJECT/.ai-docs"
  mkdir -p "$PROJECT/src/sub"
  cd "$PROJECT/src/sub"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJECT/.ai-docs/config.json" ]
}

@test "walk-up: no .ai-docs/ marker falls back to user-scope" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  mkdir -p "$TMP_TEST_DIR/no-marker"
  cd "$TMP_TEST_DIR/no-marker"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  run "$SCRIPT" path
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/.config/ai-docs/config.json" ]
}

@test "walk-up: project marker config overrides user-scope config on read" {
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME/.config/ai-docs"
  echo '{"repo":"user/default"}' > "$HOME/.config/ai-docs/config.json"
  PROJECT="$TMP_TEST_DIR/walkup-override"
  mkdir -p "$PROJECT/.ai-docs"
  echo '{"repo":"proj/specific"}' > "$PROJECT/.ai-docs/config.json"
  cd "$PROJECT"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
  run "$SCRIPT" read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"repo":"proj/specific"'* ]]
}
