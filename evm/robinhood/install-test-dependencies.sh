#!/usr/bin/env bash
# Keep NTT's OpenZeppelin version separate from the token's v5 dependencies.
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
  if [[ "$(git -C "$dir" rev-parse HEAD)" != "$commit" ]]; then
    echo "Unexpected dependency revision in $dir" >&2
    exit 1
  fi
}

checkout_pin OpenZeppelin/openzeppelin-contracts lib/openzeppelin-contracts c64a1edb67b6e3f4a15cca8909c9482ad33a02b0
checkout_pin wormhole-foundation/native-token-transfers lib/ntt 5e56c0a0bfce0b3705cc2c1beaffca83dfec5341
git -C lib/ntt submodule update --init --depth 1 -- evm/lib
git -C lib/ntt/evm/lib/forge-std submodule update --init --depth 1 -- lib/ds-test
