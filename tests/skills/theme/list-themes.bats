#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/theme/scripts/list-themes.sh)"
  THEMES_DIR="$(cd "${BASH_SOURCE[0]%/*}/../../.." && pwd)/skills/theme/themes"
  export THEMES_DIR
}
teardown() { teardown_tmp_test_dir; }

@test "outputs at least one row per theme file in themes/" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  local theme_count
  theme_count="$(ls -1 "$THEMES_DIR"/*.md 2>/dev/null | wc -l | tr -d ' ')"
  # Count markdown table rows that look like '| slug |' or '- slug' — we accept
  # either format; whichever the script chooses, every theme must appear.
  for f in "$THEMES_DIR"/*.md; do
    [ -f "$f" ] || continue
    local slug
    slug="$(basename "$f" .md)"
    echo "$output" | grep -q "$slug" || { echo "list-themes did not mention $slug" >&2; return 1; }
  done
}

@test "each row contains a hex color code (palette swatch hint)" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  # Across the entire output, expect at least one #RRGGBB per theme.
  local hex_count
  hex_count="$(echo "$output" | grep -oE '#[0-9a-fA-F]{6}' | wc -l | tr -d ' ')"
  local theme_count
  theme_count="$(ls -1 "$THEMES_DIR"/*.md 2>/dev/null | wc -l | tr -d ' ')"
  [ "$hex_count" -ge "$theme_count" ]
}

@test "output is a usable markdown shape (table or list)" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  # Either a markdown table header (| Slug | ...) or a list item line (- slug)
  # must be present. We don't pin which — just that the output is structured.
  echo "$output" | grep -qE '(^|[[:space:]])(\|[[:space:]]*[Ss]lug|\-[[:space:]]+[a-z])'
}
