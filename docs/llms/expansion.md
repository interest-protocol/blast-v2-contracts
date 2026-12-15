## Community funding for a second market

An expansion campaign collects irreversible gifts in one Sui coin. The source
LP remains in its Blast vault. Donors receive no shares, trading profits or
refunds. Funding can stall forever. The worker takes custody before it trades
and can lose or divert the entire operating budget.

### Objects and authority

Publication shares one `blast_expansion::Registry` and gives the publisher the
only `blast_expansion::AdminCap`. Each shared `blast_expansion::Campaign` holds
one snapshot of `blast_routes::Terms`. The two single-use capabilities belong
to different addresses. Check their owners in Sui effects. Their campaign IDs
must match the object being operated on.

### Transactions

1. **AdminCap holder** calls `blast_expansion::set_route` with the registry
   and borrowed cap. Pass the approved Sui payment coin type, destination
   Wormhole domain, destination quote token, minimum donation, liquidity
   budget, trading budget, service fee, worker, verifier and treasury.
   Use native payment atoms. The target is the sum of both budgets and the
   fee. The quote token uses a 32-byte universal address. Left-pad EVM
   addresses with zeros. Replacing a route affects future openings only.
2. **AdminCap holder** verifies support for the specific coin, then calls
   `blast_expansion::open` with the registry, borrowed cap, borrowed
   migrated Blast vault and domain. Supply the original meme, source vault
   quote and payment types in order. This shares one campaign per meme and
   domain and delivers its two capabilities. Verify the campaign, canonical
   vault, destination, payment type, budgets and all recipients before signing.
3. **Anyone** calls `blast_expansion::donate` with the shared campaign and
   an exact payment coin, for example from a split. Use the meme and payment
   types for this and both following calls. Refresh the balance before signing.
   Only the exact remainder may be smaller than the minimum. Overfills abort.
4. **WorkerCap holder** calls `blast_expansion::dispatch` with the campaign
   and owned `blast_expansion::WorkerCap` at the exact target. The cap is
   consumed. Both budgets go to the agreed worker in one payment. The fee
   stays in the campaign. The worker must separately buy tokens, bridge them
   and create liquidity. A Sui payment alone proves none of these steps.
5. **VerifierCap holder** calls `blast_expansion::settle` with the campaign,
   owned `blast_expansion::VerifierCap`, registry, destination token and pool
   universal addresses and a nonzero 32-byte evidence digest. This consumes
   the cap, records the verifier's attestation and pays any fee to treasury.
   Each destination token is unique within its chain. A verifier can lie or
   withhold settlement. Move does not check foreign chain proofs.

### Accounting and replay

Read `blast_expansion_events::RouteConfigured` in native order. On
`blast_expansion_events::Opened` copy the latest terms for that domain.
Reconcile `blast_expansion_events::Donated` deltas against cumulative totals.
`blast_expansion_events::Dispatched` records the worker payment and
`blast_expansion_events::Settled` records the evidence and fee.
Use the campaign state as well as the balance. A zero balance is possible
before funding, after a zero-fee dispatch and after settlement.
