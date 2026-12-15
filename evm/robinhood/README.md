# Robinhood Chain pilot

Unpublished experiment for direct deployment only. Do not initialize a bridge, accept
deposits or transfer ownership with this draft. There is no recovery path in either
contract. The position locker also freezes all fees. Replace that design before launch
if fees must compound.

## Local checks

From this directory, install the pinned OpenZeppelin and Wormhole sources and run Foundry.

```sh
bash install-test-dependencies.sh
forge test
```

The unit fixture exercises the token boundary. The integration suite runs
Wormhole's NttManager behind the pinned proxy with a simulated transceiver.
It checks manager ownership, duplicate execution and the outbound burn.
Neither fixture authenticates a real inbound message. Never grant fixture
contracts authority outside tests.

### Optional local fork test

Use an archive RPC for Robinhood Chain. This test reads historical state.
It uses no signing key. Run after installing dependencies.

```sh
FOUNDRY_TEST=fork forge test --match-test testForkBuyAndInitiateReturn \
  --fork-url https://rpc.mainnet.chain.robinhood.com \
  --fork-block-number 138495937 --no-storage-caching -vv
```

The test seeds a full-range position using the [deployed Uniswap V3 contracts](https://developers.uniswap.org/deployments)
and buys the coin with WETH. NTT burns the transferable amount. Seven units
of the smallest denomination stay with the buyer. An inbound replay cannot
restore the burned balance. Transport is simulated. This test ends before
Guardian delivery and release on Sui.

## Authority checks before any pilot

The expected interface follows [Wormhole NTT](https://github.com/wormhole-foundation/native-token-transfers/tree/5e56c0a0bfce0b3705cc2c1beaffca83dfec5341/evm/src).
The manager address must be determined before deploying the token. Use a reviewed
deployment sequence that cannot be front-run. The coin type hash should be keccak256
of the UTF-8 fully qualified original Sui type with a padded lower-case package address.

1. Verify the manager, proxy implementation, admin slots, transceivers, threshold, peer,
   decimals, rate limits and initial state against a reviewed deployment manifest.
   The owner getter and mode cannot establish these facts. Reject alternative upgrade,
   mint, peer replacement or message injection paths. Review queued inbound messages
   and ensure there was no untrusted configuration window.
2. Prove the Sui side accepts only the intended coin type, locks against the intended
   peer and cannot be reconfigured by Blast or a worker. Verify package upgrade and
   capability custody on both chains. Resolve emergency pause and exit liveness
   before making control irreversible. The proposed owner is inert and cannot unpause.
3. Resolve the legacy metadata dependency in [ADR 0143](../../docs/decisions/0143-robinhood-campaigns.md).
   A mutable Sui icon URL could otherwise strand a return transfer.
4. Rehearse a complete lock, mint, return burn and unlock with the real NTT stack.
   Reconcile shared decimals, dust, replay, timeout and message recovery. The mock
   tests do not establish conservation across chains.
5. Verify the canonical position manager, token pair, pool fee, range, deposited
   amounts and final NFT ownership. A receipt event alone proves none of the economics.
   Never send assets to the locker before this design has been reviewed.
