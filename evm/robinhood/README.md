# Blast on Robinhood Chain

Start with [RobinhoodMarket](src/RobinhoodMarket.sol). Its constructor creates
a zero-supply [ERC-20](src/RobinhoodCoin.sol), a Wormhole NTT manager and one
Wormhole transceiver in a single transaction. The market address is also the
[permanent receiver](src/PermanentPosition.sol) for the Uniswap V3 position.

**Release status** — Source only. No live market is authorized. Use the
[Currency-native Sui route](../../sui/bridge/robinhood/README.md) to avoid the
legacy icon conversion. Prove the authenticated return path before accepting
donations, buying inventory, deploying a live route or moving tokens.

## Authority and custody

- Anyone can deploy a copy. Accept only the independently verified deployment
  for the original Sui coin. Neither the ticker nor a `MarketCreated` event
  proves that a route is canonical.
- The manager alone can mint and burn. It burns its own balance after pulling
  approved tokens. A cancelled queued transfer can restore that amount once.
  Solady's implicit Permit2 allowance is disabled. Normal ERC-20 approvals
  and signed ERC-2612 permits remain available.
- Both proxies end with the token as owner and pauser. The token has no
  administrative forwarding path. A configuration mistake cannot be repaired
  by the deployer. Wormhole Core has its own governance and trust assumptions.
- Mint the V3 position directly to the market. That address cannot collect
  fees, transfer the NFT, approve a spender or remove liquidity. Verify the
  factory, pair, price, ticks, amounts, position ID, liquidity and owner before
  recognizing a position. Direct NFT mints can skip the receiver callback.

## Build and verification

Run from this directory with Foundry v1.7.1. The installer checks out pinned
Solady and Wormhole sources. NTT supplies its own OpenZeppelin dependencies.

```sh
bash install-dependencies.sh
forge fmt --check src test fork
forge lint src
forge build --sizes --skip test
forge test
FOUNDRY_TEST=fork forge test --fork-url https://rpc.mainnet.chain.robinhood.com --no-storage-caching -vv
```

The fork uses the current Robinhood Chain state and requires no key. For
reproduction with an archive RPC, add `--fork-block-number` with the recorded
block. The test mocks the inbound Guardian verification result. The actual
transceiver, manager, Core publishing call, position manager and router run
on the local fork. No test establishes Sui release or Guardian delivery.

The [Solidity 0.9.0 migration guide](https://docs.soliditylang.org/en/v0.9.0/090-breaking-changes.html)
describes the breaking release. NTT currently requires Solidity below 0.9.0.
The pinned 0.8.39 build uses ABI coder v2, the IR pipeline, Shanghai and one
optimizer run. Keep both deployed code and constructor arguments within EVM
limits. Review [known compiler issues](https://docs.soliditylang.org/en/v0.9.0/bugs.html)
and repeat the fork and size checks whenever a dependency or build setting changes.

## Required deployment evidence

1. Confirm the original type, supply, decimals and migrated vault. Hash the
   UTF-8 fully qualified original Sui type with a lower-case, 64-digit package
   address prefixed by `0x`. Preserve the case of the module and type.
   Verify the Sui locking manager and Wormhole emitter separately.
2. Check both peer identities against the Sui deployment, custody and upgrade
   authorities. Test lock, delivery, mint, trade, return, release and recovery
   with a metadata edit during transit. Reject unsafe receivers before locking.
3. Rebuild and verify the linked NTT `TransceiverStructs` library, constructor
   arguments, manager, transceiver, ERC-1967 slots, token and market. Independently
   check Core's current implementation and Guardian configuration. The proxy
   bytecode hash alone cannot verify the implementation behind it.
4. Use the same nonzero atomic limit in both directions. It must fit the
   original supply and round-trip exactly at eight shared decimals or fewer.
   NTT replenishes capacity over one day and can credit opposite flows.
   Queueing delays delivery and requires separate completion. Pay exactly two
   current Core message fees for initialization and peer registration.
5. Verify the resulting ownership, thresholds, peer, capacity, zero starting
   supply and canonical addresses independently. Reconcile receipts and supply
   on both chains before enabling a campaign. Never treat a transfer sent
   to the manager directly as a bridge request.

See [the authority decision](../../docs/decisions/0144-robinhood-evm.md)
for assumptions and checks.
