#!/usr/bin/env bats
#
# Hook A contract:
#   1. Trigger when Bash failed: prefer .tool_response.is_error (boolean,
#      locale-independent). Fall back to output-keyword heuristic if is_error
#      is absent.
#   2. Identify the wrapped binary structurally from tool_input.command:
#      direct invocation (marp/pandoc/gh) OR plugin script that wraps one
#      (find-remote.sh / publish.sh / delete.sh / setup-wizard.sh / status.sh
#      → gh; build-marp.sh → marp; build-pandoc.sh → pandoc) OR
#      `npx ... @marp-team/marp-cli` → marp. Locale-independent because cmd
#      paths are not translated.
#   3. Emit a combined install+auth hint per binary. The gh hint covers BOTH
#      "not installed" and "not authenticated" since we can't always tell
#      which from the output (especially in non-English locales).

load ../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script hooks/build-error-context.sh)"
}
teardown() { teardown_tmp_test_dir; }

# ---------------------------------------------------------------------------
# Direct binary invocations (locale-fragile fallback path: is_error absent,
# output keyword used to infer failure happened).
# ---------------------------------------------------------------------------

@test "direct: marp not found → emits marp install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"marp deck.md"},"tool_response":{"output":"bash: marp: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"npm i -g @marp-team/marp-cli"* ]]
}

@test "direct: pandoc not found → emits pandoc install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"pandoc x.md"},"tool_response":{"output":"bash: pandoc: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"brew install pandoc"* ]]
}

@test "direct: pandoc 'not found' (sh phrasing) → emits pandoc install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"pandoc x.md"},"tool_response":{"output":"sh: 1: pandoc: not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"brew install pandoc"* ]]
}

@test "direct: gh missing → combined hint includes brew install gh" {
  input='{"tool_name":"Bash","tool_input":{"command":"gh repo create x"},"tool_response":{"output":"bash: gh: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"brew install gh"* ]]
}

@test "direct: gh auth banner → combined hint includes gh auth login" {
  input='{"tool_name":"Bash","tool_input":{"command":"gh repo create x"},"tool_response":{"output":"error: To get started with GitHub CLI, please run:  gh auth login"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh auth login"* ]]
}

@test "direct: npx wrapping marp-cli that fails with ENOENT → emits marp install hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"npx --yes @marp-team/marp-cli x.md"},"tool_response":{"output":"npm ERR! ENOENT"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"marp"* ]]
}

# ---------------------------------------------------------------------------
# Plugin-script wrappers (the realistic plugin failure shape).
# ---------------------------------------------------------------------------

@test "wrapper: find-remote.sh + gh-auth banner → emits gh hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"/abs/path/to/find-remote.sh --repo x/y --slug z"},"tool_response":{"output":"error: To get started with GitHub CLI, please run:  gh auth login\nAlternatively, populate the GH_TOKEN environment variable.\n"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh auth login"* ]]
}

@test "wrapper: publish.sh + gh missing → emits gh hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"/abs/path/publish.sh --repo x/y --pair a:b"},"tool_response":{"output":"bash: gh: command not found\n"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"brew install gh"* ]]
}

@test "wrapper: build-marp.sh + marp missing → emits marp hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"/abs/path/build-marp.sh deck.md"},"tool_response":{"output":"bash: marp: command not found\n"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"npm i -g @marp-team/marp-cli"* ]]
}

@test "wrapper: build-pandoc.sh + pandoc missing → emits pandoc hint" {
  input='{"tool_name":"Bash","tool_input":{"command":"/abs/path/build-pandoc.sh x.md y.html"},"tool_response":{"output":"bash: pandoc: command not found\n"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"brew install pandoc"* ]]
}

@test "wrapper: each gh-wrapping script (status, delete, setup-wizard) → emits gh hint" {
  for script in status.sh delete.sh setup-wizard.sh; do
    input="{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"/abs/$script --foo bar\"},\"tool_response\":{\"output\":\"bash: gh: command not found\\n\"}}"
    run bash -c "echo '$input' | '$SCRIPT'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"brew install gh"* ]] || { echo "Failed for $script: $output" >&2; return 1; }
  done
}

# ---------------------------------------------------------------------------
# is_error path: locale-independent, output content irrelevant for triggering.
# ---------------------------------------------------------------------------

@test "is_error=true alone triggers — locale-independent, French gh error" {
  input='{"tool_name":"Bash","tool_input":{"command":"/abs/find-remote.sh --repo x/y --slug z"},"tool_response":{"output":"erreur: vous devez vous connecter — exécutez gh auth login","is_error":true}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh"* ]]
}

@test "is_error=true + direct gh + empty output → still emits (no English keyword needed)" {
  input='{"tool_name":"Bash","tool_input":{"command":"gh repo view rulyone/x"},"tool_response":{"output":"","is_error":true}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh"* ]]
}

@test "is_error=true + unrecognized binary → silent (no false-positive hint)" {
  input='{"tool_name":"Bash","tool_input":{"command":"ls /nope"},"tool_response":{"output":"some-error","is_error":true}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "is_error=false + recognized binary + failure-keyword in output → silent (trust is_error)" {
  # Edge: a successful gh call whose output happens to mention 'command not found'.
  # is_error takes precedence over the output heuristic.
  input='{"tool_name":"Bash","tool_input":{"command":"gh repo view"},"tool_response":{"output":"description contains the phrase command not found","is_error":false}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------------------------------------------------------------------------
# Negative triggers (no fire).
# ---------------------------------------------------------------------------

@test "non-Bash tool input → silent" {
  input='{"tool_name":"Read","tool_input":{"file_path":"foo"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "empty stdin → silent" {
  run bash -c "printf '' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Bash success (no error markers) → silent" {
  input='{"tool_name":"Bash","tool_input":{"command":"marp deck.md"},"tool_response":{"output":"deck.html"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "unrelated bash failure (ls) → silent (binary not in our scope)" {
  input='{"tool_name":"Bash","tool_input":{"command":"ls /nope"},"tool_response":{"output":"ls: /nope: No such file or directory"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "marpish substring (echo marpish) → silent (basename is echo, not marp)" {
  input='{"tool_name":"Bash","tool_input":{"command":"echo marpish"},"tool_response":{"output":"bash: marpish: command not found"}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "github (binary path containing gh) → silent (basename is github, not gh)" {
  # Defense against substring false-positive: a hypothetical command named
  # `github` shouldn't trip the gh matcher. basename equality is exact.
  input='{"tool_name":"Bash","tool_input":{"command":"/usr/local/bin/github frobnicate"},"tool_response":{"output":"bash: github: command not found","is_error":true}}'
  run bash -c "echo '$input' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
