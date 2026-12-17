# 0147. Optional instant blastSUI minting

- Proposed on 2026-12-15
- Extends [0053](0053-single-validator-funsui-and-blastsui.md) and
  [0136](0136-blast-sui-custody-before-activation-and-delayed-administration.md)

## Product decision

Keep the standard deposit free of entry fees. Its owner holds an NFT containing
native stake outside the vault. The owner can cancel or can exchange that stake
and its accrued value for shares after activation. Receipt holders have no
claim on fees paid to outstanding shares before they join.

Offer a separate direct deposit. The user chooses a validator and
sets `min_blast_out`, the minimum number of atomic shares after fees and
rounding. The fee in effect at execution may change after the quote. The
transaction accepts any rate within the protocol cap that still delivers at
least the chosen minimum. The user receives a transferable coin in one
transaction, with no NFT or cancellation right.
A rejected call charges no protocol fee and creates no fallback deposit.
Both routes issue identical shares. The 2 basis point default redemption fee
stays in the vault for remaining shares, including locked seed. Each exit
benefits holders who stay, in proportion to their shares at that moment.
There is no separate bonus based on holding time.

Publication pauses all deposits during setup. Once the standard delay and
policy checks pass, UnpauseAdmin releases all four paths together with mask
15. Bit 8 lets the operator pause and resume only instant minting. The request
and claim stops also prevent instant issuance. Fee changes never clear a bit.

## Who receives the fee

Refresh both ledgers and apply the same pool and rate checks as a receipt
claim. Let A be the resulting priced blast assets and B the treasury supply,
including the locked seed. Exclude external receipts, fun backing and unused
blast reserve. For gross deposit D in MIST and applied rate b in basis points,

```text
F = ceil(D × b / 10,000)
C = ceil((D − F) × P / (A + D − F + P))
M = floor((D − F − C) × B / (A + F + C))
closing assets = A + D
closing supply = B + M
```

P is the estimated next reward posting, defined under **Reward timing and
dilution**, and C is the charge for sharing in it. Adding F and C to the price
denominator credits both to the old shares.
Book D once in blast custody. Both charges are part of D and earn no separate
shares. It goes to existing holders pro rata, including the permanently
locked seed and any shares the depositor already owned. The treasury and
validators receive no fee. Record fee income separately from staking yield.

The floor gives M × (A + F + C) ≤ (D − F − C) × B. Equivalently, the old shares
are worth at least A + F + C immediately after the mint. New shares are worth
at most D − F − C. The depositor bears less than one MIST of rounding on each
charge and less than one atomic share of issuance rounding. Subsequent native staking
conversions and redemptions have their own rounding rules under
[0146](0146-blast-sui-conversion-budget-and-metadata.md).

For example, start with 10,000 SUI backing 10,000 blastSUI. At 5 basis
points and with no expected posting, a deposit of 1,000 SUI pays 0.5 SUI and
mints 999.450027498 blastSUI. The vault holds 11,000 SUI against
10,999.450027498 blastSUI. The original 10,000 shares now represent at least 10,000.5 SUI.

## Authority

Start at 5 basis points. FeeAdmin may schedule 1 through 100 basis points.
Each proposal waits 48 hours, including replacements. CancelAdmin can cancel
until application. Anyone can apply a ready proposal. The delay is fixed
and independent of redemption settings. The instant call respects the
request and claim stops as well as its own stop.

## Reward timing and dilution

The receipt route waits for activation and prices the contributed stake
after settling earlier rewards. That is why it carries no entry fee.

An instant mint shares subsequent postings immediately. Exactly one of them, the
next, pays for an epoch in which the deposit earned nothing. It includes rewards
from existing blast stake and from SUI backing funSUI. A flat fee cannot price
that: it depends on the ratio of the two balances, not only on the yield.

