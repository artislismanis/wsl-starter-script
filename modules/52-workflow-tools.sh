#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=7
# DESCRIPTION=Workflow tools: worktrunk, hunk and git-spice as pinned release binaries
# PROVIDES=wt hunk git-spice
# ROLLBACK=rm -f "$HOME/.local/bin/wt" "$HOME/.local/bin/git-wt" "$HOME/.local/bin/hunk" "$HOME/.local/bin/git-spice"
# ROLLBACK=rm -rf "$HOME/.local/share/hunkdiff-linux-x64"
# ROLLBACK=# Older installs: gh-stack and its agent skill.
# ROLLBACK=gh extension remove stack 2>/dev/null || true
# ROLLBACK=rm -rf "$HOME/.claude/skills/gh-stack"
# ROLLBACK=# wsl-starter:worktrunk and wsl-starter:git-spice rc blocks: covered by the cross-cutting rc-block strip.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"
require_user

# Plain binaries in ~/.local/bin rather than mise tools: herdr, its popups and
# git hooks don't always start from a shell that ran `mise activate`.
# .github/bump-pins.sh moves each pin to upstream's latest and recomputes its
# sha256; reviewing the upstream diff and merging that PR is the approval.
WT_VERSION=0.85.1  # bump: github:max-sixty/worktrunk worktrunk-x86_64-unknown-linux-musl.tar.xz
WT_SHA256=abda9cc2e5f1193d3634def3c4da0bddcfe00c5c223bd79824f3b4122c9b8122
HUNK_VERSION=0.26.0  # bump: github:modem-dev/hunk hunkdiff-linux-x64.tar.gz
HUNK_SHA256=3ed9ab4b5ad7fa6f29a0d49256b6026968ed54fb756e224ed7dc392ce1ac52c0
GIT_SPICE_VERSION=0.33.0  # bump: github:abhinav/git-spice git-spice.Linux-x86_64.tar.gz
GIT_SPICE_SHA256=5d659cccfbbe0d17964a809dfc66d6e284926c38c332df587f0663d5d7419cbe

BIN="$HOME/.local/bin"
SHARE="$HOME/.local/share"

if _has_version "$BIN/wt" "$WT_VERSION"; then
  skip "worktrunk $WT_VERSION already installed"
else
  log "Installing worktrunk $WT_VERSION"
  retry_run 3 "_install_release https://github.com/max-sixty/worktrunk/releases/download/v$WT_VERSION/worktrunk-x86_64-unknown-linux-musl.tar.xz $WT_SHA256 '$BIN' worktrunk-x86_64-unknown-linux-musl/wt worktrunk-x86_64-unknown-linux-musl/git-wt"
fi

# hunk keeps its bundled skills next to the binary, so the whole directory
# goes under ~/.local/share and ~/.local/bin gets a symlink.
if _has_version "$BIN/hunk" "$HUNK_VERSION"; then
  skip "hunk $HUNK_VERSION already installed"
else
  log "Installing hunk $HUNK_VERSION"
  retry_run 3 "_install_release https://github.com/modem-dev/hunk/releases/download/v$HUNK_VERSION/hunkdiff-linux-x64.tar.gz $HUNK_SHA256 '$SHARE' hunkdiff-linux-x64"
  run "ln -sfn '$SHARE/hunkdiff-linux-x64/hunk' '$BIN/hunk'"
fi

if _has_version "$BIN/git-spice" "$GIT_SPICE_VERSION"; then
  skip "git-spice $GIT_SPICE_VERSION already installed"
else
  log "Installing git-spice $GIT_SPICE_VERSION"
  retry_run 3 "_install_release https://github.com/abhinav/git-spice/releases/download/v$GIT_SPICE_VERSION/git-spice.Linux-x86_64.tar.gz $GIT_SPICE_SHA256 '$BIN' git-spice"
fi

# Shell integration lets `wt switch` cd. Our own block rather than
# `wt config shell install`, which writes outside the wsl-starter fences.
ensure_block_per_shell "wsl-starter:worktrunk" "$HOME" \
  'command -v wt >/dev/null 2>&1 && eval "$(wt config shell init bash)"' \
  'command -v wt >/dev/null 2>&1 && eval "$(wt config shell init zsh)"'

# Upstream names the binary git-spice and recommends aliasing gs to it.
ensure_block_per_shell "wsl-starter:git-spice" "$HOME" 'alias gs=git-spice' 'alias gs=git-spice'

ok "Workflow tools ready: wt $WT_VERSION, hunk $HUNK_VERSION, git-spice $GIT_SPICE_VERSION."
