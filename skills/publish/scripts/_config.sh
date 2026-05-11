#!/usr/bin/env bash
# Resolve the config path based on plugin install scope, and read/write it.
# Usage:
#   _config.sh path             → print the resolved config.json path
#   _config.sh read             → print config contents (exit nonzero if missing)
#   _config.sh write            → read JSON from stdin, write atomically to config path

set -euo pipefail

CMD="${1:?usage: _config.sh path|read|write}"

resolve_path() {
  # Project-scope override: walk CWD ancestors for an .ai-docs/ marker dir.
  # First match wins. Lets a user override the install-scope default by running
  # `mkdir <proj>/.ai-docs` from any project root.
  local dir="$PWD"
  while [[ "$dir" != "/" && -n "$dir" ]]; do
    if [[ -d "$dir/.ai-docs" ]]; then
      echo "$dir/.ai-docs/config.json"
      return
    fi
    dir="$(dirname "$dir")"
  done

  local root="${CLAUDE_PLUGIN_ROOT:-}"
  if [[ -z "$root" ]]; then
    # Fallback: derive from script location (scripts/ → publish/ → skills/ → plugin root).
    root="$(cd "$(dirname "$0")/../../.." && pwd)"
  fi

  # User-scope: anything under $HOME/.claude/ (covers .../plugins/<name>/ and .../plugins/cache/...).
  if [[ "$root" == "$HOME/.claude/"* ]]; then
    echo "$HOME/.config/ai-docs/config.json"
    return
  fi

  # Project-scope: any path with /.claude/plugins/ inside it. Project root is the prefix before that.
  if [[ "$root" == *"/.claude/plugins/"* ]]; then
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
    # Project-scope only: ensure .gitignore in project root ignores .ai-docs/
    if [[ "$p" == *"/.ai-docs/config.json" ]]; then
      project_root="${p%/.ai-docs/config.json}"
      if [[ -f "$project_root/.gitignore" ]]; then
        if ! grep -q '^\.ai-docs/$' "$project_root/.gitignore"; then
          printf '\n.ai-docs/\n' >> "$project_root/.gitignore"
        fi
      else
        echo '.ai-docs/' > "$project_root/.gitignore"
      fi
    fi
    ;;
  *)
    echo "usage: _config.sh path|read|write" >&2
    exit 2
    ;;
esac
