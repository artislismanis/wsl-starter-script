#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=7
# DESCRIPTION=Workshop: herdr-workshop config at a pinned commit
# NEEDS=herdr wt hunk gh fzf wl-copy jq node
# ROLLBACK=# Its own recipe strips its block from ~/.config/worktrunk/config.toml and removes its hooks.
# ROLLBACK=[ -x "$HOME/.local/share/herdr-workshop/install.sh" ] && "$HOME/.local/share/herdr-workshop/install.sh" --rollback | PATH="$HOME/.local/bin:$PATH" bash
# ROLLBACK=rm -rf "$HOME/.local/share/herdr-workshop"
# ROLLBACK="$HOME/.local/bin/claude" plugin uninstall worktrunk@my-agent-skills || true
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"
require_user

WORKSHOP_COMMIT=e8c1acb1832ce1ab3deaf2ff2dda2376eb9d70c5  # bump: git:artislismanis/herdr-workshop

BIN="$HOME/.local/bin"
WS_DIR="$HOME/.local/share/herdr-workshop"

# ---- herdr-workshop ----------------------------------------------------------
# Public repo, so no gh login needed. Detached at the pin; install.sh copies
# what it needs, so the clone changes nothing until it runs.
# Before the repo was renamed, it was cloned to herdr-workbench. Move that
# clone rather than clone again; its install.sh then moves the config over.
OLD_DIR="$HOME/.local/share/herdr-workbench"
if [ -d "$OLD_DIR/.git" ] && [ ! -e "$WS_DIR" ]; then
  run "mv '$OLD_DIR' '$WS_DIR'"
  run "git -C '$WS_DIR' remote set-url origin https://github.com/artislismanis/herdr-workshop.git"
elif [ ! -d "$WS_DIR/.git" ]; then
  retry_run 3 "git clone --quiet https://github.com/artislismanis/herdr-workshop.git '$WS_DIR'"
fi
if [ "$(git -C "$WS_DIR" rev-parse HEAD 2>/dev/null || true)" = "$WORKSHOP_COMMIT" ]; then
  skip "herdr-workshop already at ${WORKSHOP_COMMIT:0:12}"
else
  if ! git -C "$WS_DIR" cat-file -e "$WORKSHOP_COMMIT^{commit}" 2>/dev/null; then
    retry_run 3 "git -C '$WS_DIR' fetch --quiet origin"
  fi
  run "git -C '$WS_DIR' checkout --quiet --detach '$WORKSHOP_COMMIT'"
fi
if [ "$DRY_RUN" != "1" ] && [ "$(git -C "$WS_DIR" rev-parse HEAD)" != "$WORKSHOP_COMMIT" ]; then
  die "herdr-workshop is at $(git -C "$WS_DIR" rev-parse HEAD), expected $WORKSHOP_COMMIT"
fi
# Our binaries and mise's Node may not be on PATH yet in this shell; install.sh
# needs herdr, and the hunkdiff plugin's build needs node.
run "PATH='$BIN:$HOME/.local/share/mise/shims':\"\$PATH\" '$WS_DIR/install.sh'"

# ---- worktrunk's Claude plugin --------------------------------------------------
# Pinned in the my-agent-skills marketplace. Optional: the workbench works
# without Claude Code, and a failed install warns rather than dies.
CLAUDE="$BIN/claude"
if [ ! -x "$CLAUDE" ]; then
  skip "Claude Code not installed; skipping worktrunk's Claude plugin"
else
  HAVE_MARKETPLACE=0
  HAVE_PLUGIN=0
  # grep without -q so an early exit can't SIGPIPE the producer under pipefail.
  "$CLAUDE" plugin marketplace list --json 2>/dev/null | grep '"my-agent-skills"' >/dev/null && HAVE_MARKETPLACE=1
  "$CLAUDE" plugin list --json 2>/dev/null | grep '"worktrunk@my-agent-skills"' >/dev/null && HAVE_PLUGIN=1
  if [ "$HAVE_MARKETPLACE" = "1" ]; then
    skip "my-agent-skills marketplace already added"
  elif ! retry_run 3 "'$CLAUDE' plugin marketplace add artislismanis/my-agent-skills"; then
    warn "Couldn't add the my-agent-skills marketplace. Retry by hand: claude plugin marketplace add artislismanis/my-agent-skills"
  fi
  if [ "$HAVE_PLUGIN" = "1" ]; then
    skip "worktrunk Claude plugin already installed"
  elif ! run "'$CLAUDE' plugin install worktrunk@my-agent-skills"; then
    warn "Couldn't install worktrunk's Claude plugin. Retry by hand: claude plugin install worktrunk@my-agent-skills"
  fi
fi

ok "Workshop ready: herdr-workshop ${WORKSHOP_COMMIT:0:12}."
