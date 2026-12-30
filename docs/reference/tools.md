# What the installer gives you

Reference for everything that ends up on disk after running the full installer. Grouped by module, with a one-line *why you'd reach for it* for each tool. Module prefixes match `./install.sh --list`.

---

## Module `00-wsl-base` — WSL base setup *(root)*

The first module run on a fresh image. Everything else assumes systemd is up and a non-root user exists.

| What | Where | Purpose |
|---|---|---|
| systemd enabled | `/etc/wsl.conf` `[boot] systemd=true` | Required by Docker/Podman and by atuin/mise's user services. Takes effect after `wsl --terminate`. |
| `apt update` (+ optional `apt upgrade`) | — | Bring the image current. The upgrade step is opt-out under `WSL_APT_UPGRADE=0`; default is yes. |
| `sudo`, `systemd` packages | apt | The base image often lacks `sudo`. |
| Non-root user | `useradd -m -G sudo`, `chpasswd` | Operator-supplied via `WSL_USER` / `WSL_PASSWORD` (or interactive prompts). The distro's default user gets set in `/etc/wsl.conf` `[user]`. |
| Hostname | `/etc/wsl.conf` `[network] hostname=…` | `WSL_HOSTNAME` or prompt. |
| DNS | `/etc/resolv.conf` (rewritten with `chattr -i` first) + `[network] generateResolvConf=false` | Cloudflare / Google / keep-existing, or set `WSL_DNS` to an explicit space-separated list. |
| Windows isolation | `/etc/wsl.conf` `[interop] enabled=false`, `[automount] enabled=false mountFsTab=false` | `WSL_ISOLATE` or opt-out prompt; default yes. Linux can't launch Windows binaries (`code .`, `explorer.exe`, `clip.exe`, browser auto-open) and `/mnt/c` isn't mounted. Windows-side access (`\\wsl$`, VS Code Remote-WSL started from Windows) still works. To bring in one Windows folder, see [Using a Windows folder](../how-to/windows-folders.md). Not a hard boundary: anyone with sudo can re-enable it; enforce from Windows via Intune / Group Policy if you need that. |
| Disable Windows PATH appending | `/etc/wsl.conf` `[interop] appendWindowsPath=false` | Only asked with `WSL_ISOLATE=0`; default yes. Cleaner `$PATH` and faster shell startup. |
| `/mnt/*` automount metadata | `/etc/wsl.conf` `[automount] options="metadata,umask=22,fmask=11"` | Only asked with `WSL_ISOLATE=0`; default yes. Lets `chmod` work on Windows-side files. |
| Repo handoff | `cp` to new user's `$HOME` (when started from `/root/`) + `/run/wsl-starter-handoff` hint file | So the user can pick up `--dev` / `--claude` after `wsl --terminate` + reopen. |

All `/etc/wsl.conf` writes go through `replace_ini_section` — pre-existing unmanaged sections are stripped before the marked block is written, so re-runs don't accumulate duplicates.

---

## Module `10-apt-core` — system foundation *(root)*

Baseline Ubuntu packages every later module assumes are present. Nothing flashy here, but it saves you chasing "command not found" during setup.

| Package | What it is | Why it's here |
|---|---|---|
| `build-essential` | gcc, g++, make, libc headers | Required by any `./configure && make` or native npm addon. |
| `git` | Version control | Everything downstream clones something. |
| `curl`, `wget` | HTTP fetchers | Bootstrappers for atuin, mise, rustup, etc. |
| `ca-certificates`, `gnupg` | TLS trust store + GPG | Verifying signed apt repos (eza, gh, Docker). |
| `unzip`, `zip`, `jq`, `tree`, `less`, `nano` | Everyday text/archive tools | Common enough that missing them is a papercut. |
| `socat` | Bidirectional socket relay | Only needed if you turn on Claude Code's sandbox, which is off by default here. |
| `tmux` | Terminal multiplexer | Long-running shells survive WSL reconnects. |
| `pkg-config` | Library metadata lookup | Build-time dependency for native Python/Rust/Go crates. |
| `python3`, `python3-pip`, `python3-venv` | System Python + pip + venv | Used by Ansible, pre-commit, yt-dlp and countless scripts. |
| `locales` + `en_US.UTF-8` generated | Locale data | Fixes the classic WSL "Setting locale failed" warnings. |

