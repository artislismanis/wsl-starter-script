#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=5
# DESCRIPTION=atuin (shell history) + zoxide (smart cd), wired into bash and zsh
# ROLLBACK=rm -rf "$HOME/.atuin" "$HOME/.local/share/atuin" "$HOME/.bash-preexec.sh" "$HOME/.local/share/zoxide"
# ROLLBACK=# The binaries (older installs: ~/.atuin too):
# ROLLBACK=rm -f "$HOME/.local/bin/atuin" "$HOME/.local/bin/zoxide"
# ROLLBACK=# Marker-specific rc-block strip (so single-module --rollback is complete; the
# ROLLBACK=#   cross-cutting tail at the end of the all-modules form covers it too).
# ROLLBACK=sed -i '/# >>> wsl-starter:atuin-zoxide >>>/,/# <<< wsl-starter:atuin-zoxide <<</d' "$HOME/.bashrc" "$HOME/.zshrc" 2>/dev/null || true
# ROLLBACK=sed -i '/# >>> wsl-starter:fzf >>>/,/# <<< wsl-starter:fzf <<</d' "$HOME/.bashrc" "$HOME/.zshrc" 2>/dev/null || true
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"
require_user

# Each tool is a pinned release, checked against its sha256 before it lands.
# The musl builds are static, so they run on Ubuntu releases older than 24.04.
# docs/explanation/design.md#no-hidden-remote-chains
ATUIN_VERSION=18.29.0  # bump: github:atuinsh/atuin atuin-{cpu}-unknown-linux-musl.tar.gz
ATUIN_SHA256_X64=69b19c4b4eed11dcea413d1b43364cb0b31b649b9fc82ebd16d55b1f7e03eb74
ATUIN_SHA256_ARM64=1bd68ef35b39188d004664b5a66227f7fe2c73b599fdf5b4dfca0589fccd7b3c
ZOXIDE_VERSION=0.11.0  # bump: github:ajeetdsouza/zoxide zoxide-{ver}-{cpu}-unknown-linux-musl.tar.gz
ZOXIDE_SHA256_X64=566b8401ac2bf1bb8e3c7f823fc7061624b86ad330862ba99bcebd478dce19b0
ZOXIDE_SHA256_ARM64=e45793bd38b9ef8aedfda080180a8e34a34ff09a66b0c01f4c610d7ef0ee1bf5
BASH_PREEXEC_VERSION=0.7.0  # bump: raw:rcaloras/bash-preexec bash-preexec.sh
BASH_PREEXEC_SHA256=33de4e70ee84981d46e7d8a0e3105f1dd9affc9c4178594446cd96e7ef3b2752

ARCH="$(_cpu)" || die "Unsupported CPU: $(uname -m)"
case "$ARCH" in
  x64) CPU=x86_64 ATUIN_SHA256=$ATUIN_SHA256_X64 ZOXIDE_SHA256=$ZOXIDE_SHA256_X64 ;;
  *)   CPU=aarch64 ATUIN_SHA256=$ATUIN_SHA256_ARM64 ZOXIDE_SHA256=$ZOXIDE_SHA256_ARM64 ;;
esac
BIN="$HOME/.local/bin"

# ---- atuin ------------------------------------------------------------------
# Not setup.atuin.sh: it runs `atuin setup`, which adds its own rc hooks and
# turns on the daemon and agent capture. PATH wiring is the rc-file block below.
if ! command_exists atuin; then
  log "Installing atuin $ATUIN_VERSION"
  retry_run 3 "_install_release https://github.com/atuinsh/atuin/releases/download/v$ATUIN_VERSION/atuin-$CPU-unknown-linux-musl.tar.gz $ATUIN_SHA256 '$BIN' atuin-$CPU-unknown-linux-musl/atuin"
else
  skip "atuin already installed"
fi

# ---- zoxide -----------------------------------------------------------------
# Only the binary: the archive's man pages would need a rollback line each.
if ! command_exists zoxide; then
  log "Installing zoxide $ZOXIDE_VERSION"
  retry_run 3 "_install_release https://github.com/ajeetdsouza/zoxide/releases/download/v$ZOXIDE_VERSION/zoxide-$ZOXIDE_VERSION-$CPU-unknown-linux-musl.tar.gz $ZOXIDE_SHA256 '$BIN' zoxide"
else
  skip "zoxide already installed"
fi

# Empty FZF_CTRL_R_COMMAND stops fzf binding Ctrl-R, which atuin owns.
ensure_block_per_shell "wsl-starter:fzf" "$HOME" \
  'command -v atuin >/dev/null 2>&1 && FZF_CTRL_R_COMMAND=
command -v fzf >/dev/null 2>&1 && eval "$(fzf --bash)"' \
  'command -v atuin >/dev/null 2>&1 && FZF_CTRL_R_COMMAND=
command -v fzf >/dev/null 2>&1 && eval "$(fzf --zsh)"'

# bash needs bash-preexec to give atuin a hook into command history; zsh has
# preexec built in. So the bash and zsh blocks below intentionally diverge.
BASH_PX="$HOME/.bash-preexec.sh"
# One-time download by design: an existing file keeps its operator edits. To
# force a refresh, delete ~/.bash-preexec.sh and re-run the module.
if [ ! -f "$BASH_PX" ]; then
  log "Installing bash-preexec $BASH_PREEXEC_VERSION"
  retry_run 3 "_install_binary https://raw.githubusercontent.com/rcaloras/bash-preexec/$BASH_PREEXEC_VERSION/bash-preexec.sh $BASH_PREEXEC_SHA256 '$BASH_PX'"
fi

ensure_block_per_shell "wsl-starter:atuin-zoxide" "$HOME" \
  'export PATH="$HOME/.atuin/bin:$HOME/.local/bin:$PATH"
[ -f "$HOME/.bash-preexec.sh" ] && source "$HOME/.bash-preexec.sh"
command -v atuin  >/dev/null 2>&1 && eval "$(atuin init bash)"
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"' \
  'export PATH="$HOME/.atuin/bin:$HOME/.local/bin:$PATH"
command -v atuin  >/dev/null 2>&1 && eval "$(atuin init zsh)"
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init zsh)"'

ok "atuin + zoxide wired into bash and zsh."
