#!/usr/bin/env bash
# Build the proposed new lineages without mutating either published tree or its records.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
for package in admin upgrade_cap_manager; do
    mkdir "$package"
    cp -R "$root/sui/governance/$package"/{Move.toml,Move.lock,sources,tests} "$package/"
done
git apply "$root/scripts/fresh-governance.patch"
for package in admin upgrade_cap_manager; do
    (cd "$package" && sui move test --warnings-are-errors)
done
