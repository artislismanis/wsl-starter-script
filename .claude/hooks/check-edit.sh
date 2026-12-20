#!/usr/bin/env bash
# Usage: check-edit.sh pre|post   (the hook's JSON arrives on stdin)
set -euo pipefail

file="$(jq -r '.tool_input.file_path // empty')"
[ -n "$file" ] || exit 0

refuse() { echo "Refuse: $1" >&2; exit 2; }

if [ "$1" = "pre" ]; then
  case "$file" in
    "$HOME/.claude/settings.json"|"$HOME/.claude/scripts/statusline.sh"|"$HOME/.claude/mcp.example.json")
      refuse "'$file' is a rendered user-global Claude config. Edit the source under claude/ in this repo instead." ;;
    "$CLAUDE_PROJECT_DIR"/tests/fixtures/*)
      refuse "'$file' lives under tests/fixtures/, which holds cached binaries and is gitignored." ;;
  esac
  exit 0
fi

case "$file" in "$CLAUDE_PROJECT_DIR"/*) ;; *) exit 0 ;; esac
cd "$CLAUDE_PROJECT_DIR"

./lint.sh "$file" >&2 || exit 2

case "$file" in
  */claude/settings.json.tmpl)
    grep -qF '__PERMISSION_MODE__' "$file" || refuse "$file lost the __PERMISSION_MODE__ placeholder that 50-claude-code.sh fills in." ;;
  */tests/tier1/*.bats)
    if command -v bats >/dev/null 2>&1; then
      bats --print-output-on-failure "$file" >&2 || exit 2
    else
      echo "bats not installed; skipping $file." >&2
    fi ;;
esac
