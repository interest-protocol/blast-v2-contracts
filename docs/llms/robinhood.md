## Robinhood Chain market donations

Unpublished pilot. Deposits are gifts. No cancellation, refund, deadline, share,
LP claim or return exists. Funds can remain locked forever, including after the
target if settlement fails. The original Sui liquidity stays in its vault.

1. The holder of `BootstrapCap` calls `blast_robinhood::configure` once with four
   distinct nonzero addresses. Verify the frozen policy and verifier custody
   independently before participating.
2. Anyone can call `blast_robinhood::open` with the shared registry and a borrowed
   Blast LP vault. Supply its meme and quote types and native Sui USDC in that
   order. Index `blast_robinhood::Opened` by meme type and check the source vault.
   A second campaign for the same meme aborts.
3. Anyone can call `blast_robinhood::donate` with that shared campaign and a USDC
   coin of the exact donation size. Use meme and USDC type arguments. Read the
   balance again before signing. Minimum 1 USDC or the remaining amount if
   smaller. Overfills abort. `blast_robinhood::Donated` gives cumulative atoms.
4. Only the holder of `VerifierCap` can call `blast_robinhood::settle`. At exactly
   325 USDC the verifier attests the destination token and pool (20 bytes each)
   and evidence digest (32 bytes). This is trusted certification. Move checks
   identifiers and one-time settlement, with no cross-chain proof verification.
   The provider receives 200 USDC, the inventory address 100 and treasury 25.
   Check `blast_robinhood::Settled` or the settlement field after payout.
   A zero balance alone cannot distinguish settlement from an empty campaign.
