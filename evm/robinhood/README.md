# Robinhood Chain pilot

Unpublished experiment for direct deployment only. Do not initialize a bridge, accept
deposits or transfer ownership with this draft. There is no recovery path in either
contract. The position locker also freezes all fees. Replace that design before launch
if fees must compound.

## Local checks

From this directory, install the pinned OpenZeppelin v5.4.0 sources and run Foundry.

```sh
forge install OpenZeppelin/openzeppelin-contracts@c64a1edb67b6e3f4a15cca8909c9482ad33a02b0 --no-git
forge test
```

The mock exercises the token boundary only. It can fabricate an inbound message.
Never grant it authority outside tests.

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
4. Verify the canonical position manager, token pair, pool fee, range, deposited
   amounts and final NFT ownership. A receipt event alone proves none of the economics.
   Never send assets to the locker before this design has been reviewed.
