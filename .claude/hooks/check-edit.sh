#!/usr/bin/env bash
# Usage: check-edit.sh pre|post   (the hook's JSON arrives on stdin)
set -euo pipefail

refuse() { echo "Refuse: $1" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || refuse "the edit hooks need jq. Install it with: sudo apt-get install jq"
file="$(jq -er '.tool_input.file_path | select(. != "")' 2>/dev/null)" || refuse "the edit hook found no file path in its input."

cd "$CLAUDE_PROJECT_DIR"
file="$(realpath -m -- "$file")"
repo="$(realpath -m -- "$CLAUDE_PROJECT_DIR")"
claude="$(realpath -m -- "$HOME/.claude")"

if [ "$1" = "pre" ]; then
  case "$file" in
    "$claude/settings.json"|"$claude/scripts/statusline.sh"|"$claude/mcp.example.json")
      refuse "'$file' is a rendered user-global Claude config. Edit the source under claude/ in this repo instead." ;;
    "$repo"/tests/fixtures/*)
      refuse "'$file' lives under tests/fixtures/, which holds cached binaries and is gitignored." ;;
  esac
  exit 0
fi

case "$file" in "$repo"/*) ;; *) exit 0 ;; esac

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
