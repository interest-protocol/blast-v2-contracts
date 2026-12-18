#!/usr/bin/env bash
# Self-tests the published-source gate against missing, stale and matching records.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="$script_dir/check_published_source.sh"
digest_tool="$script_dir/../../../../governance/admin/scripts/source_digest.sh"
case_dir="$(mktemp -d)"
trap 'rm -rf -- "$case_dir"' EXIT
export BLAST_DEPLOYMENTS_DIR="$case_dir/deployments"

fail() { printf '%s\n' "$1" >&2; exit 1; }
expect() {
  local outcome=accepted
  bash "$checker" "$case_dir" >/dev/null 2>&1 || outcome=rejected
  [[ "$outcome" == "$1" ]] || fail "Published-source gate $outcome: $2"
}
record() {
  printf '{"packages":{"core":{"packageId":"0x1"%s}}}\n' "$1" > "$BLAST_DEPLOYMENTS_DIR/sui/mainnet/record.json"
}

mkdir -p "$case_dir/sources" "$BLAST_DEPLOYMENTS_DIR/sui/mainnet"
printf '[package]\nname = "example"\n' > "$case_dir/Move.toml"
printf 'module example::example;\n' > "$case_dir/sources/example.move"
digest="$(bash "$digest_tool" "$case_dir")"

expect accepted "an unpublished package"
printf '# Comment only\n' > "$case_dir/Published.toml"
expect accepted "a manifest with no entry"
printf '[published.mainnet]\npublished-at = "0x1"\n' > "$case_dir/Published.toml"
expect rejected "an entry no record carries"
record ''
expect rejected "a record without a source digest"
record ',"sourceDigest":"sha256:0"'
expect rejected "a record of another source"
record ",\"sourceDigest\":\"$digest\""
expect accepted "a record of this source"
printf '// changed\n' >> "$case_dir/sources/example.move"
expect rejected "source changed after publication"

printf '%s\n' "Published-source gate self-tests: OK"
