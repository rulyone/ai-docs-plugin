#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/setup-wizard.sh)"
  export HOME="$TMP_TEST_DIR/fake-home"
  mkdir -p "$HOME"
  export CLAUDE_PLUGIN_ROOT="$HOME/.claude/plugins/ai-docs"
}
teardown() { teardown_tmp_test_dir; }

@test "halts when gh is not authenticated" {
  stub_bin gh $'#!/bin/bash\nif [[ "$1" == "auth" && "$2" == "status" ]]; then exit 1; fi\nexit 0\n'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -ne 0 ]
  [[ "$output" == *"gh auth"* || "$output" == *"not authenticated"* ]]
}

@test "creates repo, enables Pages, persists config when authenticated" {
  # Stub bypasses --jq; for the GET README sha call return empty (post-jq output for missing field).
  stub_bin gh $'#!/bin/bash
if [[ "$1" == "auth" && "$2" == "status" ]]; then exit 0; fi
if [[ "$1" == "repo" && "$2" == "create" ]]; then echo "Created"; exit 0; fi
if [[ "$1" == "api" ]]; then
  case "$2" in
    *pages*) echo "{}"; exit 0 ;;
    *contents/README.md*)
      # If --jq is present (GET sha call), emit empty (no sha key); else PUT call, emit {}.
      for a in "$@"; do
        if [[ "$a" == "--jq" ]]; then echo ""; exit 0; fi
      done
      echo "{}"; exit 0
      ;;
  esac
fi
exit 0
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  test -f "$HOME/.config/ai-docs/config.json"
  grep -q '"repo": "alice/ai-docs"' "$HOME/.config/ai-docs/config.json"
}

@test "fails on bad args" {
  # Both required args present is the success path (covered above);
  # missing either should fail with the validation message.
  run "$SCRIPT" --owner alice
  [ "$status" -ne 0 ]
  run "$SCRIPT" --repo ai-docs
  [ "$status" -ne 0 ]
  run "$SCRIPT"
  [ "$status" -ne 0 ]
}

@test "tolerates Pages 409 (already enabled, continuing)" {
  # Simulate the Pages POST returning 409 because Pages was set up out-of-band.
  # The wizard should treat this as idempotent: log a note and continue, not abort.
  stub_bin gh $'#!/bin/bash
if [[ "$1" == "auth" && "$2" == "status" ]]; then exit 0; fi
if [[ "$1" == "repo" && "$2" == "create" ]]; then echo "Created"; exit 0; fi
if [[ "$1" == "api" ]]; then
  case "$2" in
    *pages*)
      # Find the method (-X POST) so only POST returns 409.
      for ((i=1; i<=$#; i++)); do
        if [[ "${!i}" == "-X" ]]; then
          j=$((i+1))
          if [[ "${!j}" == "POST" ]]; then
            echo "HTTP 409: Pages source is already configured" >&2
            exit 1
          fi
        fi
      done
      echo "{}"; exit 0
      ;;
    *contents/README.md*)
      for a in "$@"; do
        if [[ "$a" == "--jq" ]]; then echo ""; exit 0; fi
      done
      echo "{}"; exit 0
      ;;
  esac
fi
exit 0
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  test -f "$HOME/.config/ai-docs/config.json"
  grep -q '"repo": "alice/ai-docs"' "$HOME/.config/ai-docs/config.json"
  [[ "$output" == *"already enabled"* || "$output" == *"already configured"* ]]
}

@test "fails fast on invalid --visibility value" {
  # Avoid relying on gh: validation must happen before any gh call.
  # If validation works, no gh stub is needed; if it doesn't, the missing gh
  # would still fail but with a different signature — assert on the message.
  stub_bin gh $'#!/bin/bash\nexit 0\n'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility internal
  [ "$status" -eq 2 ]
  [[ "$output" == *"public"* ]]
  [[ "$output" == *"private"* ]]
}

@test "persists visibility field in config (public)" {
  stub_bin gh $'#!/bin/bash
if [[ "$1" == "auth" && "$2" == "status" ]]; then exit 0; fi
if [[ "$1" == "repo" && "$2" == "create" ]]; then echo "Created"; exit 0; fi
if [[ "$1" == "api" ]]; then
  case "$2" in
    *pages*) echo "{}"; exit 0 ;;
    *contents/README.md*)
      for a in "$@"; do
        if [[ "$a" == "--jq" ]]; then echo ""; exit 0; fi
      done
      echo "{}"; exit 0
      ;;
  esac
fi
exit 0
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility public
  [ "$status" -eq 0 ]
  grep -q '"visibility": "public"' "$HOME/.config/ai-docs/config.json"
}

@test "persists visibility field in config (private)" {
  stub_bin gh $'#!/bin/bash
if [[ "$1" == "auth" && "$2" == "status" ]]; then exit 0; fi
if [[ "$1" == "repo" && "$2" == "create" ]]; then echo "Created"; exit 0; fi
if [[ "$1" == "api" ]]; then
  case "$2" in
    *pages*) echo "{}"; exit 0 ;;
    *contents/README.md*)
      for a in "$@"; do
        if [[ "$a" == "--jq" ]]; then echo ""; exit 0; fi
      done
      echo "{}"; exit 0
      ;;
  esac
fi
exit 0
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility private
  [ "$status" -eq 0 ]
  grep -q '"visibility": "private"' "$HOME/.config/ai-docs/config.json"
}

@test "private + Pages-enable failure surfaces paid-plan message" {
  # Simulate gh api Pages POST returning a non-409 failure (typical free-plan-private case).
  stub_bin gh $'#!/bin/bash
if [[ "$1" == "auth" && "$2" == "status" ]]; then exit 0; fi
if [[ "$1" == "repo" && "$2" == "create" ]]; then echo "Created"; exit 0; fi
if [[ "$1" == "api" ]]; then
  case "$2" in
    *pages*)
      for ((i=1; i<=$#; i++)); do
        if [[ "${!i}" == "-X" ]]; then
          j=$((i+1))
          if [[ "${!j}" == "POST" ]]; then
            echo "HTTP 422: Upgrade your plan to enable Pages on this private repository" >&2
            exit 1
          fi
        fi
      done
      echo "{}"; exit 0
      ;;
  esac
fi
exit 0
'
  run "$SCRIPT" --owner alice --repo ai-docs --visibility private
  [ "$status" -ne 0 ]
  [[ "$output" == *"paid GitHub plan"* ]]
  [[ "$output" == *"Pro"* ]]
  # Config should NOT be persisted on failure.
  ! test -f "$HOME/.config/ai-docs/config.json"
}
