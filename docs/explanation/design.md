# Design notes

The shape of this project, and why.

## Idempotent by default

Every module guards its changes; re-running is safe and expected. Helpers in `lib/idempotent.sh` (`apt_install`, `ensure_block`, `write_file_once`, `write_if_drift`, `replace_ini_section`, …) make this the path of least resistance — you have to actively work around them to introduce non-idempotent state.

Two consequences:

- **Re-runs are how you upgrade.** Pull, re-run the relevant flag, nothing duplicates.
- **`--dry-run` is total.** Every state-changing call goes through `run "..."` which prints under dry-run instead of executing. There are [two narrow carve-outs](shell-internals.md#the-two-writes-allowed-under---dry-run).

## Root vs user, with auto-escalation

Modules declare `REQUIRES_ROOT=1|0` in a header. The dispatcher refuses to run the wrong kind under the wrong privilege — but when `install.sh` is invoked as non-root and hits a root module, it auto-escalates via `sudo env "${FORWARD_ASSIGNS[@]}" bash <module>` rather than dying. `FORWARD_ASSIGNS` is built by sweeping env vars matching the operator-tunable prefixes (`WSL_`, `DOCKER_`, `PODMAN_`, `MISE_`, `CLAUDE_`, `ZSH_`) plus `NON_INTERACTIVE`/`DRY_RUN`, minus a small blocklist of system/SDK vars.

The same sweep runs for the in-session `sudo -iu <user>` handoff at the end of the root phase, so you can pick up `--dev` / `--claude` in the same shell without reopening WSL.

Authoritative implementation: `_collect_forward_assigns` in `install.sh`.

## No hidden remote chains

A new machine runs the bytes this repo has reviewed. Each download names an exact version in its module, with a sha256 for the file that gets installed. A download that fails its check is refused and leaves nothing behind. atuin, zoxide, `bash-preexec`, mise and Claude Code are done this way, with a sha256 for each of `x64` and `arm64` where the file differs. oh-my-zsh has no releases, so a full git commit is its pin, and the install stops if the checkout is not at that commit. `.github/bump-binaries.sh` moves each version together with its sha256s.

Some things stay unpinned or unchecked:

- Claude Code and oh-my-zsh update themselves, so the pin covers the first install only. A re-run skips a tool that is already there, whatever its version.
- A `MISE_SELF_VERSION` other than the pin is checked against `SHASUMS256.txt` from that release, which comes from the same host as the file.
- The two zsh plugins in `30-shell-zsh` are cloned from their default branch.
- mise installs uv, and the tools it fetches, by its own checks.
- Apt repos, the Claude plugins and the downloads made only in CI are outside this rule.

The `bootstrap.sh` entry point itself only fetches *this* repo.

## Rollback parity

Every state-changing write a module performs must have a matching `# ROLLBACK=<line>` header in the same module file. `lint.sh` (and the editor PostToolUse hook) enforce **presence**; reviewers verify path-level completeness. The dispatcher reads these headers to emit a shell-pasteable unwind recipe — see [how-to/rollback.md](../how-to/rollback.md).

The point: rollback prose can't drift away from write-sites, because the unwind line lives next to the write.

## mise over nvm/rvm/sdkman/pyenv

One tool for Node, Python, Ruby, Java, Go, Deno, Bun. One activation hook per shell. One `.mise.toml` per project. The cost is that mise's plugin layer occasionally lags upstream Python builds (see the Rekor warning note in [reference/tools.md § 40-mise](../reference/tools.md)); the benefit is not having five different version managers fighting over `$PATH`.

## Claude Code starter, not opinions

`50-claude-code` writes a minimal `~/.claude/settings.json`, a custom statusline, and a commented `mcp.example.json`. Existing files are preserved, never clobbered — so you can re-run after editing the templates and nothing fights you. User-global rules don't ship here: the module offers to install the `my-claude` plugin, and `/my-claude:set-up` installs its rules, so every machine syncs them from one place.

## Pure bash, no framework

No package manager-for-modules, no Python, no `pre-commit` framework, no test framework beyond bats for Tier 1. Contributors install `bats` + `shellcheck` + `dos2unix` via `./dev-setup.sh`; the runtime install itself needs none of them. The pre-commit hook is plain shell (`.githooks/pre-commit`) that runs `./lint.sh` against staged files. `.gitattributes` enforces LF on text files so a Windows clone doesn't ship broken shebangs back to a WSL run.

The implementation discipline that keeps it pure (the `set -e` + trailing `&&` footgun, `inherit_errexit` in command substitution, the `run` carve-outs) lives in [`AGENTS.md`](../../AGENTS.md), and the reasons are in [How the shell code works inside](shell-internals.md).