---

## Module `20-cli-modern` — modern replacements for POSIX classics *(root)*

Faster, friendlier defaults for the commands you use hourly. All installed from signed apt repos so `apt upgrade` keeps them current.

| Tool | Replaces | Why it's nicer |
|---|---|---|
| `zsh` | `bash` | Shell that the user-phase `30-shell-zsh` module then configures (oh-my-zsh, plugins). Installed root-side here so `--dev` doesn't need a second sudo prompt. |
| [`ripgrep`](https://github.com/BurntSushi/ripgrep) (`rg`) | `grep -r` | Respects `.gitignore` by default; an order of magnitude faster; smart case. |
| [`fd`](https://github.com/sharkdp/fd) | `find` | Sane defaults (`.gitignore`-aware, colored), far less typing, regex by default. |
| [`bat`](https://github.com/sharkdp/bat) | `cat` / `less` | Syntax highlighting, line numbers, git-aware gutter, paging built in. |
| [`delta`](https://github.com/dandavison/delta) | `git diff` pager | Syntax-highlighted, side-by-side-capable pager for `git diff` / `log` / `show`. `32-git-config` sets `core.pager=delta` and `interactive.diffFilter=delta --color-only` in `~/.gitconfig`, but only where those keys are unset, so your own pager config wins. From apt rather than mise because git launches it from processes that never ran `mise activate` (`wsl -- git`, IDEs). |
| [`eza`](https://github.com/eza-community/eza) | `ls` | Colors, git status column (`eza -l --git`), tree view (`eza --tree`), icons optional. |
| [`gh`](https://cli.github.com/) | web UI for GitHub | Create/review PRs, manage issues, clone repos, run Actions — without leaving the shell. |
| [`fzf`](https://github.com/junegunn/fzf) | — | Fuzzy finder. `Ctrl-T` pastes a picked file, `Alt-C` cds into a picked directory, and zoxide's `zi` uses it. From apt so herdr's pickers find it without mise. Wired via a `wsl-starter:fzf` rc-block from `31-shell-history`. When atuin is installed, fzf leaves `Ctrl-R` to atuin. |
| [`wl-clipboard`](https://github.com/bugaevc/wl-clipboard) | — | `wl-copy` / `wl-paste` over WSLg's Wayland socket, which reaches the Windows clipboard even with interop off. The workbench's copy keys use it. Tested both ways with interop off. SSH sessions have no `WAYLAND_DISPLAY`, so it doesn't work there unless you set it. |

Ubuntu ships `fd` as `fdfind` and `bat` as `batcat` to avoid namespace clashes; the module symlinks the conventional names under `/usr/local/bin` so muscle memory works.

---

## Module `25-docker-engine` — Docker Engine *(root, optional)*

Upstream Docker apt repo, `docker.service` enabled under systemd, target user added to the `docker` group. Set `DOCKER_MODE=skip` to opt out. Rootful Docker is a platform service: `docker0`, its bridges and iptables rules live in the WSL VM's shared network namespace, so run it in one distro at a time (see [wsl-host.md](../how-to/wsl-host.md)).

Includes `docker-buildx-plugin` (multi-arch builds, BuildKit) and `docker-compose-plugin` (the `docker compose` subcommand — not the legacy `docker-compose` binary), and writes `live-restore: true` to `/etc/docker/daemon.json` so containers survive daemon restarts.

`apt_hold_unattended` excludes Docker (`docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin`, `docker-compose-plugin`) from unattended-upgrades. The postinst stops `docker.service` to swap binaries; if that fires while containers are in use the daemon flaps and clients see disconnect storms. You can install upgrades manually on your own schedule.

The `--docker` group also runs module `27-wsl-network` (sysctl + `wsl-port-check`, described below) — but only after a successful Docker install. Setting `DOCKER_MODE=skip` (or answering no interactively) suppresses 27 too.

---

## Module `26-podman` — Podman *(root, optional)*

[Podman](https://podman.io/) is a daemonless, rootless-by-default OCI runtime. Ships in Ubuntu main, so no third-party repo. Co-installable with Docker — they don't fight over sockets, but install order matters for the `docker` CLI shim: install Docker *first* if you want both, since `podman-docker` and `docker-ce-cli` both ship `/usr/bin/docker`. The module auto-skips `podman-docker` when `docker-ce-cli` is already present; the inverse direction (Podman first, then `--docker`) needs `PODMAN_DOCKER_SHIM=0` on the Podman run, or `apt-get remove podman-docker` before re-running `--docker`.

| Package | Why it's here |
|---|---|
| `podman` | The runtime itself. No daemon, no `podman` group. |
| `uidmap`, `slirp4netns`, `passt`, `fuse-overlayfs` | Rootless plumbing — user namespaces, network, overlay storage. |
| `podman-compose` *(default on)* | `docker-compose`-style YAML support. Opt out with `PODMAN_COMPOSE=0`. |
| `podman-docker` *(default on)* | Installs `/usr/bin/docker` as a shim so `docker` CLI works against podman. **Auto-skipped** if `docker-ce-cli` is present (file conflict). Opt out with `PODMAN_DOCKER_SHIM=0`. The module also touches `/etc/containers/nodocker` to silence the per-invocation "Emulate Docker CLI using podman" notice that the shim prints otherwise. |

`apt_hold_unattended` excludes podman from unattended-upgrades. Podman is daemonless, so there's no daemon to bounce — but a binary swap mid-operation can disrupt in-flight `podman` invocations and conmon-supervised containers, same end result as the docker case.

The `--podman` group also runs module `27-wsl-network` (below) after a successful install.

---

## Module `27-wsl-network` — container-host network defenses *(root)*

Two small defenses that pay off heavily on container-hosting WSL distros. Auto-invoked at the end of any `--docker` or `--podman` run that actually installed a runtime (the modules drop `/run/wsl-starter.container-runtime` on success; install.sh checks for it).

| What | File / command | Purpose |
|---|---|---|
| `wsl-port-check` | `/usr/local/bin/wsl-port-check` | Prints listening ports + TIME_WAIT count; given a port, runs a `bind()` probe that flags the WSL2 mirrored-mode hypervisor port leak (bind fails but `ss` shows nothing → smoking gun, recover with `wsl --shutdown`). |
| `wsl-rshared-root.service` | `/etc/systemd/system/wsl-rshared-root.service` | systemd oneshot that runs `mount --make-rshared /` at boot. Suppresses the `WARN[0000] "/" is not a shared mount` notice that rootless docker / rootless podman emit on every invocation under WSL2 (where `/init` mounts the rootfs with private propagation before systemd takes over). |

This module used to also write a sysctl block (`tcp_tw_reuse=1`, `tcp_fin_timeout=15`, ephemeral range widened to 10000–65535) to reduce TIME_WAIT exhaustion under rapid container churn. Removed: on WSL2 *mirrored* networking, the widened range spans the port band WSL tracks host-side for the guest, and confirmed on real installs to collapse throughput to single-digit kB/s and intermittently break DNS. The module now self-heals a stale drop-in from a prior run, but the live kernel values need a full `wsl --shutdown` + reopen to fully return to vanilla — see `tests/manual/diagnose-27-network.sh` for the diagnostic that isolated this.

Neither remaining item is a fix for the hypervisor port leak — that lives in Hyper-V state. `wsl-port-check` just identifies it (recover with `wsl --shutdown`).

---

## Module `28-tailscale` — private network *(root, optional)*

[Tailscale](https://tailscale.com/) puts the distro on your tailnet, for SSH from other machines and (later) phone access to agents. Opt-in: `--tailscale`, or the `full` preset. Other presets don't install it.

| What | Where | Purpose |
|---|---|---|
| `tailscale` | Tailscale's signed apt repo (`/etc/apt/sources.list.d/tailscale.list`) | Client and `tailscaled` daemon. Updates through apt like Docker and `gh`. |
| `tailscaled.service` | systemd, enabled | Needs systemd, so it waits for the reopen after `--base` like Docker does. |

Log in with `./install.sh --logins`, which runs `sudo tailscale up --ssh` so tailnet devices can SSH in without sshd. The free Personal plan is for personal use only, and nothing here enables `tailscale funnel`.

---

## Module `30-shell-zsh` — oh-my-zsh + plugins *(user)*

The `zsh` package itself is installed by `20-cli-modern` (root); this user-phase module wires it up.

| Component | What you get |
|---|---|
| [oh-my-zsh](https://ohmyz.sh/) | Plugin framework + theme engine with sensible defaults (ships the `robbyrussell` theme). Cloned at a pinned commit; `omz update` moves it on. |
| [`zsh-autosuggestions`](https://github.com/zsh-users/zsh-autosuggestions) | Fish-style history-based completion: grayed-out suggestion as you type; `→` accepts. |
| [`zsh-syntax-highlighting`](https://github.com/zsh-users/zsh-syntax-highlighting) | Commands colored red until valid, quoted strings highlighted, typos caught before Enter. |

Both plugins get auto-registered in `~/.zshrc`. The module offers the `essembeh` theme (default yes) in place of omz's `robbyrussell`; it only asks while the line is still `robbyrussell`, so a theme you pick later survives re-runs. With your permission the module also runs `chsh -s $(command -v zsh)` so new sessions start in zsh.

> **Non-interactive note:** `chsh` needs sudo auth, and under `--non-interactive` sudo can't prompt. If there's no cached sudo credential, the module warns and skips the `chsh` step rather than dying — run `sudo chsh -s "$(command -v zsh)" "$USER"` yourself afterwards. (Interactive runs fall through to a normal sudo prompt.)

**Overrides for non-interactive runs:**

- `ZSH_THEME=agnoster` — replaces the omz-written `ZSH_THEME="..."` line with your choice, and skips the essembeh question.
- `ZSH_PLUGINS="git docker kubectl zsh-autosuggestions"` — replaces the entire `plugins=(...)` line. Plugins not known to the installer are assumed to be bundled with omz; unknown external plugins won't be cloned (add them to the module's `PLUGIN_REPOS` map if you need cloning).

Leave either var unset for the defaults: the essembeh question (yes under `--non-interactive`), and the two zsh-users plugins appended to your list.

---

## Module `31-shell-history` — history & navigation upgrades *(user)*

| Tool | Key binding / command | What it gives you |
|---|---|---|
| [`atuin`](https://atuin.sh/) | `Ctrl+R` (replaces default reverse-search) | Fuzzy, full-text shell history with timestamps, exit codes, cwd; syncs across sessions and (optionally) across machines. Stores history in SQLite, not in `.bash_history`. Pinned release, checked against its sha256, in `~/.local/bin`. `atuin update` exits 1 here. To update: `rm ~/.local/bin/atuin`, pull the newest pins, then `./install.sh --module 31-shell-history`. |
| [`zoxide`](https://github.com/ajeetdsouza/zoxide) | `z <partial>` / `zi` | "`cd` that learns": `z proj` jumps to the most-frecent directory matching `proj`. `zi` pops an interactive fzf picker. Pinned release, checked against its sha256, in `~/.local/bin`. Its man pages are not installed. |
| [`bash-preexec`](https://github.com/rcaloras/bash-preexec) | (infrastructure) | Adds zsh-style `preexec`/`precmd` hooks to bash — atuin needs these to time commands in bash. Pinned release, checked against its sha256. |

Both tools get wired into `~/.bashrc` and `~/.zshrc` through a `wsl-starter:atuin-zoxide` marked block (re-runs don't duplicate).

---

## Module `40-mise` — unified version manager + language runtimes *(user)*

[`mise`](https://mise.jdx.dev/) is a modern replacement for asdf / nvm / pyenv / rbenv / chruby / goenv — one tool, one `.mise.toml` per project, auto-activates runtimes on `cd`. The module wires `mise activate` into both shells, and adds mise's shims to `PATH` in `~/.zshenv` and `~/.profile`, so global tools also work in shells that skip the rc files (`zsh -c`, `bash -lc`, herdr popups, IDEs). A shim runs whichever version applies in the current directory, so a project-only tool fails outside its project. Bare `bash -c` with a clean environment, cron and systemd units still need full paths or `mise exec`.

### What the installer asks about

By default the installer prompts for **node** and **python** only; everything else is gated behind a "Show other runtimes?" prompt to keep onboarding snappy. Override with `MISE_LANGUAGES="node,python,go"` for non-interactive use.

| Language | Default version | Prompted by default |
|---|---|---|
| Node.js | current LTS          | **yes** |
| Python  | latest 3.12.x        | **yes** |
| Ruby    | latest 3.3.x         | on request |
| Java    | latest Temurin 21    | on request |
| Go      | latest               | on request |
| Deno    | latest               | on request |
| Bun     | latest               | on request |

Each default is an exact version pinned in `modules/40-mise.sh` (as is every tool below, and uv). mise itself is a pinned release in the same module, checked against its sha256. A fortnightly workflow (`.github/workflows/bump-pins.yml`) opens a PR when upstream moves, staying on the release line shown above; merging it is the review. Override any pin with its `MISE_<NAME>_VERSION` env var. mise records each global tool's checksum in `~/.config/mise/mise.lock` on first install.

> **Note on the Python install**: mise may print a `Cannot parse Rekor public key … unknown/unsupported algorithm OID` warning while fetching the precompiled build from `astral-sh/python-build-standalone`. This is a [known benign Rekor verification quirk](https://github.com/jdx/mise/issues) — the download still succeeds (look for the `✔` after `python@3.12.x Python 3.12.x`). If you'd rather compile Python from source, run `mise settings python.compile=1` before re-installing.

### How to use mise day-to-day

```bash
# Install a new runtime globally (puts shims on PATH, doesn't change project)
mise use -g node@lts
mise use -g python@3.13

# Pin a version for the current project (writes ./.mise.toml)
cd myproj && mise use node@20

# See what's installed and what's active here
mise ls              # installed versions
mise current         # active versions in this directory

# Swap versions temporarily in the current shell
mise shell go@1.22

# Upgrade everything installed
mise upgrade

# Remove a version you don't need
mise uninstall node@18
```

A project `.mise.toml` looks like this — commit it so collaborators get the same runtimes on `cd`:

```toml
[tools]
node = "lts"
python = "3.12"
```

mise also manages **env vars** and **tasks** per project — see `mise set KEY=value` and `mise tasks`. Worth a read of [the mise docs](https://mise.jdx.dev/getting-started.html) once you've used the basics.

### Tools installed through mise

After the runtimes, the module offers a set of standalone tools. mise pulls prebuilt release binaries, but `wormhole` and `azure-cli` install through `uvx`. There are no extra apt repos and no root; each is pinned (see above). Prompts mirror the runtimes: the everyday tools default to yes, the extra tools (terraform, databricks, azure-cli, poetry) sit behind a "Show extra tools?" prompt. Override with `MISE_TOOLS="lazygit,terraform"`; setting it replaces the prompts entirely, so list every tool you want.

| Tool | `MISE_TOOLS` key | Prompted by default | Why |
|---|---|---|---|
| [`lazygit`](https://github.com/jesseduffield/lazygit) | `lazygit` | **yes** | Terminal UI for git: staging hunks, interactive rebase, branch juggling. |
| [`yq`](https://github.com/mikefarah/yq) | `yq` | **yes** | jq for YAML, TOML and XML (`yq '.jobs' ci.yml`). |
| [`pre-commit`](https://pre-commit.com/) | `pre-commit` | **yes** | Git hook manager; `pre-commit install` in a repo with a `.pre-commit-config.yaml`. |
| [`glow`](https://github.com/charmbracelet/glow) | `glow` | **yes** | Renders markdown in the terminal (`glow README.md`). |
| [`wormhole`](https://github.com/magic-wormhole/magic-wormhole) | `magic-wormhole` | **yes** | Sends files between machines with a one-time code. Needs `uv`: the module skips it with a warning if you declined `uv`. |
| [`terraform`](https://github.com/hashicorp/terraform) | `terraform` | on request | Infrastructure as code. |
| [Databricks CLI](https://github.com/databricks/cli) (`databricks`) | `databricks` | on request | Workspaces, jobs, bundles. |
| [Azure CLI](https://learn.microsoft.com/cli/azure/) (`az`) | `azure-cli` | on request | Also installs the `azure-devops` extension (`az devops`, `az repos`, `az pipelines`, `az boards`). mise's only Linux backend for it is a pipx/uvx Python install, so it needs `uv` (the module skips it with a warning if you declined uv) and is slower than the rest. |
| [`poetry`](https://python-poetry.org/) | `poetry` | on request | For repos that use Poetry; uv is the default. |

`bat` (the `cat` replacement) is not here: it comes from apt in `20-cli-modern`.

### mise + uv — who does what

Also optional (prompted during install, installed through mise): [`uv`](https://github.com/astral-sh/uv) — Astral's ultra-fast Python package/project/env manager (Rust-built). It's *complementary* to mise, not a replacement. Think of it this way:

| Concern                           | Tool    |
|-----------------------------------|---------|
| **Which Python interpreter** is on `$PATH` (3.11 vs 3.12 vs 3.13, per-project) | mise |
| **Per-project venv** + `pyproject.toml` / `uv.lock` | uv  |
| **Installing packages** (replaces `pip install`, much faster) | uv  |
| **Running tools in isolated envs** (like `pipx`) | `uvx` (ships with uv) |
| **System-wide Python** for ad-hoc scripting | system `python3` from apt |

Typical flow in a new Python project:

```bash
cd myproj
mise use python@3.12        # pin the interpreter version for this project
uv init                     # creates pyproject.toml + .python-version
uv add httpx pydantic       # dependency + lockfile + venv in one step
uv run python app.py        # runs inside the project venv
uvx ruff check .            # runs ruff in a throwaway env — no install needed
```

Nothing activates the venv on `cd`. Run project commands through `uv run` (or `poetry run`), which always uses the project's own `.venv`; an activated venv stays on PATH after you switch worktrees and quietly runs the wrong environment. `40-mise` also sets `require-virtualenv = true` in `~/.config/pip/pip.conf`, so a bare `pip install` fails instead of landing in mise's global Python; use `uv add` or `uv tool install` instead.

uv *can* download its own Python builds if you skip the `mise use python@...` step; both approaches work. Using mise for the interpreter keeps the version-manager story consistent across Python / Node / Go / etc., which is why this installer prompts for both.

---

## Module `50-claude-code` — Claude Code CLI + dotfiles *(user)*

| Item | Purpose |
|---|---|
| `claude` (native installer → `~/.local/bin/claude`) | Anthropic's official coding agent for the terminal. Standalone binary pinned to a version and checked against its sha256, with a symlink in `~/.local/bin` to the file in `~/.local/share/claude/versions`. No Node dependency, independent of any mise-managed runtime. |
| `~/.claude/settings.json` | User-global Claude Code settings with your chosen permission mode (`auto` / `acceptEdits` / `default` / `plan`). Also pins `model=opus`, `advisorModel=opus`, `effortLevel=high`; denies Read and Edit under `/mnt` via `permissions.deny` so Claude can't reach into the Windows filesystem by accident; leaves Claude's sandbox off, because it blocked `gh`, package installs and herdr's socket in normal work; enables `prefersReducedMotion` and the `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` env flag; sets `CLAUDE_CODE_TMPDIR` and `TMPDIR` to `~/.cache/claude-tmp`, because Ubuntu mounts `/tmp` in RAM and agents build test environments in their scratch folders. Workshop reads the same setting for the checks it runs. A user `tmpfiles.d` rule deletes files in that folder untouched for a week, through `systemd-tmpfiles-clean.timer`. Edit the rendered file (or `claude/settings.json.tmpl` before install) to opt out. |
| `my-claude` plugin (optional, default yes) | Adds the [`my-agent-skills`](https://github.com/artislismanis/my-agent-skills) marketplace and installs `my-claude`, which carries the user-global rules. Run `/my-claude:set-up` in a Claude session to install them into `~/.claude/rules/my-claude/` and seed a machine-local `~/.claude/CLAUDE.md`. `CLAUDE_MY_CLAUDE=0` skips it. |
| `~/.claude/scripts/statusline.sh` | Custom statusline wired into Claude's TUI. Shows `[model]`, context-window %, total in/out tokens, and 5-hour rate-limit % with reset countdown. Reads the JSON payload Claude pipes in on stdin via `jq` — needs `jq` on `$PATH` (`10-apt-core` installs it; `--claude` warns if missing). Shows the 5-hour and 7-day usage windows with the time left on each, and saves them to `~/.local/state/claude-usage.json` for tools that pace their work. |
| `~/.claude/mcp.example.json` | Example MCP (Model Context Protocol) server config you can copy to `mcp.json` and fill in. Includes a `_github` entry that fetches its token from `gh auth token` at spawn time. |

Re-runs preserve any existing file, so edits to your settings are safe.

---

## Modules `52-workflow-tools`, `54-herdr`, `55-workshop` — worktrees, review and herdr *(user, optional)*

In the `ai` and `full` presets, or pass `--workshop`, which adds what it needs.

| Item | Purpose |
|---|---|
| [`herdr`](https://github.com/herdrdev/herdr) | Terminal workspace for coding agents: workspaces, panes, agent state. Release binary in `~/.local/bin`, pinned with its sha256. herdr-workshop's config turns off its self-update, so the pin is the only thing that moves it. |
| [`worktrunk`](https://worktrunk.dev/) (`wt`, `git-wt`) | Git worktrees for parallel agent work. Release binary in `~/.local/bin`, pinned with its sha256. Shell integration in a `wsl-starter:worktrunk` rc-block lets `wt switch` change directory. |
| [`hunk`](https://github.com/modem-dev/hunk) | Terminal diff and code review. Release directory in `~/.local/share/hunkdiff-linux-x64` (its bundled agent skills sit next to the binary), symlinked into `~/.local/bin`, pinned with its sha256. |
| [`gh-stack`](https://github.com/github/gh-stack) | GitHub's native [stacked PRs](https://docs.github.com/en/pull-requests/get-started/about-stacked-prs) as `gh stack`. A gh extension pinned to a release and checked against its sha256 after install; needs gh (from `--dev`). Its agent skill goes to `~/.claude/skills/gh-stack/` from the source archive of the same tag, checked against its sha256. Neither needs a GitHub login to install. |
| [`herdr-workshop`](https://github.com/artislismanis/herdr-workshop) | Cloned to `~/.local/share/herdr-workshop`, checked out at a pinned commit, then its `install.sh` runs: a marked block at the top of `~/.config/worktrunk/config.toml` (worktrees at `~/.herdr/worktrees/<repo>/<branch>`, a setup hook, a default-branch sync hook, `wt rm`). Its README has the details. Also installs worktrunk's Claude plugin from the `my-agent-skills` marketplace when Claude Code is present. |

Why plain binaries rather than mise tools: herdr, its popups and git hooks don't always start from a shell that ran `mise activate`, so tools they call must resolve from `~/.local/bin` alone. `.github/bump-binaries.sh` (run by the bump workflow) moves each pin and recomputes its checksum.

---

## Module `60-logins` — logins and git identity *(user, re-runnable)*

Pass `--logins`, or use a preset, which includes it (except `wsl`). For each installed tool it checks whether you're logged in and offers the login only if you aren't. A re-run lists what's still missing, so it doubles as a "what's left" check.

| Tool | Done when | Login |
|---|---|---|
| gh | `gh auth status` passes | `gh auth login` |
| git identity | global `user.name` and `user.email` set | Asks, defaulting to your GitHub name and `<id>+<login>@users.noreply.github.com` (keeps your real address out of commits) |
| Claude Code | `claude auth status` says logged in | `claude auth login`; then `/my-claude:set-up` in a session if the plugin is installed |
| atuin (optional, default no) | `atuin status` passes | `atuin login` (history sync between machines) |
| az | `az account show` passes | `az login --use-device-code` |
| databricks | `~/.databrickscfg` exists | `databricks auth login` |
| Tailscale | `tailscale status` passes | `sudo tailscale up --ssh` |

Under `--non-interactive` it runs no logins and only reports. Git identity is then written only from `WSL_GIT_NAME` and `WSL_GIT_EMAIL`.

---

## Module `99-cleanup` — tidy-up *(root)*

`apt-get autoremove -y && apt-get clean` to shed orphaned packages and cached `.deb` files, then prints a next-steps banner.

---

## Not installed — by design

- **No editor** beyond `nano`. Install your preferred one separately (`apt install vim`, `mise use -g neovim`, VS Code Remote-WSL from Windows, etc.).
- **No desktop / X / Wayland stack.** This is a headless dev image.
- **No container orchestrator.** Docker and Podman are available (modules 25/26); k3s/k8s/nerdctl are not — add a module if you need them.
- **No dotfile manager** (chezmoi, yadm, stow). The installer writes into plain `~/.bashrc` / `~/.zshrc` so you can layer any dotfile system on top.
