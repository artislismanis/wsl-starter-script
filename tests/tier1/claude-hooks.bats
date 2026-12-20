#!/usr/bin/env bats
# The Claude Code edit hooks in .claude/settings.json.

load helpers

setup() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$CLAUDE_PROJECT_DIR"/{claude,tests/tier1}
  cp -r "$REPO_ROOT/lint.sh" "$REPO_ROOT/.githooks" "$REPO_ROOT/.claude" "$CLAUDE_PROJECT_DIR/"
}

# Runs the commands that settings.json names for an event, the way Claude Code does.
hook() {
  local cmd
  cmd="$(jq -r --arg e "$1" '.hooks[$e][].hooks[].command' "$REPO_ROOT/.claude/settings.json")"
  jq -n --arg f "$2" '{tool_input: {file_path: $f}}' | bash -c "$cmd"
}

@test "an edit to the rendered settings.json is refused" {
  run hook PreToolUse "$HOME/.claude/settings.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"claude/"* ]]
}

@test "an edit to Claude's own memory files is allowed" {
  run hook PreToolUse "$HOME/.claude/projects/x/memory/note.md"
  [ "$status" -eq 0 ]
}

@test "an edit under tests/fixtures is refused" {
  run hook PreToolUse "$CLAUDE_PROJECT_DIR/tests/fixtures/base.tar"
  [ "$status" -eq 2 ]
}

@test "an ordinary edit is allowed" {
  run hook PreToolUse "$CLAUDE_PROJECT_DIR/install.sh"
  [ "$status" -eq 0 ]
}

@test "a broken shell file fails after the edit" {
  printf '#!/usr/bin/env bash\nif then\n' > "$CLAUDE_PROJECT_DIR/broken.sh"
  run hook PostToolUse "$CLAUDE_PROJECT_DIR/broken.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *"broken.sh"* ]]
}

@test "a settings template without its placeholder fails after the edit" {
  echo '{}' > "$CLAUDE_PROJECT_DIR/claude/settings.json.tmpl"
  run hook PostToolUse "$CLAUDE_PROJECT_DIR/claude/settings.json.tmpl"
  [ "$status" -eq 2 ]
}

@test "a failing tier 1 test fails after the edit" {
  printf '@test "no" {\n  false\n}\n' > "$CLAUDE_PROJECT_DIR/tests/tier1/no.bats"
  run hook PostToolUse "$CLAUDE_PROJECT_DIR/tests/tier1/no.bats"
  [ "$status" -eq 2 ]
}
