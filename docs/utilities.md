# Utility contracts

- [Blast OTC](../sui/utilities/otc/README.md) settles fixed-price sales with a maker-approved fee. See the [integration reference](../llms/otc.txt).
- [Blast Orders](../sui/utilities/orders/README.md) escrows limit, take-profit, stop-loss, trailing-stop and DCA orders that a Blast keeper fills above an owner-signed floor. See the [integration reference](../llms/orders.txt).
- [Vesting](../sui/utilities/vesting/README.md) supports stepped-linear and checkpoint schedules. Its [mainnet record](../deployments/sui/mainnet/2026-09-24-vesting.json) preserves publication and immutability evidence.

## Vesting dependency

Pin the imported vesting package with its publication metadata.

```toml
[dependencies]
blast_fun_vesting = { git = "https://github.com/interest-protocol/blast-v2-contracts.git", subdir = "sui/vesting", rev = "c72846e69e552f523b0fee110ff713de605081a5" }
```

Build for mainnet so Sui resolves `Published.toml` to the immutable vesting package. Existing consumers pinned to utility commit
`63b6cf86c0e1a74f699610fe182b1de8d8789a14` can change just the repository URL:
that commit is preserved in this repository's imported history. The old repository has been removed; its URLs no longer resolve.

## Published-source verification

Later style changes moved source lines used by `#[error]` abort codes. Current
source therefore must not be presented as byte-for-byte publication source.
The original commit is retained: use `e1a7c62` for vesting. Create a
separate checkout at that commit and run `sui client verify-source sui/vesting` there with Sui CLI `1.77.2`.
Historical records use the current repository URL for retrieval and retain the
original repository name in `original_repository`. Commit IDs, source hashes,
publication identities and working-tree qualifications are unchanged.

For an older checkout that still pins the removed Git remote, change its dependency
URL to this repository while retaining the exact revision. To preserve a shared
checkout's files, Git can redirect that exact old repository prefix instead:

```sh
git config --global --add url.https://github.com/interest-protocol/blast-v2-contracts.insteadOf https://github.com/interest-protocol/blast-util-contracts
```

This is a local compatibility setting for retained branches; new manifests must
use the consolidated repository or same-repository local paths.

## Development and licensing

Run `sui move test --path sui/utilities/<package>` and that package's
`scripts/check_coverage.sh`.

The imported packages, documentation, vectors, and release records remain
MIT-licensed. Each package carries the original license notice.
[ADR 0135](decisions/0135-utility-contracts-consolidation.md) records the move
and the exact imported paths.
