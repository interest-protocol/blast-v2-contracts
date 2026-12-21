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
- `activate_upgrade` advances the version by one. It takes the package's pinned witness and a compiled
  version, so only the package's own bytecode can call it, and it aborts unless that version is the
  stored one plus one. It also needs `UpgradeAdmin<OTW>`, so a stranger cannot choose when a release goes
  live or split a release that must switch together.
- It aborts once the package is immutable, so a forgotten candidate cannot replace final code.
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

Blast SUI additionally pins the active package ID in its unpublished vault layout.
Creation checks the original publication. Each native upgrade defines a fresh marker, including
repairs that target the same logical version. The marker's defining ID must equal the sealed
cap's latest package at activation. The vault records it atomically with the version change.
Every subsequent vault mutation checks both. A new marker per native upgrade is essential
because Sui preserves a type's defining ID across compatible upgrades. Release tooling must
reject marker reuse before authorization. This leaves the shared admin ABI unchanged.

For other products activation proves only the next version number. A rejected build that compiled a
higher number can activate once the version reaches one below it. Activate only the reviewed package ID.

## Verification

Unit tests cover the next, kept and skipped versions, a foreign witness, a repair after a wrong build, and
activation after immutability. A native upgrade test commits, checks the old version, activates, and
rejects a second activation.
