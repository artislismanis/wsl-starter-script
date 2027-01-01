#!/usr/bin/env bash
# REQUIRES_ROOT=0
# LAYER=6
# DESCRIPTION=mise (unified version manager) + optional runtimes + uv + CLI/cloud tools
# PROVIDES=mise node
# ROLLBACK=# Per runtime first (clean removal of toolchains): mise uninstall <node|python|ruby|java|go|deno|bun>
# ROLLBACK=# Per tool: mise uninstall <uv|lazygit|yq|pre-commit|glow|pipx:magic-wormhole|terraform|databricks-cli|azure|poetry> (older installs also zellij, fzf, github:abhinav/git-spice)
# ROLLBACK=# azure-devops az extension (leave the rest of ~/.azure: it holds az login state):
# ROLLBACK=rm -rf "$HOME/.azure/cliextensions/azure-devops"
# ROLLBACK=# Older installs: git-spice's gs alias block.
# ROLLBACK=sed -i '/# >>> wsl-starter:git-spice >>>/,/# <<< wsl-starter:git-spice <<</d' "$HOME/.bashrc" "$HOME/.zshrc" 2>/dev/null || true
# ROLLBACK=sed -i '/# >>> wsl-starter:pip >>>/,/# <<< wsl-starter:pip <<</d' "$HOME/.config/pip/pip.conf" 2>/dev/null || true
# ROLLBACK=rm -rf "$HOME/.local/bin/mise" "$HOME/.local/share/mise" "$HOME/.config/mise"
# ROLLBACK=# uv from Astral's installer (installs before uv moved to mise): we passed
# ROLLBACK=#   UV_NO_MODIFY_PATH=1 so all rc wiring stays inside our wsl-starter:mise block.
# ROLLBACK=rm -rf "$HOME/.local/bin/uv" "$HOME/.local/bin/uvx" "$HOME/.local/share/uv" "$HOME/.local/bin/env"
# ROLLBACK=# Marker-specific rc-block strip (so single-module --rollback is complete; the
# ROLLBACK=#   cross-cutting tail at the end of the all-modules form covers it too).
# ROLLBACK=sed -i '/# >>> wsl-starter:mise >>>/,/# <<< wsl-starter:mise <<</d' "$HOME/.bashrc" "$HOME/.zshrc" 2>/dev/null || true
# ROLLBACK=sed -i '/# >>> wsl-starter:mise-shims >>>/,/# <<< wsl-starter:mise-shims <<</d' "$HOME/.zshenv" "$HOME/.profile" 2>/dev/null || true
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"
require_user

# Validate MISE_<NAME>_VERSION env values up front — they get interpolated
# into `mise use -g node@<value>` shell strings, so a value containing
# whitespace or shell metachars would split or inject. Allow alnum, dot,
# dash, underscore, plus. Runs before the mise install so bad env vars fail
# fast without first downloading a runtime manager that's about to be unused.
_ver_re='^[A-Za-z0-9._+-]+$'
while IFS= read -r v; do
  if [ -n "${!v}" ] && ! [[ "${!v}" =~ $_ver_re ]]; then
    die "$v='${!v}' contains unsafe characters (allowed: alnum, dot, dash, underscore, plus)."
  fi
done < <(compgen -v | grep -E '^MISE_[A-Z_]+_VERSION$' || true)

# Every default below is an exact, reviewed version. .github/workflows/bump-pins.yml
# opens a PR when upstream moves; a trailing `# bump: <spec>` makes it follow
# `mise latest <spec>` (e.g. stay on python 3.12) instead of the tool's latest.

