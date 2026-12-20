# Review instructions

Failure here means a machine left broken, or a change nobody can undo. That is always Important.

- Each write to the system needs a `# ROLLBACK=` line that undoes that exact path. The lint checks for one line, not for each path.
- `--dry-run` changes nothing. Check that each new change goes through `run` or a guarded helper.
- A module must be safe to run twice. Look for an append with no marker block, or a write with no check first.
- The last line of a function or a loop must not be `[ test ] && cmd`, as `set -e` then stops with no message.
- A download needs a pinned version and a checksum of the file that gets installed. A full git commit, or a note in the module that says why there is no checksum, also counts. Flag a fetch of `latest`, `master` or `main`, and a download piped into a shell.
- A claim about behaviour needs a file and a line as proof.
- If a bug is part of a pattern, say so, so each case gets fixed.
- Skip pinned version bumps and anything that `./lint.sh` checks.
- Style and naming are a Nit. Report five of those at most.
