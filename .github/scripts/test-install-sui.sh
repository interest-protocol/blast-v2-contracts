#!/usr/bin/env bash
# Exercise the real checksum gate with an offline substitute for the download.
set -euo pipefail

export RUNNER_TEMP
RUNNER_TEMP=$(mktemp -d)
trap 'rm -r -- "$RUNNER_TEMP"' EXIT
export GITHUB_PATH="$RUNNER_TEMP/path" GITHUB_ENV="$RUNNER_TEMP/env"

curl() { printf 'unexpected release contents' > sui.tgz; }
tar() { touch "$RUNNER_TEMP/extracted"; return 1; }
export -f curl tar

if bash "$(dirname "$0")/install-sui.sh" 2>"$RUNNER_TEMP/error"; then
    echo "Accepted an unverified Sui archive" >&2
    exit 1
fi
grep -F 'Sui archive checksum mismatch' "$RUNNER_TEMP/error"
[[ ! -e "$RUNNER_TEMP/extracted" && ! -s "$GITHUB_PATH" && ! -s "$GITHUB_ENV" ]]
