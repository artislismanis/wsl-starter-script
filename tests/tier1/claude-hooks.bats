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

@test "a path that takes a detour to a guarded file is refused" {
  local p
  for p in "$HOME/.claude/x/../settings.json" "$HOME//.claude/settings.json" \
    "$CLAUDE_PROJECT_DIR/lib/../tests/fixtures/base.tar" "tests/fixtures/base.tar"; do
    run hook PreToolUse "$p"
    [ "$status" -eq 2 ] || { echo "let through: $p"; return 1; }
  done
}

@test "a guarded file that is a symlink is refused" {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude" "$HOME/dotfiles"
  echo '{}' > "$HOME/dotfiles/settings.json"
  ln -s ../dotfiles/settings.json "$HOME/.claude/settings.json"
  local p
  for p in "$HOME/.claude/settings.json" "$HOME/dotfiles/settings.json"; do
    run hook PreToolUse "$p"
    [ "$status" -eq 2 ] || { echo "let through: $p"; return 1; }
  done
}

@test "a path the guard can't resolve is refused" {
  ln -s loop "$CLAUDE_PROJECT_DIR/loop"
  run hook PreToolUse "$CLAUDE_PROJECT_DIR/loop"
  [ "$status" -eq 2 ]
}

@test "a missing project folder is refused" {
  local dir
  for dir in "" "$BATS_TEST_TMPDIR/gone"; do
    run env CLAUDE_PROJECT_DIR="$dir" "$REPO_ROOT/.claude/hooks/check-edit.sh" pre <<<'{"tool_input": {"file_path": "/x"}}'
    [ "$status" -eq 2 ] || { echo "let through: [$dir]"; return 1; }
  done
  run env -u CLAUDE_PROJECT_DIR "$REPO_ROOT/.claude/hooks/check-edit.sh" pre <<<'{"tool_input": {"file_path": "/x"}}'
  [ "$status" -eq 2 ]
}

@test "input the guard can't read is refused" {
  local input
  for input in '' 'not json' '{}' '{"tool_input": {}}'; do
    run bash -c '"$1/.claude/hooks/check-edit.sh" pre <<<"$2"' _ "$REPO_ROOT" "$input"
    [ "$status" -eq 2 ] || { echo "let through: [$input]"; return 1; }
  done
}

@test "the guard refuses when jq is missing" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  ln -s "$(command -v bash)" "$(command -v realpath)" "$BATS_TEST_TMPDIR/bin/"
  run env PATH="$BATS_TEST_TMPDIR/bin" "$(command -v bash)" "$REPO_ROOT/.claude/hooks/check-edit.sh" pre <<<'{"tool_input": {"file_path": "/x"}}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"jq"* ]]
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
