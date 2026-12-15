#!/usr/bin/env bash
# Coverage gate for the Blast SUI package.
#
# Every production module must stay at 100.00 except `deposit_receipt`, whose macro-expanded
# Display configuration reports below 100 even though Display creation and the cap handoff
# execute through `vault::create` in the vault tests.
set -euo pipefail

package_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

sui move test --path "$package_dir" --coverage
coverage_summary="$(sui move coverage --path "$package_dir" summary)"
printf '%s\n' "$coverage_summary"

require_module() {
  if ! grep -A1 "::$1\$" <<<"$coverage_summary" | grep -Fq '100.00'; then
    printf 'Expected 100.00%% coverage for module %s.\n' "$1" >&2
    exit 1
  fi
}

for module in blast_events events blast_sui_domain blast_sui_package blast_sui \
  fun_sui math custody vault; do
  require_module "$module"
done

total="$(grep -oE '% Move Coverage: [0-9]+\.[0-9]+' <<<"$coverage_summary" | grep -oE '[0-9]+\.[0-9]+')"
if ! awk -v t="$total" 'BEGIN { exit (t >= 97.00) ? 0 : 1 }'; then
  printf 'Expected at least 97.00%% total Move coverage, got %s.\n' "$total" >&2
  exit 1
fi
