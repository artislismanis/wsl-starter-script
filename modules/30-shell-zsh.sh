#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=5
# DESCRIPTION=oh-my-zsh + plugins (autosuggestions, syntax-highlighting); needs zsh from 20-cli-modern
# NEEDS=zsh
# ROLLBACK=sudo chsh -s /bin/bash "$USER"
# ROLLBACK=rm -rf "$HOME/.oh-my-zsh"
# ROLLBACK=# ~/.zshrc has ZSH_THEME / plugins=() lines edited in place (outside any wsl-starter:* fence).
# ROLLBACK=#   For a fresh setup remove ~/.zshrc and ~/.oh-my-zsh, then re-run --dev (and --workflow for wt).
# ROLLBACK=#   This loses your own edits, so read docs/how-to/rollback.md first.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"
require_user

command_exists zsh || die "zsh not on PATH — run 20-cli-modern (root) first."

# These get interpolated into sed patterns below; reject anything that could
# break the substitution (sed metachars `/`, `&`, `\`, or shell-metachars).
# Plugin / theme names from oh-my-zsh and the wider zsh ecosystem are always
# alnum + dash + underscore; spaces separate plugin names in the list. Regex
# kept in a variable (not inline) so the literal space inside the character
# class doesn't need a backslash to keep bash from splitting the unquoted
# regex on whitespace — same shape as the _user_re / _ver_re patterns used
# in 00-wsl-base.sh and 40-mise.sh.
_safe_re='^[A-Za-z0-9 _-]*$'
_check_safe() {
  local name="$1" value="$2"
  [[ "$value" =~ $_safe_re ]] \
    || die "$name contains unsafe characters (allowed: alnum, _, -, space). Got: $value"
}
[ -n "${ZSH_PLUGINS+set}" ] && _check_safe ZSH_PLUGINS "$ZSH_PLUGINS"
[ -n "${ZSH_THEME+set}" ]   && _check_safe ZSH_THEME   "$ZSH_THEME"

# oh-my-zsh has no releases or tags. A full commit is the pin, so there is no sha256.
# The git settings match its own installer, so `omz update` works.
# docs/explanation/design.md#no-hidden-remote-chains
OMZ_COMMIT=00c141115932577ef6b619e18e9238bf3ffdb283  # bump: git:ohmyzsh/ohmyzsh

_omz_clone() {
  local dir="$1" commit="$2"
  if git init --quiet "$dir" \
    && git -C "$dir" config core.eol lf \
    && git -C "$dir" config core.autocrlf false \
    && git -C "$dir" config fsck.zeroPaddedFilemode ignore \
    && git -C "$dir" config fetch.fsck.zeroPaddedFilemode ignore \
    && git -C "$dir" config receive.fsck.zeroPaddedFilemode ignore \
    && git -C "$dir" config oh-my-zsh.remote origin \
    && git -C "$dir" config oh-my-zsh.branch master \
    && git -C "$dir" remote add origin https://github.com/ohmyzsh/ohmyzsh.git \
    && git -C "$dir" fetch --quiet --depth=1 origin "$commit" \
    && git -C "$dir" checkout --quiet -b master FETCH_HEAD \
    && [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ]; then
    return 0
  fi
  rm -rf "$dir"
  return 1
}

ZSH_DIR="${ZSH:-$HOME/.oh-my-zsh}"
if [ -d "$ZSH_DIR" ]; then
  skip "oh-my-zsh already installed at $ZSH_DIR"
else
  log "Installing oh-my-zsh ${OMZ_COMMIT:0:12}"
  retry_run 3 "_omz_clone '$ZSH_DIR' $OMZ_COMMIT"
  omz_rc="${ZSH_DIR/#"$HOME"\//\$HOME/}"
  run "[ -f '$HOME/.zshrc' ] || sed 's|^export ZSH=.*\$|export ZSH=\"$omz_rc\"|' '$ZSH_DIR/templates/zshrc.zsh-template' > '$HOME/.zshrc'"
fi

ZSH_CUSTOM="${ZSH_CUSTOM:-$ZSH_DIR/custom}"

# ZSH_PLUGINS: space-separated list. If unset, we additively append the two
# third-party plugins we clone (preserving whatever omz put in plugins=(...)).
# If set in the env, we replace the full plugins=() line — caller is in charge.
# ZSH_THEME: if set, replaces the ZSH_THEME="..." line omz wrote. If unset,
# we offer essembeh (default yes) over omz's robbyrussell.
PLUGINS_OVERRIDE=0
# Treat an empty value the same as unset — otherwise the override branch would
# rewrite the .zshrc plugins line to `plugins=()`, silently zeroing the
# operator's plugins. If the operator really wants no plugins, that's a
# deliberate choice they should make by editing .zshrc directly.
if [ -n "${ZSH_PLUGINS+set}" ] && [ -n "${ZSH_PLUGINS}" ]; then
  PLUGINS_OVERRIDE=1
