# 0143: Community-funded Robinhood Chain markets

- Status: proposed
- Date: 2026-12-15

## Context

A graduated Sui coin needs a second market without withdrawing its existing
liquidity or giving Blast signing keys the ability to issue supply.

## Decision

Use an isolated, single-registry donation package. Establish independent
verification and fixed recipients before accepting donations. Require the
provider to front the position. Reimburse only at the exact target following
attestation. Inventory is a separate operating allocation. Donors receive
no claim, withdrawal or refund, even on failure. Permanently disable package
upgrades before funding. This is a deployment prerequisite.

Lock native coins on Sui. On chain 4663 issue equivalents only via a pinned
NTT burning manager [NTT]. Require its owner and pauser to be the inert
token itself. Accept no privileged route to upgrade, reconfigure or issue
on either side. Use a permanent position receiver with no withdrawal path.

## Alternatives considered

Withdrawing the original LP would impair the source market. A treasury
minter could create unbacked supply. An on-chain proof verifier would reduce
the settlement trust assumption and requires a separately reviewed design.

## Consequences

The independent verifier can lie or withhold settlement. A dishonest provider
and verifier could collude. Addresses alone cannot prove independence.
Inventory is controlled by its recipient. A broken immutable bridge could
strand transfers. Position fees stay locked. No X listing is assured.

## Verification

Require independent review of custodians, package immutability, transaction
ordering, peer, proxy, transceiver, initial state and authority on both
chains. Reject pre-seal queued messages. Test exact funding and replay
rejection. Premise P1 is that the sealed NTT route remains operable. Falsify
with a full round trip, pause and rate-limit recovery tests against pinned
implementations. Premise P2 is that the approved position manager cannot
remove liquidity from receiver custody. Check ownership, approvals, pool,
range, amounts and attempted exits against the deployed bytecode before use.
Block activation while either premise is unverified.

### Metadata compatibility gate

The pinned Sui NTT transfer and redemption paths require legacy
`CoinMetadata` [NTT]. Blast launch coins use `Currency`, and the creator can
edit the icon URL after migration. The framework converts its contents to
ASCII during legacy borrowing [SUI]. A later Unicode URL could block
redemption. Require a reviewed Currency-native adapter or enforce permanent
compatibility at the metadata writer. Test lock, change the icon to a valid
non-ASCII URL, redeem and release before any funding. Checking the current
URL once is insufficient.

## Sources

| Ref | Repository | Commit | Paths |
| --- | --- | --- | --- |
| NTT | wormhole-foundation/native-token-transfers | 5e56c0a0bfce0b3705cc2c1beaffca83dfec5341 | evm/src/NttManager/NttManager.sol, evm/src/NttManager/ManagerBase.sol, evm/src/libraries/PausableOwnable.sol, sui/packages/ntt/sources/ntt.move |
| SUI | MystenLabs/sui | 06734f6ff0af45d8632a14a4dc4b100197f6b1a2 | crates/sui-framework/packages/sui-framework/sources/registries/coin_registry.move |
