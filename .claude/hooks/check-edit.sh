#!/usr/bin/env bash
# Usage: check-edit.sh pre|post   (the hook's JSON arrives on stdin)
set -euo pipefail

refuse() { echo "Refuse: $1" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || refuse "the edit hooks need jq. Install it with: sudo apt-get install jq"
file="$(jq -er '.tool_input.file_path | select(. != "")' 2>/dev/null)" || refuse "the edit hook found no file path in its input."

[ -d "${CLAUDE_PROJECT_DIR:-}" ] && cd "$CLAUDE_PROJECT_DIR" || refuse "CLAUDE_PROJECT_DIR is not a folder."
resolve() { realpath -m -- "$1" 2>/dev/null || refuse "can't resolve the path '$1'."; }
file="$(resolve "$file")" || exit 2
repo="$(resolve "$CLAUDE_PROJECT_DIR")" || exit 2

if [ "$1" = "pre" ]; then
  for name in settings.json scripts/statusline.sh mcp.example.json; do
    guarded="$(resolve "$HOME/.claude/$name")" || exit 2
    [ "$file" != "$guarded" ] || refuse "'$file' is a rendered user-global Claude config. Edit the source under claude/ in this repo instead."
  done
  case "$file" in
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
