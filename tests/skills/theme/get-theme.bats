#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/theme/scripts/get-theme.sh)"
}
teardown() { teardown_tmp_test_dir; }

@test "prints theme slug when marker is present" {
  cat > deck.html <<'HTML'
<!doctype html>
<html><head>
<title>x</title>
<!-- ai-docs-theme: forest-canopy -->
<style data-ai-docs-theme="forest-canopy">section{color:#000}</style>
</head><body></body></html>
HTML
  run "$SCRIPT" deck.html
  [ "$status" -eq 0 ]
  [ "$output" = "forest-canopy" ]
}

@test "prints nothing (empty) when no marker is present" {
  cat > deck.html <<'HTML'
<!doctype html>
<html><head><title>x</title></head><body></body></html>
HTML
  run "$SCRIPT" deck.html
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "still exits 0 on a clean html (no-marker is not an error)" {
  echo "<html><head></head><body></body></html>" > deck.html
  run "$SCRIPT" deck.html
  [ "$status" -eq 0 ]
}

@test "missing html exits non-zero" {
  run "$SCRIPT" /nonexistent.html
  [ "$status" -ne 0 ]
}

@test "fails with usage when args are missing" {
  run "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage"* || "$output" == *"Usage"* ]]
}

@test "tolerates extra whitespace around the marker" {
  cat > deck.html <<'HTML'
<html><head>
   <!-- ai-docs-theme: midnight-galaxy -->
</head><body></body></html>
HTML
  run "$SCRIPT" deck.html
  [ "$status" -eq 0 ]
  [ "$output" = "midnight-galaxy" ]
}
