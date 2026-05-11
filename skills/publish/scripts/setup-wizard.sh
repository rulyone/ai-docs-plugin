#!/usr/bin/env bash
# First-time setup: gh auth check, create repo, enable Pages, PUT README, persist config.
# Usage: setup-wizard.sh --owner <owner> --repo <repo-name> --visibility public|private
# Exits 0 on success.

set -euo pipefail

OWNER=""
REPO=""
VISIBILITY="public"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --owner) OWNER="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --visibility) VISIBILITY="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$OWNER" && -n "$REPO" ]] || { echo "--owner and --repo required" >&2; exit 2; }

case "$VISIBILITY" in
  public|private) ;;
  *) echo "--visibility must be 'public' or 'private' (got: $VISIBILITY)" >&2; exit 2 ;;
esac

# 1. Verify gh is authenticated.
if ! gh auth status >/dev/null 2>&1; then
  echo "error: gh CLI is not authenticated. Run: gh auth login" >&2
  exit 1
fi

# 2. Create the repo (no clone).
echo "Creating $OWNER/$REPO ($VISIBILITY)..."
gh repo create "$OWNER/$REPO" "--$VISIBILITY" --add-readme >/dev/null

# 3. Enable Pages from main branch root. Tolerate 409 (already enabled).
echo "Enabling GitHub Pages..."
if ! pages_err="$(gh api "repos/$OWNER/$REPO/pages" -X POST \
    -f "source[branch]=main" \
    -f "source[path]=/" 2>&1 >/dev/null)"; then
  case "$pages_err" in
    *409*|*"already exists"*|*"already configured"*)
      echo "(pages already enabled — continuing)"
      ;;
    *)
      if [[ "$VISIBILITY" == "private" ]]; then
        echo "error: failed to enable GitHub Pages on the private repo $OWNER/$REPO." >&2
        echo "       private Pages requires a paid GitHub plan (Pro / Team / Enterprise)." >&2
        echo "       options: (a) upgrade your plan, (b) re-run setup with --visibility public," >&2
        echo "                (c) delete the repo manually if you don't want to keep it." >&2
        echo "       raw error: $pages_err" >&2
      else
        echo "$pages_err" >&2
      fi
      exit 1
      ;;
  esac
fi

# 4. PUT a tailored README (overwrites the auto-generated one).
TPL="$SCRIPT_DIR/../templates/repo-init/README.md"
README_RENDERED="$(sed -e "s/{{REPO_NAME}}/$REPO/g" -e "s/{{OWNER}}/$OWNER/g" "$TPL")"

# Encode README without line wrapping (BSD vs GNU base64).
case "$(uname)" in
  Darwin) README_B64="$(printf '%s' "$README_RENDERED" | base64 | tr -d '\n')" ;;
  *) README_B64="$(printf '%s' "$README_RENDERED" | base64 -w0)" ;;
esac

# Get the existing README SHA (auto-created by --add-readme).
README_SHA="$(gh api "repos/$OWNER/$REPO/contents/README.md" --jq '.sha' 2>/dev/null || true)"
if [[ -n "$README_SHA" ]]; then
  gh api "repos/$OWNER/$REPO/contents/README.md" -X PUT \
    -f "message=Tailored README from ai-docs setup" \
    -f "content=$README_B64" \
    -f "sha=$README_SHA" >/dev/null
else
  gh api "repos/$OWNER/$REPO/contents/README.md" -X PUT \
    -f "message=Initial README from ai-docs setup" \
    -f "content=$README_B64" >/dev/null
fi

# 5. Persist config.
CONFIG_JSON="$(cat <<JSON
{
  "provider": "github-pages",
  "repo": "$OWNER/$REPO",
  "visibility": "$VISIBILITY",
  "default_folders": {
    "deck": "decks",
    "report": "reports",
    "general": "docs"
  }
}
JSON
)"

echo "$CONFIG_JSON" | "$SCRIPT_DIR/_config.sh" write
SAVED_PATH="$("$SCRIPT_DIR/_config.sh" path)"
echo "Setup complete. Config saved at: $SAVED_PATH"
if [[ "$SAVED_PATH" == "$HOME/.config/ai-docs/config.json" ]]; then
  echo "Tip: to use a different repo for a specific project, run \`mkdir <project>/.ai-docs\` in that project's root and re-run publish — the wizard will save config there instead."
fi