else
  ZSH_PLUGINS="git zsh-autosuggestions zsh-syntax-highlighting"
fi

declare -A PLUGIN_REPOS=(
  [zsh-autosuggestions]="https://github.com/zsh-users/zsh-autosuggestions"
  [zsh-syntax-highlighting]="https://github.com/zsh-users/zsh-syntax-highlighting.git"
)
for name in $ZSH_PLUGINS; do
  url="${PLUGIN_REPOS[$name]:-}"
  [ -z "$url" ] && continue   # bundled plugin, nothing to clone
  dest="$ZSH_CUSTOM/plugins/$name"
  if [ -d "$dest" ]; then
    skip "plugin $name present"
  else
    log "Cloning $name"
    # git has no built-in retry, so loop; IPv6/AAAA resolution to some hosts
    # (e.g. github.com) can fail consistently in WSL, hence --ipv4.
    clone_ok=0
    for attempt in 1 2 3; do
      if run "git clone --depth 1 --ipv4 '$url' '$dest'"; then clone_ok=1; break; fi
      warn "clone of $name failed (attempt $attempt/3)"
      sleep 2
    done
    [ "$clone_ok" = 1 ] || die "Failed to clone $name after 3 attempts"
  fi
done

ZSHRC="$HOME/.zshrc"
# ZSH_PLUGINS / ZSH_THEME are validated above (alnum + _ - space) so the sed
# substitutions below don't need delimiter-escaping. The `grep -qF` precondition
# checks are substring matches; the closing `)` / `"` make accidental false
# positives effectively impossible in a well-formed .zshrc.
if [ -f "$ZSHRC" ]; then
  if [ "$PLUGINS_OVERRIDE" = "1" ]; then
    if grep -qF "plugins=($ZSH_PLUGINS)" "$ZSHRC"; then
      skip "plugins=($ZSH_PLUGINS) already set in ~/.zshrc"
    else
      log "Setting plugins=($ZSH_PLUGINS) in ~/.zshrc"
      run "sed -i 's|^plugins=(.*)|plugins=($ZSH_PLUGINS)|' '$ZSHRC'"
    fi
  else
    # Append each missing plugin individually — checking per-plugin handles
    # the case where the operator interleaved a custom plugin between ours.
    plugins_line="$(grep -m1 '^plugins=(' "$ZSHRC" || true)"
    to_add=()
    for p in zsh-autosuggestions zsh-syntax-highlighting; do
      [[ "$plugins_line" == *"$p"* ]] || to_add+=("$p")
    done
    if [ ${#to_add[@]} -gt 0 ]; then
      log "Adding ${to_add[*]} to plugins=() in ~/.zshrc"
      run "sed -i 's|^plugins=(\\(.*\\))|plugins=(\\1 ${to_add[*]})|' '$ZSHRC'"
    else
      skip "zsh-autosuggestions + zsh-syntax-highlighting already in plugins=()"
    fi
  fi
  # Offered only over omz's stock theme, so a re-run never undoes a theme
  # picked since.
  if [ -z "${ZSH_THEME:-}" ] && grep -qx 'ZSH_THEME="robbyrussell"' "$ZSHRC" \
     && confirm "Use the essembeh zsh theme instead of robbyrussell?" y; then
    ZSH_THEME=essembeh
  fi
  if [ -n "${ZSH_THEME:-}" ]; then
    if grep -qF "ZSH_THEME=\"$ZSH_THEME\"" "$ZSHRC"; then
      skip "ZSH_THEME=\"$ZSH_THEME\" already set in ~/.zshrc"
    else
      log "Setting ZSH_THEME=\"$ZSH_THEME\" in ~/.zshrc"
      run "sed -i 's|^ZSH_THEME=.*|ZSH_THEME=\"$ZSH_THEME\"|' '$ZSHRC'"
    fi
  fi
fi

# 20-cli-modern normally set this already, as root; this is the fallback.
zsh_path="$(command -v zsh)"
current_shell="$(getent passwd "$USER" | cut -d: -f7)"
if [ "$current_shell" = "$zsh_path" ]; then
  skip "zsh is already the login shell for $USER"
elif case "${ZSH_DEFAULT_SHELL:-unset}" in
       0|no|false) false ;;
       1|yes|true) true ;;
       *)          confirm "Make zsh the default shell?" y ;;
     esac; then
  if [ "$NON_INTERACTIVE" = "1" ] && ! sudo -n true >/dev/null 2>&1; then
    # Under --non-interactive sudo can't prompt, so a chsh that needs auth
    # would die with "no tty present". Detect and skip cleanly. Interactive
    # runs fall through to plain `sudo chsh` which can prompt as normal.
    warn "chsh needs sudo auth but there's no cached credential under --non-interactive — skipping. Run 'sudo chsh -s $zsh_path $USER' yourself."
  else
    run "sudo chsh -s '$zsh_path' '$USER'"
  fi
fi

ok "zsh configured. Open a new shell to try it."
