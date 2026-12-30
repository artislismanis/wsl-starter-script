#!/usr/bin/env bats
# The plan: presets, NEEDS / PROVIDES resolution, install order, VM warnings.

load helpers

setup() {
  REAL_HOME="$HOME"
  STUBS="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUBS"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  cd "$REPO_ROOT"
}

stub() {
  printf '#!/bin/sh\nexit %s\n' "$2" >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}

# Without ~/.local/bin: a real wt or herdr there would hide what's being tested.
plan() { PATH="$STUBS:${PATH//$REAL_HOME\/.local\/bin:/}" run --separate-stderr ./install.sh "$@" --print-plan --non-interactive; }

@test "every NEEDS has a module that PROVIDES it" {
  local m cmd
  for m in modules/*.sh; do
    for cmd in $(sed -n 's/^# NEEDS=//p' "$m"); do
      grep -lE "^# PROVIDES=(.* )?$cmd( |$)" modules/*.sh >/dev/null || { echo "$m needs $cmd"; return 1; }
    done
  done
}

@test "--workshop adds the groups for what's missing, in install order" {
  plan --workshop
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'added workflow: needed by 55-workshop (wt)'
  echo "$output" | grep -q 'added herdr: needed by 55-workshop (herdr)'
  [ "$(echo "$output" | grep -n '  workflow:' | cut -d: -f1)" -lt "$(echo "$output" | grep -n '  workshop:' | cut -d: -f1)" ]
}

@test "a tool that's already there adds nothing" {
  stub wt 0; stub hunk 0; stub herdr 0; stub gh 0; stub fzf 0; stub wl-copy 0; stub jq 0
  plan --workshop
  [ "$status" -eq 0 ]
  ! echo "$output" | grep -q 'added'
}

@test "a tool in ~/.local/bin counts, on PATH or not" {
  mkdir -p "$HOME/.local/bin"
  printf '#!/bin/sh\n' >"$HOME/.local/bin/wt"
  chmod +x "$HOME/.local/bin/wt"
  plan --workshop
  ! echo "$output" | grep -q 'needed by 55-workshop (wt)'
}

@test "presets differ as documented" {
  plan --preset dev
  ! echo "$output" | grep -qE '  (workflow|docker|workshop):'
  plan --preset ai
  echo "$output" | grep -q '  workshop:'
  ! echo "$output" | grep -qE '  (docker|tailscale):'
  plan --preset full
  echo "$output" | grep -q '  docker:'
  echo "$output" | grep -q '  tailscale:'
  echo "$output" | grep -q 'MISE_TOOLS=.*terraform'
  ! echo "$output" | grep -q '  podman:'
}

@test "a preset takes extra groups, and MISE_TOOLS wins over the stack list" {
  MISE_TOOLS=lazygit plan --preset full --podman
  echo "$output" | grep -q '  podman:'
  echo "$output" | grep -q 'MISE_TOOLS=lazygit$'
}

@test "--preset full plans every tool in TOOL_SPECS" {
  local keys key
  keys="$(sed -n '/^declare -A TOOL_SPECS=(/,/^)/s/^  \[\([^]]*\)\]=.*/\1/p' modules/40-mise.sh)"
  [ -n "$keys" ]
  MISE_TOOLS= plan --preset full
  [ "$status" -eq 0 ]
  for key in $keys; do
    echo "$output" | grep -qE "MISE_TOOLS=(.*,)?$key(,|\$)" || { echo "STACK_TOOLS lacks $key"; return 1; }
  done
}

@test "--all is gone" {
  plan --all
  [ "$status" -ne 0 ]
  echo "$stderr" | grep -q 'Unknown flag: --all'
}

@test "an unknown preset is refused" {
  plan --preset nope
  [ "$status" -ne 0 ]
  echo "$stderr" | grep -q 'Unknown preset: nope'
}

@test "warns about docker0 or tailscale0 when this distro's service isn't running" {
  stub ip 0; stub systemctl 3
  plan --docker --tailscale
  [ "$status" -eq 0 ]
  echo "$stderr" | grep -q 'Docker: docker0 exists'
  echo "$stderr" | grep -q 'Tailscale: tailscale0 exists'
}

@test "no warning when this distro runs the service, or there's no interface" {
  stub ip 0; stub systemctl 0
  plan --docker
  ! echo "$stderr" | grep -q 'exists'
  stub ip 1; stub systemctl 3
  plan --docker
  ! echo "$stderr" | grep -q 'exists'
}

@test "the VM warning also covers --module" {
  stub ip 0; stub systemctl 3
  plan --module 25-docker-engine
  echo "$stderr" | grep -q 'Docker: docker0 exists'
}

menu() { PATH="${PATH//$REAL_HOME\/.local\/bin:/}" run bash -c "printf '$1' | ./install.sh"; }

@test "menu: a preset goes straight to the plan, and n stops there" {
  menu '3\nn\n'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '  workshop:'
  ! echo "$output" | grep -q '━━'
}

@test "the README quick start installs Claude Code" {
  local preset
  preset="$(sed -n 's/.*bootstrap\.sh) --preset \([a-z]*\).*/\1/p' README.md)"
  plan --preset "$preset"
  echo "$output" | grep -q 'order: .*50-claude-code'
}

step2() { sed -n '/^## 2\./,/^## 3\./p' docs/tutorials/getting-started.md; }

@test "the tutorial's menu choice installs Claude Code" {
  local choice
  choice="$(step2 | sed -n 's/.*choice `\([0-9]\)`.*/\1/p')"
  menu "$choice\nn\n"
  echo "$output" | grep -q 'order: .*50-claude-code'
}

@test "the tutorial lists the permission modes, auto as the default" {
  step2 | grep -qF '`auto` (the default) / `acceptEdits` / `default` / `plan`'
}

@test "menu: Custom starts from a preset and toggles by number" {
  menu '5\ndev\n7\n\nn\n'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '\[x\] Podman'
  echo "$output" | grep -q '  podman:'
  ! echo "$output" | grep -q '━━'
}

@test "menu: a bad choice is refused" {
  menu '9\n'
  [ "$status" -ne 0 ]
}

@test "modules run in layer order: OS, packages, services, then user layers" {
  plan --preset full --podman
  local order
  order="$(echo "$output" | sed -n 's/.*  order: //p')"
  [ "$order" = "10-apt-core 20-cli-modern 25-docker-engine 26-podman 28-tailscale 30-shell-zsh 31-shell-history 32-git-config 40-mise 50-claude-code 52-workflow-tools 54-herdr 55-workshop 60-logins" ]
}

@test "every module declares a known layer" {
  local m l
  for m in modules/*.sh; do
    l="$(sed -n 's/^# LAYER=//p' "$m")"
    [[ "$l" =~ ^[1-9]$ ]] || { echo "$m: LAYER='$l'"; return 1; }
  done
}

@test "--module takes a comma-separated list" {
  stub ip 0; stub systemctl 3
  plan --module 25-docker-engine,28-tailscale
  [ "$status" -eq 0 ]
  echo "$stderr" | grep -q 'Docker: docker0 exists'
  echo "$stderr" | grep -q 'Tailscale: tailscale0 exists'
}
