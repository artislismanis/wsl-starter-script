#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=7
# DESCRIPTION=Workflow tools: worktrunk + hunk as pinned release binaries, gh-stack + its agent skill
# NEEDS=gh
# PROVIDES=wt hunk
# ROLLBACK=rm -f "$HOME/.local/bin/wt" "$HOME/.local/bin/git-wt" "$HOME/.local/bin/hunk"
# ROLLBACK=rm -rf "$HOME/.local/share/hunkdiff-linux-x64"
# ROLLBACK=gh extension remove stack 2>/dev/null || true
# ROLLBACK=rm -rf "$HOME/.claude/skills/gh-stack"
# ROLLBACK=# wsl-starter:worktrunk rc block: covered by the cross-cutting rc-block strip.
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
GH_STACK_VERSION=0.3.0  # bump: github:github/gh-stack linux-amd64
GH_STACK_SHA256=957e822cfa7e435cd84a297cd96c419b58e51e3ac58be249762c24bd9e45099b
GH_STACK_SKILL_SHA256=4a1ca47c2cc03d14ae146696203f07a10048c9e94ea0296806b35bd218b2c1b0  # bump: source:github/gh-stack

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

# ---- gh-stack ----------------------------------------------------------------
# GitHub's native stacked PRs. A gh extension rather than a binary in
# ~/.local/bin, since it runs as `gh stack`; the sha256 is checked after gh
# installs it. Its agent skill comes from the same tag's source archive, not
# `gh skill install`, which needs a login that a fresh box doesn't have.
GH_STACK_BIN="${XDG_DATA_HOME:-$HOME/.local/share}/gh/extensions/gh-stack/gh-stack"
if ! command_exists gh; then
  warn "gh not installed (it comes with --dev); skipping gh-stack."
else
  if echo "$GH_STACK_SHA256  $GH_STACK_BIN" | sha256sum -c --quiet - >/dev/null 2>&1; then
    skip "gh-stack $GH_STACK_VERSION already installed"
  else
    log "Installing gh-stack $GH_STACK_VERSION"
    run "gh extension remove stack >/dev/null 2>&1 || true"
    retry_run 3 "gh extension install github/gh-stack --pin v$GH_STACK_VERSION"
    if [ "$DRY_RUN" != "1" ] && ! echo "$GH_STACK_SHA256  $GH_STACK_BIN" | sha256sum -c --quiet - >/dev/null 2>&1; then
      gh extension remove stack >/dev/null 2>&1 || true
      die "gh-stack $GH_STACK_VERSION doesn't match its pinned sha256; removed it."
    fi
  fi
  GH_STACK_SKILL="$HOME/.claude/skills/gh-stack"
  if grep -qx "$GH_STACK_VERSION" "$GH_STACK_SKILL/.wsl-starter-pin" 2>/dev/null; then
    skip "gh-stack skill $GH_STACK_VERSION already installed"
  else
    log "Installing gh-stack skill $GH_STACK_VERSION"
    retry_run 3 "_install_release https://github.com/github/gh-stack/archive/refs/tags/v$GH_STACK_VERSION.tar.gz $GH_STACK_SKILL_SHA256 '$HOME/.claude/skills' gh-stack-$GH_STACK_VERSION/skills/gh-stack"
    run "echo '$GH_STACK_VERSION' >'$GH_STACK_SKILL/.wsl-starter-pin'"
  fi
fi

# Shell integration lets `wt switch` cd. Our own block rather than
# `wt config shell install`, which writes outside the wsl-starter fences.
ensure_block_per_shell "wsl-starter:worktrunk" "$HOME" \
  'command -v wt >/dev/null 2>&1 && eval "$(wt config shell init bash)"' \
  'command -v wt >/dev/null 2>&1 && eval "$(wt config shell init zsh)"'

ok "Workflow tools ready: wt $WT_VERSION, hunk $HUNK_VERSION, gh-stack $GH_STACK_VERSION."
