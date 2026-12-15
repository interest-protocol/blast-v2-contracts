# 0145. OTC settlement and fee authority

- Status: accepted
- Date: 2026-12-15

## Context

An agreed block sale needs a fixed price, an optional named buyer and a
deadline. A client-side fee can be skipped by calling settlement directly.
Negotiation and matching require no custody.

## Decision

Publish a distinct OTC package. Use the existing Blast ACL and core FeeAdmin
role. Snapshot the maker-approved rate on creation. Charge the seller 50 bps
initially, capped at 100 bps, and pay the Blast multisig in SUI or native USDC.
Carry fractional fee units between fills of the same offer. Reject fills
that strand a balance below the maker's minimum. Every minimum must pay at
least two atomic units so a fee carry cannot consume all proceeds.

The publication transaction transfers the compatible UpgradeCap directly to
the Blast multisig. This gives it upgrade authority without a timelock.
There is no new administrator cap or Publisher. A shared policy gates creation,
settlement and rate changes by generation. A future behavioral upgrade must
provide a multisig-authorized transition to the next compiled generation and
test outstanding offers before activation. Cancellation only returns escrow
to its maker and stays open across generations.

## Alternatives considered

Per-fill fee truncation would let small fills avoid fees. A separate admin key
would duplicate the existing revocation mechanism.

## Consequences

The multisig must protect its upgrade authority. The fee cap binds current
code. A package upgrade could change it. Coin issuers can restrict transfers,
including refunds. Clients must check asset identity and explain this risk.
The package uses a new type origin and event stream. No offers migrate.