**Charge for the next posting.** Estimate it before pricing. Take all stake that
earns in this epoch at live pools, across both ledgers. Multiply it by the largest
growth between two consecutive usable rates that any live pool posted in the
last 7 epochs, and round up. This gives P. The charge C makes the new shares
cost what they would if P had already landed. With no other flows, if the
actual posting R is at most P, the old cohort keeps at least its waiting value:

```text
(A + D + R) × B / (B + M) ≥ A + R
```

The estimate uses native rate tables, so it needs no vault history, covers epochs
in which nobody touched the vault, and follows the current ratio of fun to blast
backing. Donations, deposits and share supply cannot lower it. Taking the largest
growth over pools and epochs keeps one quiet epoch or one validator's temporary
commission from hiding the rewards. Without two usable rates at any live pool the
route stays shut instead of assuming zero.

**Keep the flat fee on top.** P is an estimate. The fee b absorbs a posting that
exceeds it by up to about A × b / 10,000.

**Limit the remainder.** Instant deposits in one epoch may total at most 10% of
the blast assets that were there without them. The total is per vault, so
splitting across calls or accounts does not raise it.

For example, assume 10,000 SUI of blast backing, 355,000 SUI of fun backing
and a flat 2% simple annual staking rate. One day on 365,000 SUI produces
20 SUI. The [synthetic quote tests](../../sui/defi/blast_sui/tests/math_tests.move)
deposit 1,000 SUI just before that credit and redeem just after it, excluding gas
and native conversion effects.

| | Flat fee alone | With the posting charge |
| --- | --- | --- |
| Flat fee | 0.5 SUI | 0.5 SUI |
| Posting charge | none | 1.814056900 SUI |
| Minted | 999.450027498 blastSUI | 997.455126308 blastSUI |
| Redeemed after both charges and the exit fee | 1,001.117009271 SUI | 999.300017557 SUI |
| Old shares against waiting, before the exit | −1.317 SUI | +0.500 SUI |

## Residual exposure

The exposure is bounded, not gone. At the ratio above, with the 10% limit filled:

- A posting up to 25% above the estimate costs old shares nothing.
- A posting 50% above it, 30 SUI instead of 20, costs them 0.407 SUI in total.
- A posting twice the estimate costs them 1.314 SUI, 0.013% of their value.

In general new shares hold at most 1/11 of supply, so old shares lose at most about
9.1% of the excess over the estimate, less the fee. An estimate can fall short when
rewards rise sharply between epochs. Set bit 8 before a known increase. It can also
fall short when safe mode begins right after a mint and several epochs of rewards
post together. Nobody can foresee that, so only the limit bounds it. The tolerance is about
A × b / (10,000 × P), so it shrinks as funSUI backing grows relative to blastSUI.
Once P exceeds 20 basis points of A, which puts the tolerance of a 5 basis point fee
below 25%, raise the fee or pause the route.

Splitting a deposit lets the depositor's earlier shares collect part of its
later fees. Ten equal deposits in the example return 999.521 SUI before the exit
fee instead of 999.500, still below the 1,000 SUI paid in.

The limit has costs. One account can use up an epoch's allowance by paying the
charges on it. The route opens only once blast backing reaches 10 SUI,
because the native minimum deposit is 1 SUI. The receipt route has neither limit.

The [Move tests](../../sui/defi/blast_sui/tests/vault_tests.move) exercise
the quote, custody, owner values, repeated synchronization, fee administration
and independent pause and release. The [transaction tests](../../sui/launch/launchpad/ptb_tests/tests/blast_sui.rs)
check delivery without an epoch wait and rollback of a preceding reserve
top-up if the mint misses the user's minimum by one atomic share.

From the repository root, run
`python3 sui/defi/blast_sui/scripts/check_instant_quotes.py` to compare
240 deterministic Move quotes with an exact four-owner ledger. The model
varies posted rewards, the expected posting, fee rates and repeat deposits. It
checks that old shares keep their waiting value for every posting up to the
estimate, and it pins the losses above. It excludes later native conversions.
