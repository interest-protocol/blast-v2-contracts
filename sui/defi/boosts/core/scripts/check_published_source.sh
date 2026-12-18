#!/usr/bin/env bash
# Ties an immutable Boosts package to the source that was published.
# Every Published.toml entry must name a deployment record that carries a
# sourceDigest equal to this source, as the blast_admin gate requires. An
# immutable package cannot be corrected, so any mismatch means a new lineage.
# Usage: check_published_source.sh [package directory, default this core]
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
package_dir="$(cd "${1:-$script_dir/..}" && pwd)"
repository_dir="$(cd "$script_dir/../../../../.." && pwd)"
deployments_dir="${BLAST_DEPLOYMENTS_DIR:-$repository_dir/deployments}"
published_manifest="$package_dir/Published.toml"
source_digest="$(bash "$repository_dir/sui/governance/admin/scripts/source_digest.sh" "$package_dir")"

grep -q '^published-at' "$published_manifest" 2>/dev/null || { printf 'Not published. Source digest: %s\n' "$source_digest"; exit 0; }

python3 - "$published_manifest" "$deployments_dir" "$source_digest" <<'PY'
import json, pathlib, sys

manifest, deployments, digest = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]

environment, entries = None, []
for line in manifest.read_text().splitlines():
    line = line.strip()
    if line.startswith("[published.") and line.endswith("]"):
        environment = line[len("[published."):-1]
    elif environment and line.startswith("published-at"):
        entries.append((environment, line.split("=", 1)[1].strip().strip('"').lower()))


def packages(node):
    if isinstance(node, dict):
        if "packageId" in node:
            yield node
        node = list(node.values())
    if isinstance(node, list):
        for value in node:
            yield from packages(value)


for environment, address in entries:
    recorded = {
        package["sourceDigest"]
        for record in sorted((deployments / "sui" / environment).glob("*.json"))
        for package in packages(json.loads(record.read_text()))
        if str(package["packageId"]).lower() == address and package.get("sourceDigest")
    }
    if not recorded:
        sys.exit(
            f"Published.toml names {address} on {environment} but no deployments/sui/{environment} record carries "
            "it with a sourceDigest; record the publication (deployments/README.md) or remove the stale entry."
        )
    if recorded != {digest}:
        sys.exit(
            f"Published.toml names {address} on {environment}, recorded as {sorted(recorded)}, but this source is "
            f"{digest}; an immutable package cannot be upgraded, so remove the stale entry and publish a new lineage."
        )
PY
printf 'Published source matches its record. Source digest: %s\n' "$source_digest"
