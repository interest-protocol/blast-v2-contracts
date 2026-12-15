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
initially, capped at 100 bps, and pay in the quote coin.
Carry fractional fee units between fills of the same offer. Reject fills
that strand a balance below the maker's minimum. Every minimum must pay at
least two atomic units so a fee carry cannot consume all proceeds.

Start with SUI and native USDC. ListingAdmin manages a bounded list of
original-ID type names on the policy. A type-only link to the native USDC
package lets initialization use the same type identity as listing and settlement.
Removal suspends creation and existing fills. Restoring a quote resumes
unexpired offers. Maker cancellation remains available in either state.

Read the shared Blast treasury at each fill. TreasuryAdmin can schedule a
protocol-wide rotation under the existing delay and cancellation rules.
This keeps the fee destination consistent across Blast products.

The publication transaction transfers the compatible UpgradeCap directly to
the Blast multisig. This gives it upgrade authority without a timelock.
There is no new administrator cap or Publisher. A shared policy gates creation,
settlement and admin changes by generation. A future behavioral upgrade must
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

## Verification

Run the OTC suite against the pinned framework. Check rounding across split
fills, issuer type identity, role revocation, delisting, treasury
rotation and maker recovery. Rehearse
a restricted trade between two wallets. Before binding clients, verify the
published bytecode, dependencies, shared policy and multisig ownership of
the UpgradeCap against mainnet effects.

## Sources

| Reference | Revision and path |
| --- | --- |
| ACL sign-in | [Blast admin](https://github.com/interest-protocol/blast-v2-contracts/blob/af4bbecefc5754a46a57b738b5da8e493f6181b3/sui/governance/admin/sources/blast_acl.move) |
| Treasury | [Blast treasury](https://github.com/interest-protocol/blast-v2-contracts/blob/af4bbecefc5754a46a57b738b5da8e493f6181b3/sui/launch/core/sources/blast_treasury.move) |
| Admin roles | [Blast core](https://github.com/interest-protocol/blast-v2-contracts/blob/af4bbecefc5754a46a57b738b5da8e493f6181b3/sui/launch/core/sources/blast_domain.move) |
| Multisig and native USDC type | [Launch record](https://github.com/interest-protocol/blast-v2-contracts/blob/af4bbecefc5754a46a57b738b5da8e493f6181b3/deployments/sui/mainnet/2026-11-06-canonical-launch-stack.json) |
| Native upgrade authority | [Sui framework](https://github.com/MystenLabs/sui/blob/06734f6ff0af45d8632a14a4dc4b100197f6b1a2/crates/sui-framework/packages/sui-framework/sources/package.move) |
