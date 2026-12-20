#!/usr/bin/env bats
# Supply chain: every mise-installed version is an exact pin, never latest.

load helpers

@test "40-mise pins no tool or runtime to latest" {
  cd "$REPO_ROOT"
  ! grep -nE '@latest|:-latest\}|:-lts\}' modules/40-mise.sh
}

@test "every pinned default is one bump-pins.sh can resolve to a tool" {
  cd "$REPO_ROOT"
  local n
  n="$(grep -cE '\$\{MISE_[A-Z_]+_VERSION:-' modules/40-mise.sh)"
  [ "$n" -gt 0 ]
  # Every pin line names its tool before the @ or carries a `# bump:` spec.
  ! grep -E '\$\{MISE_[A-Z_]+_VERSION:-' modules/40-mise.sh \
    | grep -vE '[^]["@[:space:]]+(\[[^]]*\])?@\$\{MISE_|# bump: '
}

@test "the six installers are pinned: a version or commit, and a sha256 where one can exist" {
  cd "$REPO_ROOT"
  local f=modules/31-shell-history.sh
  grep -qE '^ATUIN_VERSION=[0-9.]+  # bump: github:atuinsh/atuin atuin-\{cpu\}-unknown-linux-musl\.tar\.gz$' $f
  grep -qE '^ATUIN_SHA256_X64=[0-9a-f]{64}$' $f
  grep -qE '^ATUIN_SHA256_ARM64=[0-9a-f]{64}$' $f
  grep -qE '^ZOXIDE_VERSION=[0-9.]+  # bump: github:ajeetdsouza/zoxide [^ ]+$' $f
  grep -qE '^ZOXIDE_SHA256_X64=[0-9a-f]{64}$' $f
  grep -qE '^ZOXIDE_SHA256_ARM64=[0-9a-f]{64}$' $f
  grep -qE '^BASH_PREEXEC_VERSION=[0-9.]+  # bump: raw:rcaloras/bash-preexec bash-preexec\.sh$' $f
  grep -qE '^BASH_PREEXEC_SHA256=[0-9a-f]{64}$' $f
  grep -qE '^MISE_RELEASE_VERSION=[0-9.]+  # bump: github:jdx/mise [^ ]+$' modules/40-mise.sh
  grep -qE '^MISE_RELEASE_SHA256_X64=[0-9a-f]{64}$' modules/40-mise.sh
  grep -qE '^MISE_RELEASE_SHA256_ARM64=[0-9a-f]{64}$' modules/40-mise.sh
  grep -qE '^CLAUDE_VERSION=[0-9.]+  # bump: claude$' modules/50-claude-code.sh
  grep -qE '^CLAUDE_SHA256_X64=[0-9a-f]{64}$' modules/50-claude-code.sh
  grep -qE '^CLAUDE_SHA256_ARM64=[0-9a-f]{64}$' modules/50-claude-code.sh
  grep -qE '^OMZ_COMMIT=[0-9a-f]{40}  # bump: git:ohmyzsh/ohmyzsh$' modules/30-shell-zsh.sh
  grep -q 'no sha256' modules/30-shell-zsh.sh
}

@test "no module fetches a moving ref or pipes a download into a shell" {
  cd "$REPO_ROOT"
  ! grep -nE 'releases/latest|mise\.run|claude\.ai/install\.sh|/(master|main)/' \
    modules/30-shell-zsh.sh modules/31-shell-history.sh modules/40-mise.sh modules/50-claude-code.sh
  ! grep -nE 'curl[^|]*\|[^|]*(sh|bash)' \
    modules/30-shell-zsh.sh modules/31-shell-history.sh modules/40-mise.sh modules/50-claude-code.sh
}

@test "--dry-run prints each pinned version and changes nothing" {
  cd "$REPO_ROOT"
  local stubs="$BATS_TEST_TMPDIR/stubs" m
  mkdir -p "$stubs"
  printf '#!/bin/sh\n' >"$stubs/zsh"
  chmod +x "$stubs/zsh"
  for m in 30-shell-zsh 31-shell-history 40-mise 50-claude-code; do
    PATH="$stubs:/usr/bin:/bin" HOME="$BATS_TEST_TMPDIR" CLAUDE_PERMISSION_MODE=acceptEdits CLAUDE_MY_CLAUDE=0 \
      MISE_LANGUAGES=node MISE_TOOLS=yq NON_INTERACTIVE=1 DRY_RUN=1 run env -u ZSH -u ZSH_CUSTOM bash "modules/$m.sh" </dev/null
    # 40-mise stops after the plan on a box with no mise, as the install never ran.
    [ "$status" -eq 0 ] || [ "$m" = 40-mise ]
    case "$m" in
      30-shell-zsh) echo "$output" | grep -q "Installing oh-my-zsh $(sed -n 's/^OMZ_COMMIT=\(.\{12\}\).*/\1/p' modules/$m.sh)" ;;
      31-shell-history)
        echo "$output" | grep -q "Installing atuin $(sed -n 's/^ATUIN_VERSION=\([^ ]*\).*/\1/p' modules/$m.sh)"
        echo "$output" | grep -q "Installing zoxide $(sed -n 's/^ZOXIDE_VERSION=\([^ ]*\).*/\1/p' modules/$m.sh)" ;;
      40-mise) echo "$output" | grep -q "Installing mise $(sed -n 's/^MISE_RELEASE_VERSION=\([^ ]*\).*/\1/p' modules/$m.sh)" ;;
      50-claude-code) echo "$output" | grep -q "Installing Claude Code $(sed -n 's/^CLAUDE_VERSION=\([^ ]*\).*/\1/p' modules/$m.sh)" ;;
    esac
  done
  [ ! -e "$BATS_TEST_TMPDIR/.local" ]
  [ ! -e "$BATS_TEST_TMPDIR/.oh-my-zsh" ]
}

