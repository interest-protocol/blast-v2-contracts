#!/usr/bin/env bash
# Runs the pinned-toolchain gate for the Boost product tags.
set -euo pipefail

package_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
module="$package_dir/sources/blast_boosts_products.move"
publication_script="$package_dir/scripts/publish_immutable.sh"
fail() { printf '%s\n' "$1" >&2; exit 1; }

# The package names the inner type of every Boost coin. It must stay a list of
# empty tags that nobody can extend after publication.
boundaries() {
  [[ "$(find "$package_dir/sources" -name '*.move' | wc -l)" -eq 1 ]] \
    || fail "The products package declares its tags in one module."
  if sed '/^\/\/ === Test-Only Functions ===/,$d' "$module" \
    | grep -E '^(public(\(package\))?|entry|fun) .*fun |^fun ' | grep -v '^fun init(' >/dev/null; then
    fail "The products package must declare no production function besides init."
  fi
  if sed '/^\/\/ === Test-Only Functions ===/,$d' "$module" \
    | grep -E '^public struct' | grep -vE '^public struct (BLAST_BOOSTS_PRODUCTS\(\) has drop;|[A-Z0-9]+_(BULL|BEAR)_[0-9]+X \{\})$' >/dev/null; then
    fail "A product tag is an empty struct named <TICKER>_<SIDE>_<LEVERAGE> with no abilities."
  fi
  grep -q -- '--publish "$package_dir"' "$publication_script" \
    && grep -q -- '--move-call 0x2::package::make_immutable products_upgrade_cap' "$publication_script" \
    || fail "Products publication must atomically consume the returned UpgradeCap."
  if grep -qE -- 'transfer-objects|public_transfer|transfer::' "$publication_script"; then
    fail "Products publication must never transfer its UpgradeCap."
  fi
  bash "$package_dir/../core/scripts/check_published_source.sh" "$package_dir"
  printf '%s\n' "Products source boundaries: OK"
}

case "${1:-all}" in
  build)
    sui move build --path "$package_dir" --build-env mainnet
    ;;
  lint)
    sui move lint --path "$package_dir" --build-env mainnet --warnings-are-errors
    ;;
  test)
    shift || true
    sui move test --path "$package_dir" --build-env mainnet --lint --warnings-are-errors "$@"
    ;;
  boundaries)
    boundaries
    ;;
  all)
    boundaries
    sui move build --path "$package_dir" --build-env mainnet
    sui move lint --path "$package_dir" --build-env mainnet --warnings-are-errors
    sui move test --path "$package_dir" --build-env mainnet --lint --warnings-are-errors
    ;;
  *)
    printf 'usage: %s [build|lint|test [filter]|boundaries|all]\n' "$0" >&2
    exit 2
    ;;
esac
