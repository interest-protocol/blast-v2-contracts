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
including the locked seed. A is blast custody plus the few MIST of fun yield that the sweep left
behind. Exclude external receipts, fun backing and unused blast reserve. For gross deposit D in MIST and applied rate b in basis points,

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
[0151](0151-blast-sui-conversion-budget-and-metadata.md).

For example, start with 10,000 SUI backing 10,000 blastSUI. At 20 basis
points and with no expected posting, a deposit of 1,000 SUI pays 2 SUI and
mints 997.800439912 blastSUI. The vault holds 11,000 SUI against
10,997.800439912 blastSUI. The original 10,000 shares now represent at least 10,002 SUI.

## Authority

FeeAdmin schedules four terms in one proposal:

| Term | Start | Allowed |
| --- | --- | --- |
| Flat fee | 20 basis points (0.2%) | 0 to 100 basis points |
| Limit per epoch | 1,000 basis points (10%) | 1 to 2,500 basis points |
| Reward multiplier | 10,500 basis points (1.05 times) | 10,000 to 20,000 basis points |
| Reward lookback | 30 epochs | 7 to 90 epochs |

Each proposal waits 48 hours, including replacements. CancelAdmin can cancel
until application. Anyone can apply a ready proposal. The delay is fixed
and independent of redemption settings. The instant call respects the
request and claim stops as well as its own stop, which takes effect at once.

## Reward timing and dilution

The receipt route waits for activation and prices the contributed stake
after settling earlier rewards. That is why it carries no entry fee.

An instant mint shares subsequent postings immediately. Exactly one of them, the
next, pays for an epoch in which the deposit earned nothing. It includes rewards
from existing blast stake and from SUI backing funSUI. A flat fee cannot price
that: it depends on the ratio of the two balances, not only on the yield.

**Charge for the next posting.** Estimate it before pricing. Find the largest
growth between two consecutive usable rates that any listed pool posted within the
reward lookback, initially 30 epochs. Multiply it by the reward multiplier and by all stake that earns in
this epoch at live pools, across both ledgers, and round up. This gives P. The
charge C makes the new shares cost what they would if P had already landed. With
no other flows, if the actual posting R is at most P, the old cohort keeps at least
its waiting value:

```text
(A + D + R) × B / (B + M) ≥ A + R
```

**Record each epoch once.** The vault keeps the growth already recorded and the rate each
pool ended on. An unfinished batch can be read again. `record_reward_growth` is public and takes
the most epochs to add in one call. The first record of 30 epochs can take three calls
of ten. After that a keeper adds one epoch a day, which reads one rate per pool. Fifteen
pools at the longest lookback need 1,365 rates. One transaction may load 1,000 dynamic
fields, so only batches make that lookback possible. Rates of a past epoch never change, so the
batch size and the moment of a call cannot change the result.

An instant deposit records up to ten missed epochs itself. If more are missing, it aborts
until anyone records them, so its own reads stay bounded.

The vault keeps only postings larger than every later one. Any other posting can never again
be the largest of a lookback. The first kept posting in range is therefore the answer, for
every lookback up to 90 epochs. A shorter lookback applies at once. A longer one also does if
the record reaches back far enough. Otherwise the route stays shut until calls have added the
missing older epochs, latest first. They never clear what is recorded, because a removed pool's
postings could not be read again. Only a pause longer than the lookback starts the record over.

Safe mode writes no rates and holds rewards back, so the first posting after it covers the
whole gap. When a record begins inside such a gap, that posting is measured against the pool's
last usable rate before it. Each batch checks at most 32 earlier epochs per pool.
Save one verified gap per listed pool so another call can skip it. Retry the
batch until the baseline is known or the search reaches epoch zero. A new
pool can therefore need extra calls. During the search, leave the batch outside
the recorded interval and keep instant deposits closed if that interval is
needed. Retirement must preserve each epoch's peak whether or not a keeper
has already recorded it. Before dropping the pool ID, rate and gap, read
missing postings for that pool over at most 90 epochs, plus up to 32 earlier
epochs for a baseline. Aggregate the maximum per epoch across removals.
Recording combines these maxima with the remaining pools. No retired pool ID
is needed. Prune expired maxima at the next retirement, retaining at most 90.

If the table has earlier entries and a posting still lacks a verified baseline,
remember the latest such epoch. Do not issue instant shares until the lookback
excludes it. This keeps exits independent of recording and prevents a missing
peak from silently lowering the charge. Record before retirement after a long gap.

