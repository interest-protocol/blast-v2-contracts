# 0149: Upgrades activate from the new bytecode

- Status: proposed
- Date: 2026-12-17

## Context

`blast_admin::package_admin::commit_upgrade_and_advance` raised a package's shared version in the call
that committed its upgrade, without reading the new bytecode. A release that did not compile the next
version closed every version-gated call, in the old and the new code, for the whole 48-hour notice of a
repair. In Blast SUI that includes both redemptions. The audit reported it (96f37da2, 2bef92f2).

## Decision

- `commit_upgrade` commits the receipt and leaves the version alone, so the old bytecode keeps serving.
- `activate_upgrade` requires the package's pinned witness and a compiled version strictly greater
  than the stored version. It stores the compiled number and emits both values. Ordinary calls still
  require exact equality. It also needs `UpgradeAdmin<OTW>`, so a stranger cannot choose when a release goes
  live or split a release that must switch together.
- It aborts once the package is immutable, so a forgotten candidate cannot replace final code.
- Activation records the `UpgradeCap` version in a dynamic field of `PackageVersion`, and `make_immutable`
  aborts while a commit is newer than that record, because the release could then never activate.
  `waive_activation` lets the `UpgradeAdmin` give up a rejected release. The compiled number is no
  substitute, because a repair can skip numbers.
- The launchpad, presale, vault, migrators, Blast SUI and Orders each ship a thin `activate_upgrade` that
  passes `constants::version!()`. The Boosts adapter keeps its own generation and calls only `commit_upgrade`.
- `commit_upgrade_and_advance` keeps its ABI, is deprecated and always aborts.

## Alternatives considered

- Only check the version in release tooling. It depends on somebody running it. The tool stays, because it
  finds a wrong build before the notice instead of after it.
- Let anyone activate. It would save a signature and lose control of the cutover.

## Consequences

`blast_admin` needs an upgrade before the products, and they must link it. Its version 1 stays callable,
so an `UpgradeAdmin` who calls the old commit at the old package ID still skips the check; tools must use
the new ID.

An upgrade takes a second transaction. In return several packages can commit at different times and
activate together, so a vault upgrade no longer closes migrations and fee collection while the migrators
relink.

If version 2 was committed and rejected while 1 is active, a repair can activate 3 directly.
Reusing 2 would let both builds serve. The number alone cannot identify a package. A build with
the live number could serve immediately after commit. Run the release check before scheduling
and execution, record every committed ID and number, and activate only the reviewed ID.

## Verification

Unit tests cover normal activation, unchanged and lower numbers, skipped releases, a foreign witness, a repair after a wrong build, and
activation after immutability. A native upgrade test commits, checks the old version, activates, and
rejects a second activation.
