#!/usr/bin/env bash
# Prints a digest of this package's source: sha256 over Move.toml and every sources/*.move, each
# preceded by its path. A publication record carries it as `sourceDigest`. With --code, whole-line
# `//` comments in the Move files count as blank lines, so a corrected comment keeps the digest while
# any change to code, to the manifest or to a line number alters it. A record carries that one as
# `codeDigest`.
set -euo pipefail

filter=cat
if [[ "${1:-}" == "--code" ]]; then
  filter="sed -E s|^[[:space:]]*//.*$||"
  shift
fi
package_dir="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -d' ' -f1
  else
    shasum -a 256 | cut -d' ' -f1
  fi
}

digest="$(
  cd "$package_dir"
  {
    printf 'Move.toml\n'
    cat Move.toml
    find sources -type f -name '*.move' | LC_ALL=C sort | while IFS= read -r file; do
      printf '%s\n' "$file"
      $filter "$file"
    done
  } | sha256
)"

printf 'sha256:%s\n' "$digest"
