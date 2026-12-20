# wsl-starter-script

Modular bootstrap for Ubuntu WSL. Pure-bash runtime; contributor tooling (`bats`, `shellcheck`, `dos2unix`, `jq`) installed via `./dev-setup.sh`. CI lives in `.github/workflows/` (Tier 1 bats on every PR, Tier 2/3 WSL2 scenarios path-filtered).
Target runtime: a **fresh Ubuntu WSL image**. Never run `bootstrap.sh`, `install.sh` or a module on this machine, as they change the system. `./lint.sh` and `./tests/tier1/run.sh` are safe.

## Layout

The user-facing tree (modules with `[root]/[user]` tags, `claude/*.tmpl` rendered targets) lives in [docs/reference/modules.md](docs/reference/modules.md); this section is the authoritative roster of internal helpers and conventions for code working on the repo.

- `lib/common.sh` — `log/ok/skip/warn/die`, `ask/confirm/ask_secret`, `run`, `retry_run` (`run` + linear backoff, for upstream fetches that fail transiently), `require_root/user`, `is_root` (predicate; for branching, doesn't exit), `truthy`, `is_wsl`, `is_systemd` (predicate, true when systemd is PID 1), `target_user` (the non-root account a root module acts for), `mark_runtime_installed` (drops `$RUNTIME_STAMP`).
- `lib/idempotent.sh` — `command_exists`, `pkg_installed`, `apt_install`, `apt_update_once`, `apt_add_signed_repo`, `apt_hold_unattended`, `ensure_block`, `ensure_block_per_shell`, `replace_ini_section`, `write_file_once`, `write_if_drift`, `copy_if_drift`, `_has_version` (is this binary already at the pinned version), `_install_release` and `_install_binary` (fetch a pinned release, check its sha256 and install it). Call the last two through `retry_run`.
- `bootstrap.sh` — remote one-liner entry point. It ends by running `install.sh`. The libs aren't on disk yet when it starts, so it carries its own helpers.
- `modules/NN-name.sh` — one installer unit; declares `REQUIRES_ROOT`, `LAYER` and `DESCRIPTION` headers the dispatcher reads.
- `claude/*.tmpl` (and `claude/mcp.example.json`) — source files materialised into `~/.claude/` by `modules/50-claude-code.sh`. **Not** consumed by this repo itself — edit the source, not the rendered copy. (`mcp.example.json` keeps its name unchanged because it's copied verbatim with no substitution.)
- `.claude/` — tooling for Claude working on *this* repo (hooks, skills).
- `docs/` — start at [docs/README.md](docs/README.md). `docs/reference/manual-test-scenarios.md` is the authoritative manual E2E spec.
- `tests/` — automated coverage of the manual scenarios (bats for Tier 1, PowerShell + Goss for Tier 2/3). See `tests/README.md` for the tier map.

## Module contract (every file in `modules/`)

- Header block (top of file, all required): `# REQUIRES_ROOT=0|1`; `# LAYER=1-9` (install order; layers are named in `LAYER_NAMES` in `install.sh`); `# DESCRIPTION=<one short sentence>`; one or more `# ROLLBACK=<line>` headers — see "Rollback parity" below; required whenever the module performs any state-changing write. Modules with no writes declare a single `# ROLLBACK=# Nothing to roll back ...` comment line so the lint passes.
- Body bootstrap (first four non-comment lines after the header block, in order): `set -euo pipefail`; `source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"`; `source "$(dirname "${BASH_SOURCE[0]}")/../lib/idempotent.sh"`; `require_root` or `require_user` matching the header. The `$(dirname …)` prefix is required — the dispatcher runs `bash <path>` from arbitrary CWDs, so a bare `../lib/...` would miss.
- Dispatcher parses the headers to enforce privilege, order the run (by layer, then name; rollback is the exact reverse) and populate `--list`.
- Optional headers: `# NEEDS=<command> ...` and `# PROVIDES=<command> ...`. `install.sh` adds the group whose module provides a needed command. Declare `NEEDS` for any command another module installs.
- Ask the user to run `/new-module` for a new module, as only they can start it (skill in `.claude/skills/new-module/`) so the contract stays intact.

## Idempotency discipline

Every installer step must be safe to re-run. Use the helpers — do not hand-roll:

| Intent | Helper |
|--------|--------|
| Install packages | `apt_install p1 p2 …` (guards; calls `apt_update_once` itself — don't double-call it before `apt_install`) |
| Add 3rd-party repo | `apt_add_signed_repo name key-url deb-line` |
| Exclude long-running daemons from unattended-upgrades | `apt_hold_unattended name pkg1 [pkg2 ...]` (use for docker/podman so a postinst restart doesn't kill live containers) |
| Append a marked multi-line block | `ensure_block "wsl-starter:<topic>" /file "..."` |
| Mirror an rc-file block into bash + zsh with **per-shell** content | `ensure_block_per_shell "wsl-starter:<topic>" "$HOME" "<bash>" "<zsh>" [owner]` |
| Strip + replace an INI section in one call (drift-refreshes the managed block on re-run) | `replace_ini_section "wsl-starter:<topic>" /file section "[section]\nkey=val"` |
| Write a file only if absent (preserves operator edits; reads stdin) | `write_file_once /path [owner] [mode] <<EOF ... EOF` |
| Refresh a file we own when its content drifts (sysctl drop-in, systemd unit) | `write_if_drift /path "reload-cmd" <<EOF ... EOF` (use *only* for our artefacts, never operator-tunable files) |
| Drift-refresh a binary/static artefact from `modules/files/` to `/usr/local/bin/` etc. | `copy_if_drift <src> <dst> [mode] [reload-cmd]` (same drift semantics as `write_if_drift` but reads from a file on disk, not stdin) |

rc-file blocks use the `wsl-starter:<topic>` marker convention so re-runs don't duplicate. Keep the prefix.

## Rollback parity (paired-write rule)

Every state-changing path a module touches must have a matching `# ROLLBACK=<line>` header in the same module file. Headers are repeatable; values whose first non-space char is `#` come out as comments in the emitted recipe (use these for prose like "Carve-out: ..." or "Per runtime: mise uninstall ..."). Rollback steps for each resource live only in these headers. `docs/how-to/rollback.md` explains how to use the output.

The dispatcher reads them:

```
./install.sh --rollback              # all modules in reverse install order
./install.sh --rollback 25-docker-engine
```

Output is a shell-pasteable recipe with module separators and a cross-cutting tail (rc-block strip, `apt-get autoremove`, `wsl --shutdown` reminder). The dispatcher never executes anything itself — operators paste/edit, then run.

The rule applies to:

- Files written via `write_file_once` → `# ROLLBACK=sudo rm -f <path>`.
- systemd units enabled via `systemctl enable` → `disable --now`, `rm`, then `daemon-reload`.
- rc-file blocks (`ensure_block` / `ensure_block_per_shell`) — the cross-cutting rc-block strip the dispatcher prints at the end already covers `wsl-starter:*` markers, so a one-line comment pointing at it is enough; add a marker-specific line only when the unwind needs extra steps.
- apt repos added via `apt_add_signed_repo` → both `.list` and `/etc/apt/keyrings/<name>.gpg`.
- Unattended-upgrade holds via `apt_hold_unattended` → `/etc/apt/apt.conf.d/51unattended-upgrades-<name>`.
- Symlinks / artefacts under `/usr/local/bin/`, `/etc/tmpfiles.d/`, `/etc/sysctl.d/`, `/etc/systemd/system/`.

`lint.sh` and the PostToolUse hook fail any module that contains a write-site primitive but zero `# ROLLBACK=` headers. The check is presence-based, not coverage-based — it can't tell you *which* paths you forgot, so reviewers still verify path-level completeness in PRs. Modules with no writes (e.g. `99-cleanup`) declare a single `# ROLLBACK=# Nothing to roll back ...` comment line to satisfy the lint and document intent.

When you add a new write-site, add the paired `# ROLLBACK=` line in the same edit. Reviewers should reject PRs that add a write without a header line.

## `run` + `--dry-run`

`run "shell string"` takes exactly one shell-string argument and eval's it — callers deliberately pass strings for redirects and pipes. Under `--dry-run` it prints the command and does nothing. Passing zero or multiple args is a hard error.

- State-changing one-liners: wrap in `run "..."`.
- Direct file writes inside library helpers: guard with `if [ "$DRY_RUN" = "1" ]; then ... fi` explicitly (see `ensure_block`) — `run` would double-eval the payload.
- **Never** bypass `run` for `apt-get`, `useradd`, `chpasswd`, or any mutation. Dry-run must be total.

The only writes allowed under dry-run are two empty marker files, `$RUNTIME_STAMP` and `$APT_INDEX_STAMP`. Don't add a third. [Why they exist](docs/explanation/shell-internals.md#the-two-writes-allowed-under---dry-run).

## `set -e` + trailing `&&` footgun

Don't end a function or for-loop body with `[ test ] && cmd`. When `test` fails, the caller's `set -e` exits with no message. Use an `if` block there, as `write_file_once` does. The pattern is fine mid-function.

## `set -e` + command substitution

A failure inside `$(...)` stops the script. Append `|| true` where the inner command is expected to fail. [Why](docs/explanation/shell-internals.md#failures-inside-a-command-substitution).

## `.tmpl` files

`claude/*.tmpl` are source files that `modules/50-claude-code.sh` materialises into `$HOME/.claude/`. The suffix means "copy to destination at install time" — not "intermediate scaffolding". Edit the `.tmpl`, not the rendered file under `~/.claude/` (a project PreToolUse hook will refuse the latter).

Only `claude/settings.json.tmpl` contains substitution markers (`__PERMISSION_MODE__` and `__CLAUDE_TMPDIR__`). The other `.tmpl` files and `mcp.example.json` are copied literally.

## Privilege split

Root layers (1-4) run before user layers (5-8). Invoked as root, `run_plan` runs the root modules and defers user modules to the handoff by name (`./install.sh --module a,b,c`); layer-4 services never wait: before systemd is PID 1 they install and enable (`SYSTEMD_OFFLINE=1 systemctl enable`), and systemd starts them on the reopen. `--module` refuses a user module run as root. A root module run as a normal user escalates through sudo, as below.

- Escalate through `_sudo_with_forwards`, never plain `sudo -E`, which silently drops most tunables.
- A new operator tunable takes one of the prefixes `WSL_`, `DOCKER_`, `PODMAN_`, `MISE_`, `CLAUDE_` or `ZSH_`, and is then forwarded with no edit to `install.sh`. To keep one back, add it to `block_re` in `_collect_forward_assigns`.
- Don't add `WSL_DISTRO_NAME` to `block_re`, as the banners need it.

[How the forwarding works](docs/explanation/shell-internals.md#how-settings-cross-the-sudo-boundary).

## Testing

`docs/reference/manual-test-scenarios.md` is the authoritative spec — manual E2E scenarios against a fresh WSL image. `tests/` is the automated regression net split by what each tier needs:

- **Tier 1** (`tests/tier1/*.bats`) needs no host and runs on every PR. Run it with `./tests/tier1/run.sh`.
- **Tier 2/3** (`tests/tier2-3/`) runs real WSL2 scenarios in CI. [What each tier catches](docs/explanation/testing-strategy.md).

`./lint.sh` is the single source of truth for lint. The pre-commit hook and the edit hook both call it, so change a check there and nowhere else. [What it runs, and why those flags](docs/explanation/shell-internals.md#what-lintsh-runs).

## When adding a new language/tool

Ask: does it belong in an existing module (`20-cli-modern` for CLI binaries, `40-mise` for language runtimes) or does it warrant a new module? New modules need a free numeric slot — see the prefix map in `.claude/skills/new-module/SKILL.md`.
