#!/usr/bin/env bash
# GitHub Actions, Linux x86_64. Update the release and digest together after
# checking the archive against the MystenLabs/sui release asset (513667636).
set -euo pipefail

release=mainnet-v1.77.2
sha256=07456cf6bad1244973c3a9507f84a8b35857dc0316016b66c73aeebc61f64e94
bin=$(mktemp -d "$RUNNER_TEMP/sui-bin.XXXXXXXX")
cd "$bin"
trap 'rm -f -- sui.tgz' EXIT

curl -fsSL --proto '=https' --retry 2 -o sui.tgz \
    "https://github.com/MystenLabs/sui/releases/download/${release}/sui-${release}-ubuntu-x86_64.tgz"
actual=$(sha256sum sui.tgz)
if [[ ${actual%% *} != "$sha256" ]]; then
    echo "Sui archive checksum mismatch for $release" >&2
    exit 1
fi

tar -xzf sui.tgz ./sui
[[ -f "$bin/sui" && -x "$bin/sui" ]]
printf '%s\n' "$bin" >> "$GITHUB_PATH"
printf 'SUI_BIN=%s/sui\n' "$bin" >> "$GITHUB_ENV"
