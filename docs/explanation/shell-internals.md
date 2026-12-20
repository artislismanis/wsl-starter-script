# How the shell code works inside

The reasons behind the short rules in [`AGENTS.md`](../../AGENTS.md), for anyone who changes `install.sh`, `lib/` or `lint.sh`.

## The two writes allowed under `--dry-run`

Both are marker files on tmpfs, cleared on reboot:

- `$RUNTIME_STAMP` (`/run/wsl-starter.container-runtime`) — written by modules 25/26 even under `--dry-run`. Without it the dispatcher's gate at the bottom of `install.sh` can't preview the auto-fire of `27-wsl-network` faithfully.
- `$APT_INDEX_STAMP` (`/run/wsl-starter.apt-fresh`) — `apt_add_signed_repo` clears it unconditionally, including under `--dry-run`, so the next `apt_install` re-shows the apt-update preview after a new repo is added. Without that, the dry-run output silently omits the index refresh that a real run would do.

They are single empty markers (or `rm -f` for the apt one) and are the only mutations we accept under dry-run.

## Failures inside a command substitution

`lib/common.sh` enables `shopt -s inherit_errexit` so `set -e` propagates failures through `$(...)`. Without it, `x="$(curl ... | sh)"` silently succeeds when the inner command fails — the classic shape is `sh -c "$(curl ...)"` returning an empty `sh -c ""` on a curl 4xx and looking successful. If you write a `$(...)` that is *expected* to fail (e.g. probing for a remote), append `|| true` so the failure stays contained. Bash 4.4+ supports `inherit_errexit`; the `shopt` is wrapped in `|| true` so older bashes silently no-op.

## How settings cross the sudo boundary

When `install.sh` (running as non-root) hits a root module, it auto-escalates via the `_sudo_with_forwards` helper, which calls `sudo env "${FORWARD_ASSIGNS[@]}" bash <module>`. `FORWARD_ASSIGNS` is built by `_collect_forward_assigns`, which sweeps every set env var matching `^(WSL|DOCKER|PODMAN|MISE|CLAUDE|ZSH)_` plus `NON_INTERACTIVE` and `DRY_RUN`, minus a blocklist of system/SDK vars (`WSL_INTEROP`, `WSL_STARTER_*` (bootstrap-only), Docker CLI internals, `CLAUDE_CODE_*`). The same sweep runs for the in-session `sudo -iu <user>` handoff at the end of root-phase (which uses `[*]` instead of `[@]` because it builds a single `bash -lc` shell-string — see the comment on `_sudo_with_forwards` for the array-vs-string distinction). The authoritative blocklist lives in `_collect_forward_assigns` in `install.sh` — don't duplicate it here, just point at the source. Do not use plain `sudo -E` — it depends on sudoers `env_keep` and silently drops most tunables.

Note: `WSL_DISTRO_NAME` is *not* blocked even though it shares the WSL prefix. It's a stable identifier set by /init in the outer login shell and shows up in operator-facing banners ("wsl --terminate `<distro>`"); a `sudo env …` child gets a scrubbed env, so without explicit forwarding those banners would surface the literal `<your-distro>` placeholder. Don't add it to the blocklist.

`REPO_ROOT` is *not* in the forward list — each module re-derives it inside `lib/common.sh` from `BASH_SOURCE`.

## What `lint.sh` runs

`./lint.sh` runs `bash -n`, `shellcheck -S warning -x`, and `.githooks/validate-module-headers` over every tracked shell file (and any extensionless file with a bash/sh shebang). It's the **single source of truth for lint** — both `.githooks/pre-commit` (staged files) and the PostToolUse hook in `.claude/settings.json` (Claude edits) call `./lint.sh` rather than reimplementing the checks. `-S warning` excludes info-level findings (notably `SC1091` "Not following: ./../lib/common.sh" on every module's dynamic `source` line, which would otherwise block every commit); `-x` lets shellcheck follow the dynamic `source` so cross-file warnings still fire.
