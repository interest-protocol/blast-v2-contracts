# Robinhood Sui redemption

This is a source patch for a **new, unpublished** Wormhole NTT route. Never
apply it as an upgrade to a deployed manager. It changes the transaction ABI
and the Sui token ID on the wire. It has no effect on existing deployments.

Run `bash sui/bridge/robinhood/verify.sh` with Sui mainnet-v1.77.2.
Append a new directory name to keep the tested tree for inspection.
The script fetches the exact upstream revision, applies [the changes](currency.patch)
to the manager, transceiver and test fixture, builds both packages with pinned
locks and runs the manager and transceiver tests. Upstream code retains its
[Apache 2.0 license](https://github.com/wormhole-foundation/native-token-transfers/blob/5e56c0a0bfce0b3705cc2c1beaffca83dfec5341/LICENSE).

## Transaction construction

Use the shared registry `Currency<T>` for the original coin type as the read-only
input wherever this route previously needed legacy metadata. Pass that object
directly to transfer preparation, both sender paths, redemption, release and
the deployment announcement. Remove legacy borrow and return commands from
transaction builders. Upstream clients that still build those commands are
incompatible. Preserve each version witness, authenticated message, and the
sender's dust balance. The NTT amount encoding and rate limits are unchanged.

Call `broadcast_id<T>` with the transceiver state bound to
`ntt::auth::ManagerAuth`. The [announcement test](tests/identity_tests.move)
checks the encoded manager state object ID against the identity convention
used for transfers. The code package ID cannot substitute for the state ID.

Use the Currency object ID for both the announced token and the outbound
token. Check it against the deployed registry and confirm that the accountant,
relayers and peer recognize it. It is distinct from the original coin type
hash, the manager and the Wormhole emitter.

## Verification boundary

[The regression tests](tests/currency_tests.move) use real Sui registry objects,
a locking NTT manager and a test transceiver. They exercise icon updates across
transactions, exactly-once payment and dust. The negative control expects
the framework's ASCII abort on the legacy path. The test transceiver stands
in for an authenticated message. It does not check Guardian signatures.

Keep funding disabled pending the [release checks](../../../docs/decisions/0144-robinhood-evm.md#verification),
including an authenticated round trip with an icon edit. Verify package linkage,
sealed authorities, destination filtering and the actual transaction builders
before any real assets enter custody.