# A stub curl serves a file whose sha256 differs from the pin.
_stub_curl() {
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  printf '#!/bin/sh\nprintf served >"$3"\n' >"$BATS_TEST_TMPDIR/stubs/curl"
  chmod +x "$BATS_TEST_TMPDIR/stubs/curl"
}

@test "a download with the wrong sha256 is refused and nothing lands" {
  _stub_curl
  local bad
  bad="$(printf %s other | sha256sum | cut -d' ' -f1)"
  PATH="$BATS_TEST_TMPDIR/stubs:$PATH" run bash -c "
    source '$REPO_ROOT/lib/common.sh'; source '$REPO_ROOT/lib/idempotent.sh'
    _install_binary https://example.invalid/claude $bad '$BATS_TEST_TMPDIR/out/claude'
    ! _install_release https://example.invalid/pkg.tar.gz $bad '$BATS_TEST_TMPDIR/out' atuin"
  [ "$status" -ne 0 ] || [ ! -e "$BATS_TEST_TMPDIR/out" ]
  [ ! -e "$BATS_TEST_TMPDIR/out/claude" ]
  [ ! -e "$BATS_TEST_TMPDIR/out/atuin" ]
}

@test "a download with the right sha256 lands at the install path" {
  _stub_curl
  local good
  good="$(printf served | sha256sum | cut -d' ' -f1)"
  PATH="$BATS_TEST_TMPDIR/stubs:$PATH" run bash -c "
    source '$REPO_ROOT/lib/common.sh'; source '$REPO_ROOT/lib/idempotent.sh'
    _install_binary https://example.invalid/claude $good '$BATS_TEST_TMPDIR/out/claude'"
  [ "$status" -eq 0 ]
  [ -x "$BATS_TEST_TMPDIR/out/claude" ]
}

@test "bump-binaries.sh moves per-CPU, raw and claude pins with every sha256" {
  local stubs="$BATS_TEST_TMPDIR/bin" f="$BATS_TEST_TMPDIR/mod.sh" want
  mkdir -p "$stubs"
  printf '#!/usr/bin/env bash\necho v2.0.0\n' >"$stubs/gh"
  # curl [-fsSL] [-o <file>] <url>: latest is a version, the manifest is JSON, any file is its URL.
  cat >"$stubs/curl" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *-o*) printf %s "$4" >"$3" ;;
  */latest) echo 3.1.4 ;;
  *manifest.json) printf '{"platforms":{"linux-x64":{"checksum":"%s"},"linux-arm64":{"checksum":"%s"}}}' "$(printf 'c%.0s' {1..64})" "$(printf 'd%.0s' {1..64})" ;;
esac
STUB
  chmod +x "$stubs/gh" "$stubs/curl"
  cat >"$f" <<'MOD'
A_VERSION=1.0.0  # bump: github:o/a a-{ver}-{cpu}.tgz
A_SHA256_X64=old
A_SHA256_ARM64=old
R_VERSION=1.0.0  # bump: raw:o/r r.sh
R_SHA256=old
CLAUDE_VERSION=3.0.0  # bump: claude
CLAUDE_SHA256_X64=old
CLAUDE_SHA256_ARM64=old
MOD
  PATH="$stubs:$PATH" run "$REPO_ROOT/.github/bump-binaries.sh" "$f"
  [ "$status" -eq 0 ]
  want="$(printf %s https://github.com/o/a/releases/download/v2.0.0/a-2.0.0-x86_64.tgz | sha256sum | cut -d' ' -f1)"
  grep -qx "A_SHA256_X64=$want" "$f"
  want="$(printf %s https://github.com/o/a/releases/download/v2.0.0/a-2.0.0-aarch64.tgz | sha256sum | cut -d' ' -f1)"
  grep -qx "A_SHA256_ARM64=$want" "$f"
  want="$(printf %s https://raw.githubusercontent.com/o/r/v2.0.0/r.sh | sha256sum | cut -d' ' -f1)"
  grep -qx "R_SHA256=$want" "$f"
  grep -qx 'CLAUDE_VERSION=3.1.4  # bump: claude' "$f"
  grep -qx "CLAUDE_SHA256_X64=$(printf 'c%.0s' {1..64})" "$f"
  grep -qx "CLAUDE_SHA256_ARM64=$(printf 'd%.0s' {1..64})" "$f"
  ! grep -q old "$f"
}

@test "bump-binaries.sh refuses a version whose sha256 it could not get" {
  local stubs="$BATS_TEST_TMPDIR/bin" f="$BATS_TEST_TMPDIR/mod.sh"
  mkdir -p "$stubs"
  printf '#!/usr/bin/env bash\necho v2.0.0\n' >"$stubs/gh"
  printf '#!/usr/bin/env bash\nexit 22\n' >"$stubs/curl"
  chmod +x "$stubs/gh" "$stubs/curl"
  printf 'A_VERSION=1.0.0  # bump: github:o/a a.tgz\nA_SHA256=%s\n' "$(printf 'a%.0s' {1..64})" >"$f"
  PATH="$stubs:$PATH" run "$REPO_ROOT/.github/bump-binaries.sh" "$f"
  [ "$status" -ne 0 ]
  grep -q '^A_VERSION=1.0.0' "$f"
}

@test "the docs and REVIEW.md say what the pins cover" {
  cd "$REPO_ROOT"
  sed -n '/^## No hidden remote chains/,/^## Rollback parity/p' docs/explanation/design.md | grep -q 'sha256'
  grep -qi 'pinned version' REVIEW.md
  grep -qi 'checksum' REVIEW.md
}
