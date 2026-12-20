#!/usr/bin/env bash
# Rewrite the release-binary and commit pins in a module:
#   <NAME>_VERSION=<ver>  # bump: github:<owner/repo> <asset>
#   <NAME>_SHA256=<sha>                       (the line right after)
#   <NAME>_VERSION=<ver>  # bump: raw:<owner/repo> <path>   (a file at the tag)
#   <NAME>_VERSION=<ver>  # bump: claude                    (downloads.claude.ai)
# An <asset> or <path> holding {cpu} (x86_64, aarch64), {arch} (x64, arm64) or
# {ver} is filled in. With {cpu} or {arch}, and for claude, two lines follow
# instead of one: <NAME>_SHA256_X64= and <NAME>_SHA256_ARM64=.
#   <NAME>_SHA256=<sha>   # bump: source:<owner/repo>
#   <NAME>_COMMIT=<sha>   # bump: git:<owner/repo>
# A version moves to the repo's latest release and its sha256 is recomputed
# from the downloaded asset; a source sha256 is that release's source archive;
# a commit moves to the default branch's tip.
# Prints "repo: old -> new" per change. Needs gh (GH_TOKEN) and curl.
set -euo pipefail

file="${1:-modules/55-workshop.sh}"
ver_re='^([A-Z_]+)_VERSION=([^ ]+)  # bump: (github|raw):([^ ]+) ([^ ]+)$'
claude_re='^([A-Z_]+)_VERSION=([^ ]+)  # bump: (claude)$'
claude_base="https://downloads.claude.ai/claude-code-releases"
source_re='^([A-Z_]+)_SHA256=([0-9a-f]+)  # bump: source:([^ ]+)$'
commit_re='^([A-Z_]+)_COMMIT=([0-9a-f]+)  # bump: git:([^ ]+)$'

tmp="$(mktemp)"
dl="$(mktemp)"
trap 'rm -f "$tmp" "$dl"' EXIT

sha_of() { curl -fsSL -o "$dl" "$1" && sha256sum "$dl" | cut -d' ' -f1; }

pending=()
while IFS= read -r line; do
  if [ "${#pending[@]}" -gt 0 ]; then
    [[ "$line" == "${pending[0]%%=*}="* ]] || { echo "bump-binaries: expected ${pending[0]%%=*}= after its version" >&2; exit 1; }
    [[ "${pending[0]#*=}" =~ ^[0-9a-f]{64}$ ]] || { echo "bump-binaries: no sha256 for ${pending[0]%%=*}" >&2; exit 1; }
    line="${pending[0]}"
    pending=("${pending[@]:1}")
  elif [[ "$line" =~ $ver_re ]] || [[ "$line" =~ $claude_re ]]; then
    name="${BASH_REMATCH[1]}" cur="${BASH_REMATCH[2]}" kind="${BASH_REMATCH[3]}" repo="${BASH_REMATCH[4]:-}" asset="${BASH_REMATCH[5]:-}"
    if [ "$kind" = claude ]; then
      tag="$(curl -fsSL "$claude_base/latest")"
      new="$tag"
    else
      tag="$(gh api "repos/$repo/releases/latest" --jq .tag_name)"
      new="${tag#v}"
    fi
    if [ "$new" != "$cur" ]; then
      line="${line/"_VERSION=$cur "/"_VERSION=$new "}"
      if [ "$kind" = claude ]; then
        manifest="$(curl -fsSL "$claude_base/$new/manifest.json")"
        for pair in X64:linux-x64 ARM64:linux-arm64; do
          pending+=("${name}_SHA256_${pair%%:*}=$(jq -er ".platforms[\"${pair#*:}\"].checksum" <<<"$manifest")")
        done
      elif [[ "$asset" == *'{cpu}'* || "$asset" == *'{arch}'* ]]; then
        for pair in X64:x86_64:x64 ARM64:aarch64:arm64; do
          IFS=: read -r suffix cpu arch <<<"$pair"
          fname="${asset//\{cpu\}/$cpu}"
          fname="${fname//\{arch\}/$arch}"
          fname="${fname//\{ver\}/$new}"
          pending+=("${name}_SHA256_$suffix=$(sha_of "https://github.com/$repo/releases/download/$tag/$fname")")
        done
      elif [ "$kind" = raw ]; then
        pending+=("${name}_SHA256=$(sha_of "https://raw.githubusercontent.com/$repo/$tag/${asset//\{ver\}/$new}")")
      else
        pending+=("${name}_SHA256=$(sha_of "https://github.com/$repo/releases/download/$tag/${asset//\{ver\}/$new}")")
      fi
      echo "${repo:-claude}: $cur -> $new"
    fi
  elif [[ "$line" =~ $source_re ]]; then
    cur="${BASH_REMATCH[2]}" repo="${BASH_REMATCH[3]}"
    tag="$(gh api "repos/$repo/releases/latest" --jq .tag_name)"
    curl -fsSL -o "$dl" "https://github.com/$repo/archive/refs/tags/$tag.tar.gz"
    new="$(sha256sum "$dl" | cut -d' ' -f1)"
    if [ "$new" != "$cur" ]; then
      line="${line/"_SHA256=$cur "/"_SHA256=$new "}"
      echo "$repo source: ${cur:0:12} -> ${new:0:12}"
    fi
  elif [[ "$line" =~ $commit_re ]]; then
    cur="${BASH_REMATCH[2]}" repo="${BASH_REMATCH[3]}"
    new="$(gh api "repos/$repo/commits/HEAD" --jq .sha)"
    if [ "$new" != "$cur" ]; then
      line="${line/"_COMMIT=$cur "/"_COMMIT=$new "}"
      echo "$repo: ${cur:0:12} -> ${new:0:12}"
    fi
  fi
  printf '%s\n' "$line" >>"$tmp"
done <"$file"

cat "$tmp" >"$file"