# Tools: MISE_TOOLS (comma-separated) overrides the prompts further down.
# Parsed here so a typo fails fast, same as the version checks above.
declare -A TOOL_SPECS=(
  [lazygit]="lazygit@${MISE_LAZYGIT_VERSION:-0.69.0}"
  [yq]="yq@${MISE_YQ_VERSION:-4.55.1}"
  [pre-commit]="pre-commit@${MISE_PRE_COMMIT_VERSION:-4.7.0}"
  [glow]="glow@${MISE_GLOW_VERSION:-3.1.1}"
  # Sends files between machines with a one-time code. pipx backend, so via uvx.
  [magic-wormhole]="pipx:magic-wormhole@${MISE_MAGIC_WORMHOLE_VERSION:-0.25.0}"
  [terraform]="terraform@${MISE_TERRAFORM_VERSION:-1.14.3}"  # bump: terraform@1.14.3 (held: matches the data infra CI)
  [databricks]="databricks-cli@${MISE_DATABRICKS_VERSION:-1.26.0}"  # bump: databricks-cli@1.26.0 (held: move with CI)
  # mise's registry already passes uv `--with pip` (for `az extension add`) and
  # `--prerelease allow`; uvx_args repeating --prerelease makes uv refuse to run.
  [azure-cli]="azure@${MISE_AZURE_CLI_VERSION:-2.94.1}"
  [poetry]="poetry@${MISE_POETRY_VERSION:-2.5.4}"
)
tools=()
if [ -n "${MISE_TOOLS:-}" ]; then
  IFS=',' read -r -a tools <<<"$MISE_TOOLS"
  unknown=()
  for t in "${tools[@]}"; do
    if [ -n "$t" ] && [ -z "${TOOL_SPECS[$t]:-}" ]; then unknown+=("$t"); fi
  done
  [ ${#unknown[@]} -gt 0 ] && die "MISE_TOOLS contains unknown tool(s): ${unknown[*]}. Valid: ${!TOOL_SPECS[*]}"
fi

# mise itself: a pinned release, checked against its sha256 before it lands.
# docs/explanation/design.md#no-hidden-remote-chains
MISE_RELEASE_VERSION=2026.12.23  # bump: github:jdx/mise mise-v{ver}-linux-{arch}.tar.gz
MISE_RELEASE_SHA256_X64=cf101073270391efedef26d4045b2b5b6a7f03972de11ba0ae62f10a31e4244b
MISE_RELEASE_SHA256_ARM64=c7b320bb0a87cc21fd2972b874a57ae4c629844eb29f307e0240e3150f3d90c2

# The sha256 of a release we hold no pin for, read from that release's SHASUMS256.txt.
_mise_sha() {
  curl -fsSL "https://github.com/jdx/mise/releases/download/v$1/SHASUMS256.txt" \
    | awk -v f="mise-v$1-linux-$2.tar.gz" '{ sub(/^\.\//, "", $2) } $2 == f { print $1 }'
}

if ! command_exists mise; then
  ARCH="$(_cpu)" || die "Unsupported CPU: $(uname -m)"
  mise_ver="${MISE_SELF_VERSION-}"
  [ -n "$mise_ver" ] || mise_ver="$MISE_RELEASE_VERSION"
  log "Installing mise $mise_ver"
  if [ "$mise_ver" = "$MISE_RELEASE_VERSION" ]; then
    case "$ARCH" in x64) mise_sha=$MISE_RELEASE_SHA256_X64 ;; *) mise_sha=$MISE_RELEASE_SHA256_ARM64 ;; esac
  else
    mise_sha="\$(_mise_sha '$mise_ver' '$ARCH')"
  fi
  retry_run 3 "_install_release https://github.com/jdx/mise/releases/download/v$mise_ver/mise-v$mise_ver-linux-$ARCH.tar.gz \"$mise_sha\" '$HOME/.local/bin' mise/bin/mise"
else
  skip "mise already installed"
fi

MISE_BIN="$HOME/.local/bin/mise"
[ -x "$MISE_BIN" ] || MISE_BIN="$(command -v mise || true)"
[ -n "$MISE_BIN" ] || die "mise installed but not on PATH; open a new shell and re-run."
# Fresh login shells only get ~/.local/bin on PATH if it existed at login; uv
# and mise's pipx backend (uvx, for azure-cli) must be findable from here on.
export PATH="$HOME/.local/bin:$PATH"

# mise only records checksums for global tools when this file exists.
write_file_once "$HOME/.config/mise/mise.lock" </dev/null
# Lock only this box's platform (linux-x64, or linux-arm64 on Windows on ARM).
# Otherwise mise locks 7 platforms, downloading every other OS's release asset
# on each `mise use` and warning whenever GitHub fails one of them.
if ! grep -qs '^lockfile_platforms' "$HOME/.config/mise/config.toml"; then
  case "$(dpkg --print-architecture)" in
    arm64) mise_platform=linux-arm64 ;;
    *)     mise_platform=linux-x64 ;;
  esac
  run "\"$MISE_BIN\" settings set lockfile_platforms $mise_platform"
fi

ensure_block_per_shell "wsl-starter:mise" "$HOME" \
  'export PATH="$HOME/.local/bin:$PATH"
command -v mise >/dev/null 2>&1 && eval "$("$HOME/.local/bin/mise" activate bash)"' \
  'export PATH="$HOME/.local/bin:$PATH"
command -v mise >/dev/null 2>&1 && eval "$("$HOME/.local/bin/mise" activate zsh)"'

# Shells that skip the rc files (herdr popups, `wsl -- cmd`, IDEs) never run
# `mise activate`; shims give them the same tools. Activated shells still put
# real install dirs first.
SHIMS_PATH='export PATH="$HOME/.local/share/mise/shims:$PATH"'
ensure_block "wsl-starter:mise-shims" "$HOME/.zshenv" "$SHIMS_PATH"
ensure_block "wsl-starter:mise-shims" "$HOME/.profile" "$SHIMS_PATH"