The growth comes from native rate tables, so it covers epochs in which nobody touched the
vault. A newly listed pool counts from the next recorded epoch. A removed pool's postings stay
until they leave the lookback. The stake is read at the deposit, so the charge
follows the current ratio of fun to blast backing. Top-ups, deposits and share supply
cannot lower the growth. Taking the largest over pools and epochs
keeps one quiet epoch or one validator's temporary commission from hiding the rewards.
Without two usable rates at any listed pool the route stays shut instead of assuming zero.

The long window has a cost. After safe mode, several epochs of rewards post
together and count as one growth. The charge then stays high for the whole lookback.
A shorter one ends that sooner, but also forgets a real peak sooner.
The receipt route is unaffected.

A growth above the largest `u64`, about 18.4 times the earlier rate, is recorded as
that maximum, so it cannot block the record or the retirement of the pool that
posted it. That record cannot be told from a larger growth, and an estimate from it could
be too low, so the route aborts with its own error until that posting leaves the lookback.
An estimate too large to price a deposit also has its own error.

**Keep the flat fee on top.** P is an estimate. The fee b absorbs a posting that
exceeds it by up to about A × b / 10,000. At zero, the multiplier is the only margin.

**Limit the remainder.** Instant deposits in one epoch may total at most 10% of
the blast assets that were there without them, unless the administrators change the
limit. The total is per vault, so splitting across calls or accounts does not raise it.

For example, assume 10,000 SUI of blast backing, 355,000 SUI of fun backing
and a flat 2% simple annual staking rate. One day on 365,000 SUI produces
20 SUI, so P is 21 SUI. The [synthetic quote tests](../../sui/defi/blast_sui/tests/math_tests.move)
deposit 1,000 SUI just before the 20 SUI credit and redeem just after it, excluding gas
and native conversion effects.

| | Flat 5 basis points alone | Default terms |
| --- | --- | --- |
| Flat fee | 0.5 SUI | 2 SUI |
| Posting charge | none | 1.901987477 SUI |
| Minted | 999.450027498 blastSUI | 995.709487927 blastSUI |
| Redeemed after both charges and the exit fee | 1,001.117009271 SUI | 997.709517997 SUI |
| Old shares against waiting, before the exit | −1.317 SUI | +2.091 SUI |

## Residual exposure

The exposure is bounded, not gone. At the ratio above, with the 10% limit filled:

- A posting up to twice the recorded growth costs old shares nothing.
- A posting of three times it, 60 SUI instead of 20, costs them 1.531 SUI in total,
  0.015% of their value.
- With the limit raised to its 25% ceiling, the same posting costs them 2.770 SUI.

As they are issued, new shares hold at most 1/11 of supply at the default limit and 1/5 at
the ceiling. Old shares then lose at most that part of the excess over the estimate, less
the fee. Both the part and the charge assume that nobody exits before the posting. If old
holders redeem blastSUI in the same epoch, the new shares make up more of the rest and the posting
grows relative to the backing, so those who stay can lose more than these figures. An estimate can fall short when
rewards rise sharply between epochs. Set bit 8 before a known increase. It can also
fall short when safe mode begins right after a mint and several epochs of rewards
post together. Nobody can foresee that, so only the limit bounds it. The flat fee covers
an excess of about A × b / (10,000 × P) over the estimate, so that margin shrinks as
funSUI backing grows relative to blastSUI. Once P exceeds 80 basis points of A, a
20 basis point fee covers less than 25%. Then raise the fee or the multiplier, or pause the route.

Splitting a deposit lets the depositor's earlier shares collect part of its
later fees. Ten equal deposits in the example return 997.994 SUI before the exit
fee instead of 997.909, still below the 1,000 SUI paid in.

The limit has costs. One account can use up an epoch's allowance by paying the
charges on it. The route opens only once blast backing reaches 10 SUI,
because the native minimum deposit is 1 SUI, or 1 SUI divided by another limit. The receipt route has neither limit.

The [Move tests](../../sui/defi/blast_sui/tests/vault_tests.move) exercise
the quote, custody, owner values, repeated synchronization, fee administration
and independent pause and release. The [transaction tests](../../sui/launch/launchpad/ptb_tests/tests/blast_sui.rs)
check delivery without an epoch wait and rollback of a preceding reserve
top-up if the mint misses the user's minimum by one atomic share.

From the repository root, run
`python3 sui/defi/blast_sui/scripts/check_instant_quotes.py` to compare
480 deterministic Move quotes (240 with a zero flat fee) with an exact four-owner ledger. The model
varies posted rewards, the expected posting, fee rates and repeat deposits. It
checks that old shares keep their waiting value for every posting up to the
estimate, and it pins the losses above. It excludes later native conversions.
