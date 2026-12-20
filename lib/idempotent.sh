# shellcheck shell=bash
# Guards for idempotent installers.

command_exists() { command -v "$1" >/dev/null 2>&1; }

pkg_installed() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "ok installed"; }

# Run apt-get update once per install session, across modules. Each module
# runs in its own bash process, so a plain env var doesn't survive — we use a
# stamp file under /run (tmpfs, cleared on reboot, no cleanup needed).
APT_INDEX_STAMP="${APT_INDEX_STAMP:-/run/wsl-starter.apt-fresh}"
apt_update_once() {
  if [ -f "$APT_INDEX_STAMP" ]; then
    skip "apt index already refreshed this session"
    return 0
  fi
  log "apt-get update"
  run "DEBIAN_FRONTEND=noninteractive apt-get update -y"
  [ "$DRY_RUN" = "1" ] || : > "$APT_INDEX_STAMP"
}

apt_install() {
  local missing=()
  for p in "$@"; do pkg_installed "$p" || missing+=("$p"); done
  if [ ${#missing[@]} -eq 0 ]; then
    skip "apt: $* already installed"
    return 0
  fi
  apt_update_once
  log "apt install ${missing[*]}"
  run "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${missing[*]}"
}

# apt_add_signed_repo <name> <key-url> <deb-line>
#   Downloads a signing key into /etc/apt/keyrings/<name>.gpg and writes
#   /etc/apt/sources.list.d/<name>.list. Idempotent; invalidates the session
#   apt-update cache so the next apt_install refreshes.
apt_add_signed_repo() {
  local name="$1" key_url="$2" deb_line="$3"
  local key="/etc/apt/keyrings/${name}.gpg"
  local list="/etc/apt/sources.list.d/${name}.list"
  if [ -s "$key" ] && [ -f "$list" ]; then
    skip "apt repo '$name' already configured"
    return 0
  fi
  log "adding signed apt repo: $name"
  run "install -m 0755 -d /etc/apt/keyrings"
  run "curl -fsSL '$key_url' | gpg --dearmor -o '$key'"
  run "chmod 0644 '$key'"
  # Direct write rather than via `run` — `run` eval's its argument, so a
  # single-quote inside $deb_line would break the wrapping single-quotes.
  if [ "$DRY_RUN" = "1" ]; then
    printf "  $ printf '%%s\\n' <deb_line> > %s\n" "$list"
  else
    printf '%s\n' "$deb_line" > "$list"
    chmod 0644 "$list"
  fi
  # Force the next apt_install to re-run apt-get update so the new repo is seen.
  # Also clear under --dry-run so the preview faithfully shows the apt update.
  rm -f "$APT_INDEX_STAMP"
}

# apt_hold_unattended <name> <pkg1> [pkg2 ...]
#   Excludes packages from unattended-upgrades by writing a Package-Blacklist
#   directive to /etc/apt/apt.conf.d/51unattended-upgrades-<name>. Use for
#   long-running daemons whose postinst restarts would disrupt active work.
#   Caller must be root. The `51` prefix loads after `50unattended-upgrades`
#   so the default's blacklist doesn't overwrite ours — pick >=51 for new files.
apt_hold_unattended() {
  local name="$1"; shift
  [ "$#" -gt 0 ] || die "apt_hold_unattended: need at least one package"
  local file="/etc/apt/apt.conf.d/51unattended-upgrades-$name"
  if [ -f "$file" ]; then
    skip "unattended-upgrades hold already in $file"
    return 0
  fi
  log "Writing $file"
  if [ "$DRY_RUN" = "1" ]; then
    printf "  $ printf '%%s\\n' <Package-Blacklist directive for: %s> > %s\n" "$*" "$file"
    return 0
  fi
  # Direct brace-group write rather than write_file_once: that helper reads
  # content from stdin, and a heredoc here can't carry the for-loop body.
  {
    printf 'Unattended-Upgrade::Package-Blacklist {\n'
    for p in "$@"; do printf '    "%s";\n' "$p"; done
    printf '};\n'
  } > "$file"
  chmod 0644 "$file"
}

# write_if_drift <path> [reload-cmd]   — content read from stdin (heredoc).
#   Compare stdin to <path>; if different (or file missing), write and run the
#   optional reload-cmd. Refresh-on-drift for *our own* artefacts (sysctl
#   drop-ins, systemd units) — operator-tunable files like ~/.bashrc should use
#   write_file_once / ensure_block instead so operator edits aren't clobbered.
#   Caller must already have the privileges needed to write <path>; the helper
#   does no chown/chmod (artefacts under /etc/* are root-owned 0644 by default,
#   which is what every current caller wants). For static-artefact copies that
#   also need a mode, use copy_if_drift; write_if_drift intentionally takes no
#   mode arg because the heredoc-style call shape is for /etc/* drop-ins where
#   0644 root:root is the universal expectation.
#
#   Sets the global DRIFT_CHANGED=1 if the file was (re-)written, 0 if it was
#   already up to date. Shared with copy_if_drift — only the most recent call
#   is observable, so callers that need the status must read it before calling
#   another drift helper. Always returns 0 so callers that don't care can ignore
#   the status without tripping set -e.
write_if_drift() {
  local path="$1" reload="${2:-}"
  local content
  content="$(cat)"
  if [ -f "$path" ] && printf '%s\n' "$content" | cmp -s - "$path"; then
    skip "$path already up to date"
    # shellcheck disable=SC2034  # consumed by callers that gate post-write actions on whether we wrote
    DRIFT_CHANGED=0
    return 0
  fi
  log "Writing $path"
  if [ "$DRY_RUN" != "1" ]; then
    printf '%s\n' "$content" > "$path"
  fi
  # shellcheck disable=SC2034  # see comment above
  DRIFT_CHANGED=1
  # `if` rather than `&&` so an empty reload doesn't return 1 from the
  # function — set -e + && footgun.
  if [ -n "$reload" ]; then
    run "$reload"
  fi
}

# copy_if_drift <src> <dst> [mode] [reload-cmd]
#   Same drift semantics as write_if_drift, but the source is a file on disk
#   (not stdin) — used when shipping a binary or static artefact from
#   modules/files/. Mode applies only when we actually copy (preserves any
#   chmod the operator made on a skipped destination). reload-cmd runs only
#   when we wrote (parity with write_if_drift; current callers don't need it
#   but a future binary that requires `systemctl reload <thing>` after a
#   refresh would). Sets the shared global DRIFT_CHANGED — see write_if_drift.
copy_if_drift() {
  local src="$1" dst="$2" mode="${3:-}" reload="${4:-}"
  [ -r "$src" ] || die "copy_if_drift: source unreadable: $src"
  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    skip "$dst already up to date"
    # shellcheck disable=SC2034  # see write_if_drift
    DRIFT_CHANGED=0
    return 0
  fi
  log "Installing $dst"
  if [ "$DRY_RUN" != "1" ]; then
    if [ -n "$mode" ]; then
      install -m "$mode" "$src" "$dst"
    else
      install "$src" "$dst"
    fi
  fi
  # shellcheck disable=SC2034  # see write_if_drift
  DRIFT_CHANGED=1
  # `if` rather than `&&` so an empty reload doesn't return 1 from the
  # function — set -e + && footgun.
  if [ -n "$reload" ]; then
    run "$reload"
  fi
}

# _strip_unmanaged_ini_section <file> <section>
#   Internal helper for replace_ini_section. Removes an INI section (e.g.
#   [boot]) and its body from <file>, but only if it lives outside any
#   "# >>> wsl-starter:* >>>" fenced block. Clears pre-existing unmanaged keys
#   before ensure_block writes a managed version, preventing duplicate-key
#   warnings (e.g. WSL's /etc/wsl.conf parser).
_strip_unmanaged_ini_section() {
  local file="$1" section="$2"
  [ -f "$file" ] || return 0
  # Precondition: a literal `[section]` line outside any managed fence.
  # A plain `grep -qE "^\[section\]"` matches inside managed fences too, which
  # would trip the strip path (awk is fence-aware, so no real harm) but emit a
  # misleading "stripped unmanaged" log every idempotent re-run.
  if ! awk -v sec="[$section]" '
    /^# >>> wsl-starter:/ { in_managed=1; next }
    /^# <<< wsl-starter:/ { in_managed=0; next }
    !in_managed && $0 == sec { found=1; exit }
    END { exit !found }
  ' "$file"; then
    return 0
  fi
  [ "$DRY_RUN" = "1" ] && { printf "  (would strip unmanaged [%s] section from %s)\n" "$section" "$file"; return 0; }
  # `awk ... && mv` would mask awk failure: the `&&` exempts the LHS from set -e,
  # leaving a stale .tmp and a lying "stripped" log. Use sequential statements so
  # set -e bubbles a real awk error.
  awk -v sec="[$section]" '
    /^# >>> wsl-starter:/ { in_managed=1; print; next }
    /^# <<< wsl-starter:/ { in_managed=0; print; next }
    {
      if (!in_managed && in_strip) {
        if ($0 ~ /^\[/) { in_strip=0; print; next }
        next
      }
      if (!in_managed && $0 == sec) { in_strip=1; next }
      print
    }
  ' "$file" > "$file.tmp"
  mv "$file.tmp" "$file"
  log "stripped unmanaged [$section] from $file"
}

# ensure_block "marker" "file" "content..." — idempotent multi-line block.
ensure_block() {
  local marker="$1" file="$2" content="$3"
  if [ -f "$file" ] && grep -qF "# >>> $marker >>>" "$file" 2>/dev/null; then
    skip "block '$marker' already in $file"
    return 0
  fi
  log "adding block '$marker' to $file"
  [ "$DRY_RUN" = "1" ] && { printf "  (would append marked block to %s)\n" "$file"; return 0; }
  [ -f "$file" ] || touch "$file"
  {
    printf '\n# >>> %s >>>\n' "$marker"
    printf '%s\n' "$content"
    printf '# <<< %s <<<\n' "$marker"
  } >> "$file"
}

# replace_ini_section <marker> <file> <section> <content>
#   Strip any unmanaged copy of [section] then ensure the managed block
#   matches <content>, rewriting it on drift. The drift check is what makes
#   this safe to call on every re-run: an operator who edits a value inside
#   the managed fence (e.g. flips `default=tester` to `default=intruder` in
#   wsl.conf) gets the canonical content restored on the next install. This
#   matches the discipline of write_if_drift for whole files.
replace_ini_section() {
  local marker="$1" file="$2" section="$3" content="$4"
  _strip_unmanaged_ini_section "$file" "$section"

  # If the managed block is absent, ensure_block appends it as usual.
  if [ ! -f "$file" ] || ! grep -qF "# >>> $marker >>>" "$file" 2>/dev/null; then
    ensure_block "$marker" "$file" "$content"
    return
  fi

  # Managed block present — compare current contents against desired.
  local current
  current="$(awk -v m="$marker" '
    $0 == "# >>> " m " >>>" { in_blk=1; next }
    $0 == "# <<< " m " <<<" { in_blk=0; next }
    in_blk { print }
  ' "$file")"
  if [ "$current" = "$content" ]; then
    skip "block '$marker' already in $file"
    return 0
  fi

  log "refreshing block '$marker' in $file (content drift)"
  [ "$DRY_RUN" = "1" ] && { printf "  (would refresh marked block in %s)\n" "$file"; return 0; }

  # Strip the managed block, then append the fresh one. Keep the strip and
  # rewrite atomic so a crash mid-way doesn't leave the file blockless.
  # Use $file.tmp (NOT mktemp) so the temp inherits the caller's umask —
  # mktemp defaults to mode 600, which would land on the dest file after mv
  # and lock out non-root readers (e.g. /etc/wsl.conf, which must stay 644).
  awk -v m="$marker" '
    $0 == "# >>> " m " >>>" { in_blk=1; next }
    $0 == "# <<< " m " <<<" { in_blk=0; next }
    !in_blk { print }
  ' "$file" > "$file.tmp"
  {
    printf '\n# >>> %s >>>\n' "$marker"
    printf '%s\n' "$content"
    printf '# <<< %s <<<\n' "$marker"
  } >> "$file.tmp"
  mv "$file.tmp" "$file"
}

# write_file_once <path> [owner] [mode]   — content read from stdin (heredoc).
#   Skip if <path> already exists (preserves operator edits). Otherwise
#   mkdir -p the parent and write. With [owner] set, mkdir + write run as
#   that user via sudo, so the file and any new parent dirs are user-owned;
#   caller must be root in that case. With [mode] set (e.g. 0755), chmod the
#   newly-written file — only applied when we actually wrote, so an operator's
#   chmod on a preserved file isn't clobbered.
write_file_once() {
  local path="$1" owner="${2:-}" mode="${3:-}"
  if [ -f "$path" ]; then
    skip "Preserving existing $path"
    return 0
  fi
  log "Writing $path"
  [ "$DRY_RUN" = "1" ] && return 0
  local dir
  dir="$(dirname "$path")"
  if [ -n "$owner" ]; then
    sudo -u "$owner" mkdir -p "$dir"
    sudo -u "$owner" tee "$path" >/dev/null
  else
    mkdir -p "$dir"
    cat > "$path"
  fi
  # Trailing `[ -n "$mode" ] && chmod ...` would make the whole function return
  # 1 whenever mode is empty (the most common call shape), tripping set -e in
  # every caller. Use `if` so the function's exit status stays 0.
  if [ -n "$mode" ]; then
    chmod "$mode" "$path"
  fi
}

# ensure_block_per_shell <marker> <home> <bash_content> <zsh_content> [owner]
#   Write a marked block into ~/.bashrc (always) and ~/.zshrc (only if it
#   already exists — zsh wiring lives in 30-shell-zsh, which creates it).
#   If [owner] is given, chown the touched rc files to that user; use this
#   when root is editing rc files in another user's home.
ensure_block_per_shell() {
  local marker="$1" home="$2" bash_content="$3" zsh_content="$4" owner="${5:-}"
  ensure_block "$marker" "$home/.bashrc" "$bash_content"
  if [ -n "$owner" ] && [ "$DRY_RUN" != "1" ]; then
    chown "$owner:$owner" "$home/.bashrc"
  fi
  # `if` rather than `[ -f X ] && cmd` so the function's exit status is 0
  # when zshrc is absent (set -e in callers would otherwise trip).
  if [ -f "$home/.zshrc" ]; then
    ensure_block "$marker" "$home/.zshrc" "$zsh_content"
    if [ -n "$owner" ] && [ "$DRY_RUN" != "1" ]; then
      chown "$owner:$owner" "$home/.zshrc"
    fi
  fi
}

# _install_release <url> <sha256> <dest-dir> <path>...: fetch the tarball,
# refuse it unless its sha256 matches the pin, then copy each <path> inside it
# into <dest-dir>. Called through run/retry_run so dry-run stays total.
_install_release() {
  local url="$1" sha="$2" dest="$3" t rc=0 p
  shift 3
  t="$(mktemp -d)"
  if curl -fsSL -o "$t/pkg" "$url" && echo "$sha  $t/pkg" | sha256sum -c --quiet - && tar -xf "$t/pkg" -C "$t"; then
    mkdir -p "$dest"
    for p in "$@"; do
      rm -rf "${dest:?}/$(basename "$p")"
      cp -a "$t/$p" "$dest/" || rc=1
    done
  else
    rc=1
  fi
  rm -rf "$t"
  return "$rc"
}

# _install_binary <url> <sha256> <dest>: like _install_release for a release
# that is a bare binary rather than a tarball.
_install_binary() {
  local url="$1" sha="$2" dest="$3" t rc=0
  t="$(mktemp)"
  if curl -fsSL -o "$t" "$url" && echo "$sha  $t" | sha256sum -c --quiet -; then
    mkdir -p "$(dirname "$dest")"
    install -m 755 "$t" "$dest" || rc=1
  else
    rc=1
  fi
  rm -f "$t"
  return "$rc"
}

# _cpu: print x64 or arm64, the names a pin's _SHA256_X64 and _SHA256_ARM64 use.
_cpu() {
  case "$(uname -m)" in
    x86_64|amd64) echo x64 ;;
    aarch64|arm64) echo arm64 ;;
    *) return 1 ;;
  esac
}

_has_version() { [ -x "$1" ] && "$1" --version 2>/dev/null | grep -qF "$2"; }
