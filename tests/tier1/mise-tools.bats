#!/usr/bin/env bats
# The tool loop of 40-mise. --dry-run hides the uv skip, so the loop runs alone with stubs.

load helpers

# tool_loop <uv: true|false> <tool>...
tool_loop() {
  local loop
  loop="$(sed -n '/^for t in "\${tools\[@\]}"; do$/,/^done$/p' "$REPO_ROOT/modules/40-mise.sh")"
  [ -n "$loop" ]
  run bash -c '
    set -euo pipefail
    has_uv="$1" loop="$2"; shift 2
    DRY_RUN=0 MISE_BIN=false tools=("$@")
    declare -A TOOL_SPECS
    for t in "$@"; do TOOL_SPECS[$t]="$t@1"; done
    command_exists() { "$has_uv"; }
    log() { :; }
    skip() { :; }
    warn() { echo "warn: $*"; }
    run() { echo "run: $*"; }
    eval "$loop"' _ "$1" "$loop" "${@:2}"
}

@test "with no uv, the pipx tools are skipped and the rest install" {
  tool_loop false magic-wormhole azure-cli yq
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'warn: magic-wormhole needs uv'
  echo "$output" | grep -q 'warn: azure-cli needs uv'
  ! echo "$output" | grep -qE 'run: .*(magic-wormhole|azure-cli)@'
  echo "$output" | grep -q "run: .*'yq@1'"
}

@test "with uv, magic-wormhole installs" {
  tool_loop true magic-wormhole
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "run: .*'magic-wormhole@1'"
}
