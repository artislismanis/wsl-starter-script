---
name: verify
description: Try a changed module for real in a throwaway Ubuntu container before you call it done or commit. Use after editing anything in modules/, lib/ or install.sh, once ./lint.sh and ./tests/tier1/run.sh pass.
---

# verify: try the change in a container

Tier 1 never runs a module. Tier 2/3 does, but only in CI on Windows. This skill is the local try. Never run `bootstrap.sh`, `install.sh` or a module on this machine. Every step below runs in a container that `--rm` deletes.

## Before you start

Run `./lint.sh` and `./tests/tier1/run.sh`. Both must pass.

Check Docker works with `docker info`. Where it fails, stop. Say the module is untried and name the Tier 2/3 scenario that covers it. Never call it done.

Scenarios call a group flag. Find the flag that installs the module in `./install.sh --help`, such as `--dev` for `31-shell-history`. Then run `grep -lE -- "<flag>|<module-name>" tests/tier2-3/scenarios/*.ps1`.

## The steps

Set `MOD` to the changed module. The container mounts the repo read-only, so nothing lands in the worktree. It needs network for `apt` and the pinned downloads. A module that needs a command from an earlier one needs that module run first. Read its `# NEEDS=` header.

**Root module** (`REQUIRES_ROOT=1`), such as `10-apt-core`:

```bash
MOD=10-apt-core
docker run --rm -e MOD="$MOD" -v "$PWD":/src:ro ubuntu:24.04 bash -c '
  apt-get update -qq && apt-get install -y -qq sudo ca-certificates curl >/dev/null
  cp -r /src /work && cd /work
  H() { find /etc -type f -not -name "*.cache" | sort | xargs sha256sum | sha256sum; }
  ./install.sh --module nope; echo "bad name exit: $?"
  ./install.sh --non-interactive --module "$MOD"; echo "run 1 exit: $?"
  a=$(H); ./install.sh --non-interactive --module "$MOD"; echo "run 2 exit: $?"; b=$(H)
  [ "$a" = "$b" ] && echo ETC-SAME || echo ETC-DIFF'
```

**User module** (`REQUIRES_ROOT=0`), such as `31-shell-history`. It runs as `u`. Root must be refused first:

```bash
MOD=31-shell-history
docker run --rm -e MOD="$MOD" -v "$PWD":/src:ro ubuntu:24.04 bash -c '
  apt-get update -qq && apt-get install -y -qq sudo ca-certificates curl >/dev/null
  useradd -m u && cp -r /src /work && chown -R u /work && cd /work
  ./install.sh --module "$MOD"; echo "as root exit: $?"
  su u -c "
    cd /work; touch ~/.bashrc ~/.zshrc
    H() { sha256sum ~/.bashrc ~/.zshrc ~/.local/bin/* 2>/dev/null | sha256sum; }
    ./install.sh --non-interactive --module $MOD; echo run 1 exit: \$?
    a=\$(H); ./install.sh --non-interactive --module $MOD; echo run 2 exit: \$?; b=\$(H)
    [ \"\$a\" = \"\$b\" ] && echo HOME-SAME || echo HOME-DIFF"'
```

## What passes

- Run 1 exits 0.
- Run 2 exits 0 and the log says `already` or skips each step.
- The output says `ETC-SAME` or `HOME-SAME`.
- The bad name exits non-zero with `Unknown module`. A user module run as root exits non-zero with `must run as your non-root user`.

Record these outcomes in the PR description.

## What a container cannot show

Leave these to Tier 2/3 in CI, and name the scenario in `tests/tier2-3/scenarios/`. Never call them proven:

- systemd as PID 1. A layer 4 module installs and enables its unit but nothing starts.
- The reopen flow, which needs `wsl --terminate`.
- Changes to `/etc/wsl.conf` taking effect.
- `is_wsl`, which reads `microsoft` from `/proc/version`. A container on this host may pass it through. Never rely on it.

## When the try finds a gap

Add a test that fails without the fix. Use a bats test in `tests/tier1/` where the check needs no host. Use a Goss file in `tests/tier2-3/goss/` and a scenario where it needs a real image. See `tests/README.md`.
