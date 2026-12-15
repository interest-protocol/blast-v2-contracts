# 0144: Robinhood Chain token authority and position custody

- Status: accepted
- Date: 2026-12-15

## Context

A graduated Blast V2 coin can have a second market without withdrawing its
original liquidity or giving a Blast operator discretionary issuance power.
A sequence of privileged setup transactions would leave an interval in which
a signer could alter a peer, queue an inbound message or change implementation.

## Decision

Construct a Solady ERC-20 [S], the pinned NTT burning manager and one Wormhole
transceiver [N] in a single transaction on EVM chain 4663. Bind domain 72 to
Sui domain 21 [W]. The configured Sui manager and emitter must be distinct.
Use two ERC-1967 proxies [O] with the token as final owner and pauser. The
token has no capability to call administrative methods. Only the manager
changes supply. Holders explicitly approve spending, including Permit2.

Use the Blast V2 issuance ceiling from `sui/launch/launchpad/sources/launch/launch_ticket.move`
and `lib/constants.move` in that package. Supply starts at zero and cannot
exceed one billion whole tokens. Supported precision ranges from one to ten
decimals. The caller must verify the exact original coin, supply, type hash,
decimals, manager and emitter before deployment. Name and symbol are snapshots
bounded to 256 and 64 bytes to leave room for constructor arguments.

Use matching replenishing NTT limits and reject limits with unrepresentable
dust. Record the route in `MarketCreated`. The receipt contract holds the
position NFT permanently. It cannot approve transfers or collect fees [U].
A market event alone confers no authority to settle a donation campaign.

## Alternatives considered

A separate administrator could correct configuration mistakes but could also
redirect future issuance. A managed LP position could compound fees but would
need a separate authorization and accounting design.

## Consequences

The route cannot be paused, redirected or upgraded by Blast. ERC-20 transfer
restrictions reject the zero address, token and direct manager deposits. Reject
these recipient addresses on Sui before locking assets. Queue cancellation
restores the original sender's balance. The external bridge remains dependent
on Guardians, Core governance, relaying and Sui custody. This decision covers
EVM source only. It authorizes no release, deployment or campaign.

## Verification

- P1 assumes the linked NTT code and dependencies implement the audited route
  policy. Compare every linked library and proxy implementation to the build.
  Reject a nonempty route, alternate authority or unverified deployment.
  Test peer and upgrade rejection, dust rollback, queue recovery and replay.
- P2 assumes the [Robinhood endpoints](https://docs.robinhood.com/chain/connecting/),
  [Wormhole finality setting](https://wormhole.com/docs/reference/consistency-levels/)
  and [Uniswap deployment](https://developers.uniswap.org/deployments) match
  the pinned configuration. Check chain IDs, Core implementation and message
  receipts, position manager runtime, NFT custody and failed withdrawal on a
  fresh fork and again at release.
- P3 requires returning the original Sui coin even after metadata changes.
  The upstream manager reads legacy metadata. A Unicode icon can break its
  ASCII conversion. For new Blast routes use the [Currency-native NTT patch](../../sui/bridge/robinhood/README.md).
  Read precision directly from the typed registry object. Use that object's ID
  for both outbound transfers and the transceiver announcement. Both identify
  the manager by its state object ID, distinct from its package ID. This changes
  the Sui ABI and token identifier. Never mix a legacy route with this one.
  Block activation until the clients, relayers and accountant accept those
  identities and an authenticated round trip including the edit proves release.

## Sources

| Ref | Repository | Commit | Paths |
| --- | --- | --- | --- |
| S | Vectorized/solady | ca783f241435e5c4662b0175a1fae58f8cf7e3c5 | src/tokens/ERC20.sol, src/utils/LibRLP.sol |
| N | wormhole-foundation/native-token-transfers | 5e56c0a0bfce0b3705cc2c1beaffca83dfec5341 | evm/src/NttManager/NttManager.sol, evm/src/NttManager/ManagerBase.sol, evm/src/Transceiver/WormholeTransceiver/WormholeTransceiverState.sol, sui/packages/ntt/sources/ntt.move |
| W | wormhole-foundation/wormhole-sdk-ts | 9008e5cd24262c34a5884fbc9c47621901d29691 | core/base/src/constants/contracts/core.ts, core/base/src/constants/chains.ts |
| O | OpenZeppelin/openzeppelin-contracts | 0457042d93d9dfd760dbaa06a4d2f1216fdbe297 | contracts/proxy/ERC1967/ERC1967Proxy.sol |
| U | Uniswap/v3-periphery | 24ccf014fe7f81d74a14c1689d6fdf123f280e45 | contracts/NonfungiblePositionManager.sol |
