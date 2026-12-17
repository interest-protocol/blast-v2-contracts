#!/usr/bin/env bash
# Build the Currency-native Sui NTT route in a new directory. Never publish.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
revision=5e56c0a0bfce0b3705cc2c1beaffca83dfec5341
if [[ ${GITHUB_ACTIONS:-} == true && ${SUI_BIN:-} != /* ]]; then
    echo "CI requires the absolute path to the verified Sui CLI" >&2
    exit 1
fi
sui_bin=${SUI_BIN:-sui}
[[ $("$sui_bin" --version) == "sui 1.77.2-"* ]] || { echo "Use Sui mainnet-v1.77.2" >&2; exit 1; }

# An explicit output directory lets reviewers inspect the exact tested source.
if [[ $# == 1 ]]; then
    mkdir -- "$1"
    work=$(cd "$1" && pwd)
elif [[ $# == 0 ]]; then
    work=$(mktemp -d)
    trap 'rm -r -- "$work"' EXIT
else
    echo "Usage: bash verify.sh [new-directory]" >&2
    exit 1
fi

git -C "$work" init -q
git -C "$work" fetch -q --depth=1 https://github.com/wormhole-foundation/native-token-transfers.git "$revision"
[[ $(git -C "$work" rev-parse FETCH_HEAD) == "$revision" ]]
cd "$work"
git checkout -q FETCH_HEAD -- LICENSE sui/packages/{ntt,ntt_common,wormhole_transceiver}
git apply --index --whitespace=error "$here/currency.patch"
cp "$here/tests/currency_tests.move" sui/packages/ntt/tests/

for package in ntt wormhole_transceiver; do
    path=sui/packages/$package
    cp "$here/locks/$package.lock" "$path/Move.lock"
    "$sui_bin" move build -e mainnet -p "$path"
    cmp "$here/locks/$package.lock" "$path/Move.lock"
done
"$sui_bin" move test -e mainnet -p sui/packages/ntt
cmp "$here/locks/ntt.lock" sui/packages/ntt/Move.lock
mkdir sui/packages/wormhole_transceiver/tests
cp "$here/tests/identity_tests.move" sui/packages/wormhole_transceiver/tests/
"$sui_bin" move test -e mainnet -p sui/packages/wormhole_transceiver
cmp "$here/locks/wormhole_transceiver.lock" sui/packages/wormhole_transceiver/Move.lock
