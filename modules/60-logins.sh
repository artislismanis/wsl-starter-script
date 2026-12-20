#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=8
# DESCRIPTION=Logins for the installed tools (gh, git identity, claude, atuin, az, databricks, tailscale) and what's left to set up; re-runnable
# ROLLBACK=git config --global --unset user.name || true
# ROLLBACK=git config --global --unset user.email || true
# ROLLBACK=# Logins live in each tool's own store; log out with: gh auth logout, claude auth logout, atuin logout, az logout, databricks auth logout (or edit ~/.databrickscfg), sudo tailscale logout.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"
require_user

# Plain bash: maybe no `mise activate`, so find each tool on PATH, then in its
# fixed install dir or mise.
# Right after the handoff ~/.local/bin isn't on PATH yet, so gh and claude
# miss the workbench's xdg-open, which sends their login links to Windows.
export PATH="$HOME/.local/bin:$PATH"
MISE="$(command -v mise || echo "$HOME/.local/bin/mise")"
_bin() {
  command -v "$1" 2>/dev/null && return 0
  [ -x "$2" ] && { echo "$2"; return 0; }
  [ -x "$MISE" ] && "$MISE" which "$1" 2>/dev/null && return 0
  return 0
}

TODO=()

# _login <name> <bin> <done-check> <login-cmd> [default y|n]
# Skips when <bin> is empty (not installed) or <done-check> passes. Under
# --non-interactive it only reports, so nothing ever waits on a browser.
_login() {
  local name="$1" bin="$2" check="$3" cmd="$4" default="${5:-y}"
  [ -n "$bin" ] || return 0
  if eval "$check" >/dev/null 2>&1; then
    skip "$name: logged in"
    return 0
  fi
  if [ "$NON_INTERACTIVE" != "1" ] && confirm "Log in to $name now?" "$default"; then
    run "$cmd" && return 0
    warn "$name login didn't finish."
  fi
  TODO+=("$name: ${cmd//\'$bin\'/$(basename "$bin")}")
}

GH="$(_bin gh /usr/bin/gh)"
_login GitHub "$GH" "'$GH' auth status" "'$GH' auth login"

# ---- git identity -------------------------------------------------------------
# Defaults to the GitHub profile with GitHub's no-reply address, which keeps the
# real address out of commits. Non-interactive writes only what WSL_GIT_* say.
if [ -n "$(git config --global user.name || true)" ] && [ -n "$(git config --global user.email || true)" ]; then
  skip "git identity: $(git config --global user.name) <$(git config --global user.email)>"
else
  def_name="${WSL_GIT_NAME:-}"
  def_email="${WSL_GIT_EMAIL:-}"
  if [ "$NON_INTERACTIVE" != "1" ] && [ -n "$GH" ] && "$GH" auth status >/dev/null 2>&1; then
    IFS=$'\t' read -r gh_id gh_login gh_name < <("$GH" api user -q '[.id, .login, .name // .login] | @tsv' || true)
    : "${def_name:=${gh_name:-}}"
    [ -n "${gh_id:-}" ] && : "${def_email:=$gh_id+$gh_login@users.noreply.github.com}"
  fi
  git_name="$(ask "Git name" "$def_name")"
  git_email="$(ask "Git email" "$def_email")"
  if [ -n "$git_name" ] && [ -n "$git_email" ]; then
    run "git config --global user.name $(printf '%q' "$git_name")"
    run "git config --global user.email $(printf '%q' "$git_email")"
  else
    TODO+=("git identity: git config --global user.name 'Your Name' && git config --global user.email you@example.com")
  fi
fi

CLAUDE="$(_bin claude "$HOME/.local/bin/claude")"
_login Claude "$CLAUDE" "'$CLAUDE' auth status | grep '\"loggedIn\": true'" "'$CLAUDE' auth login"
if [ -n "$CLAUDE" ] && [ -d "$HOME/.claude/plugins" ] && [ ! -d "$HOME/.claude/rules/my-claude" ] \
   && "$CLAUDE" plugin list --json 2>/dev/null | grep '"my-claude@my-agent-skills"' >/dev/null; then
  TODO+=("my-claude rules: /my-claude:set-up in a Claude session")
fi
if [ -n "$CLAUDE" ]; then
  SAY_LESS="$("$CLAUDE" plugin list --json 2>/dev/null | jq -r '.[] | select(.id == "say-less@my-agent-skills") | .installPath' 2>/dev/null || true)"
  if [ -n "$SAY_LESS" ] && ! PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH" sh "$SAY_LESS/hooks/setup.sh" --check >/dev/null 2>&1; then
    TODO+=("say-less hooks: /say-less:set-up in a Claude session")
  fi
fi

# Optional: only syncs shell history between machines.
ATUIN="$(_bin atuin "$HOME/.atuin/bin/atuin")"
_login "atuin sync (optional)" "$ATUIN" "'$ATUIN' status" "'$ATUIN' login" n

# Device code: works without a browser on this side (interop may be off).
AZ="$(_bin az "")"
_login Azure "$AZ" "'$AZ' account show" "'$AZ' login --use-device-code"

DATABRICKS="$(_bin databricks "")"
_login Databricks "$DATABRICKS" "[ -s '$HOME/.databrickscfg' ]" "'$DATABRICKS' auth login"

# --ssh lets tailnet devices (e.g. a phone) SSH in without running sshd.
TAILSCALE="$(_bin tailscale /usr/bin/tailscale)"
if [ -n "$TAILSCALE" ] && ! is_systemd; then
  # Installed before the first reopen: tailscaled isn't running until then.
  TODO+=("Tailscale (after the reopen): sudo tailscale up --ssh")
else
  _login Tailscale "$TAILSCALE" "'$TAILSCALE' status" "sudo '$TAILSCALE' up --ssh"
fi

# ---- herdr-workshop --------------------------------------------------------
# Not logins, but the last setup steps, so they're listed with them.
WB_BIN="$HOME/.config/herdr/bin"
if [ -x "$WB_BIN/win-bridge" ] && ! "$WB_BIN/win-bridge" status >/dev/null 2>&1; then
  TODO+=("Windows links, toasts and keeping WSL running: win-bridge setup, then paste what it prints into PowerShell")
fi
# Same lookup as workshop itself, which ignores XDG_CONFIG_HOME.
if [ -x "$HOME/.local/bin/workshop" ] && [ ! -f "${WORKSHOP_CONFIG:-$HOME/.config/workshop/config.toml}" ]; then
  TODO+=("workshop: /workshop-config in a Claude session, then workshop doctor")
fi

if [ ${#TODO[@]} -eq 0 ]; then
  ok "Everything installed is set up."
else
  ok "Logins checked. Still to do (re-run ./install.sh --logins to see what's left):"
  for t in "${TODO[@]}"; do echo "    $t"; done
fi
# Isolation leaves Windows drives unmounted; say how to bring in one folder.
if [ ! -d /mnt/c/Windows ]; then
  log "Need a Windows folder in WSL? See $REPO_ROOT/docs/how-to/windows-folders.md (mount one folder, not the drive)."
fi
