#!/usr/bin/env bats
# Checks scenarios 14 and 22 in docs/reference/manual-test-scenarios.md.

load helpers

# The code lines of one scenario, with `\` continuations joined and comments dropped.
scenario_steps() {
  awk -v head="## Scenario $1 " '
    /^## /  { in_s = index($0, head) == 1 }
    /^```/  { in_f = !in_f; next }
    in_s && in_f
  ' "$REPO_ROOT/docs/reference/manual-test-scenarios.md" \
    | sed -e ':a' -e '/\\$/{N;s/\\\n */ /;ba' -e '}' -e 's/^ *#.*//; /^$/d'
}

# One "module variable dry-run|real" line per scenario 14 step. Fails on a step it can't read.
scenario_14_cases() {
  local step module mode
  while IFS= read -r step; do
    [[ "$step" =~ (modules/|--module\ )([0-9]{2}-[a-z0-9-]+).* ]] || return 1
    module="${BASH_REMATCH[2]}"
    mode=real
    [[ "$step" != *--dry-run* ]] || mode=dry-run
    [[ "$step" =~ (^|\ )([A-Z][A-Z0-9_]*)= ]] || return 1
    echo "$module ${BASH_REMATCH[2]} $mode"
  done < <(scenario_steps 14)
}

@test "scenario 14: each step runs a script that reads the variable it sets" {
  cases="$(scenario_14_cases)"
  [ -n "$cases" ]
  while read -r module var _; do
    grep -qE "\\\$\{${var}[:}]" "$REPO_ROOT/modules/$module.sh" \
      || { echo "$module never reads $var"; return 1; }
  done <<<"$cases"
}

# DRY_RUN=1 keeps this safe on any host, even where a step fails to reject.
@test "scenario 14: each step rejects generated bad values without a write" {
  cases="$(scenario_14_cases)"
  [ -n "$cases" ]
  cd "$REPO_ROOT"
  alphabet=' ;$()|&<>*./abcXYZ019_-'
  RANDOM=197
  while read -r module var mode; do
    as_root=()
    if grep -q '^# REQUIRES_ROOT=1' "modules/$module.sh"; then
      sudo -n true 2>/dev/null || skip "passwordless sudo not available"
      as_root=(sudo -n)
    fi
    for _ in {1..20}; do
      value='!'   # no validator accepts it
      for ((n = RANDOM % 12; n > 0; n--)); do value+="${alphabet:RANDOM % ${#alphabet}:1}"; done
      run "${as_root[@]}" env "$var=$value" NON_INTERACTIVE=1 DRY_RUN=1 bash "modules/$module.sh"
      echo "$module $var='$value' -> $status: $output"
      [ "$status" -ne 0 ]
      grep -q "^ xx .*$var" <<<"$output"
      # A step without --dry-run must print nothing but warnings ahead of the error.
      [ "$mode" = dry-run ] || [ "$(grep -vc '^ !!' <<<"$output")" -eq 1 ]
    done
  done <<<"$cases"
}

@test "scenario 22: the git steps leave the clone and origin each with their own commit" {
  unset $(git rev-parse --local-env-vars)
  export HOME="$BATS_TEST_TMPDIR" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  cd "$BATS_TEST_TMPDIR"
  git init -q -b main origin
  for msg in first second; do
    git -C origin -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$msg"
  done
  git clone -q origin clone
  cd clone

  steps="$(scenario_steps 22 | sed -n '/bootstrap\.sh/q; s/ *#.*//; /^cd /d; p' | sed 's/ *&& */\n/g')"
  [ -n "$steps" ]
  while IFS= read -r step; do
    [[ "$step" =~ ^git\ (-c\ [^\ ]+\ )*(commit|reset)\  ]] || { echo "won't run: $step"; return 1; }
    bash -c "$step"
  done <<<"$steps"

  run git pull --ff-only origin main
  [ "$status" -ne 0 ]
}
