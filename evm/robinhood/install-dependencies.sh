#!/usr/bin/env bash
# NTT uses its own pinned OpenZeppelin contracts for the ERC-1967 proxies.
set -euo pipefail
cd "$(dirname "$0")"

checkout_pin() {
  local repo="$1" dir="$2" commit="$3"
  if [[ ! -e "$dir" ]]; then
    git init -q "$dir"
    git -C "$dir" remote add origin "https://github.com/$repo.git"
    git -C "$dir" fetch --no-tags --depth=1 origin "$commit"
    git -C "$dir" checkout --quiet --detach FETCH_HEAD
  fi
  if [[ "$(git -C "$dir" rev-parse HEAD)" != "$commit" || -n "$(git -C "$dir" status --porcelain --ignore-submodules=none)" ]]; then
    echo "Unexpected revision or local changes in $dir" >&2
    exit 1
  fi
}

checkout_pin Vectorized/solady lib/solady ca783f241435e5c4662b0175a1fae58f8cf7e3c5
checkout_pin wormhole-foundation/native-token-transfers lib/ntt 5e56c0a0bfce0b3705cc2c1beaffca83dfec5341
git -C lib/ntt submodule update --init --depth 1 -- evm/lib
git -C lib/ntt/evm/lib/forge-std submodule update --init --depth 1 -- lib/ds-test
if [[ -n "$(git -C lib/ntt status --porcelain --ignore-submodules=none)" ]]; then
  echo "Unexpected changes in the pinned Wormhole dependencies" >&2
  exit 1
fi