# ---- Runtimes ---------------------------------------------------------------
# MISE_LANGUAGES env var overrides the prompts (comma-separated).
# Per-language version overrides via env: MISE_<LANG>_VERSION (e.g. MISE_NODE_VERSION=22).
declare -A SPECS=(
  [node]="node@${MISE_NODE_VERSION:-26.15.1}"  # bump: node@26 (the active LTS; mise's lts alias still says 24)
  [python]="python@${MISE_PYTHON_VERSION:-3.12.16}"  # bump: python@3.12 (held on 3.12 for the Databricks runtimes; 3.12.3 itself has no attestations, so pin it per project with .python-version)
  [ruby]="ruby@${MISE_RUBY_VERSION:-3.3.14}"  # bump: ruby@3.3
  [java]="java@${MISE_JAVA_VERSION:-temurin-21.0.13.1+2.0.LTS}"  # bump: java@temurin-21
  [go]="go@${MISE_GO_VERSION:-1.27.5}"  # bump: go@1.27
  [deno]="deno@${MISE_DENO_VERSION:-2.9.10}"
  [bun]="bun@${MISE_BUN_VERSION:-1.5.0}"
)

if [ -n "${MISE_LANGUAGES:-}" ]; then
  IFS=',' read -r -a choices <<<"$MISE_LANGUAGES"
  # Surface typos in MISE_LANGUAGES at parse time, not silently in the install
  # loop below. Each entry must map to a known SPECS key.
  unknown=()
  for lang in "${choices[@]}"; do
    [ -n "$lang" ] && [ -z "${SPECS[$lang]:-}" ] && unknown+=("$lang")
  done
  [ ${#unknown[@]} -gt 0 ] && die "MISE_LANGUAGES contains unknown runtime(s): ${unknown[*]}. Valid: ${!SPECS[*]}"
else
  choices=()
  # Default prompts: only node + python. Everything else is an "advanced" opt-in.
  for lang in node python; do
    confirm "Install ${lang} (${SPECS[$lang]})?" y && choices+=("$lang")
  done
  if confirm "Show other runtimes (ruby/java/go/deno/bun)?" n; then
    for lang in ruby java go deno bun; do
      confirm "Install ${lang} (${SPECS[$lang]})?" n && choices+=("$lang")
    done
  fi
fi

for lang in "${choices[@]}"; do
  spec="${SPECS[$lang]:-}"
  [ -z "$spec" ] && { warn "Unknown language: $lang"; continue; }
  log "mise use -g $spec"
  run "\"$MISE_BIN\" use -g $spec"
done

# uv — project-local Python env manager (complements mise-managed python).
# No venv activation on cd: commands go through `uv run`, which always picks
# the project's own .venv (an activated one goes stale across worktrees).
UV_SPEC="uv@${MISE_UV_VERSION:-0.14.0}"
if confirm "Install uv (fast Python project/env manager, ${UV_SPEC})?" y; then
  log "mise use -g $UV_SPEC"
  run "\"$MISE_BIN\" use -g $UV_SPEC"
fi

# ---- Tools ------------------------------------------------------------------
# Runs after uv because azure-cli's and magic-wormhole's only Linux backend in
# mise is pipx, which runs via uvx.
if [ -z "${MISE_TOOLS:-}" ]; then
  for t in lazygit yq pre-commit glow magic-wormhole; do
    if confirm "Install ${t} (${TOOL_SPECS[$t]})?" y; then tools+=("$t"); fi
  done
  if confirm "Show extra tools (terraform/databricks/azure-cli/poetry)?" n; then
    for t in terraform databricks azure-cli poetry; do
      if confirm "Install ${t} (${TOOL_SPECS[$t]})?" n; then tools+=("$t"); fi
    done
  fi
fi

for t in "${tools[@]}"; do
  [ -z "$t" ] && continue
  if [[ "$t" == @(azure-cli|magic-wormhole) ]] && [ "$DRY_RUN" != "1" ] && ! "$MISE_BIN" which uv >/dev/null 2>&1 && ! command_exists uv; then
    warn "$t needs uv (mise installs it via uvx); skipping. Install uv and re-run."
    continue
  fi
  log "mise use -g ${TOOL_SPECS[$t]}"
  run "\"$MISE_BIN\" use -g '${TOOL_SPECS[$t]}'"

  case "$t" in
    azure-cli)
      # MISE_EXEC_AUTO_INSTALL=false so this probe never installs anything
      # itself (it would under --dry-run, where the `use -g` above didn't run).
      if MISE_EXEC_AUTO_INSTALL=false "$MISE_BIN" exec -- az extension show --name azure-devops >/dev/null 2>&1; then
        skip "az extension azure-devops already installed"
      else
        run "\"$MISE_BIN\" exec -- az extension add --name azure-devops --only-show-errors"
      fi
      ;;
  esac
done

# ---- pip guard ----------------------------------------------------------------
# Nothing activates venvs (commands go through uv run / poetry run), so a bare
# `pip install` would land in mise's global Python. Refuse outside a venv.
run "mkdir -p '$HOME/.config/pip'"
replace_ini_section "wsl-starter:pip" "$HOME/.config/pip/pip.conf" global "[global]
require-virtualenv = true"

ok "mise configured. Open a new shell so 'mise activate' is in effect."
