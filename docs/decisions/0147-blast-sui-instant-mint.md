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
M = floor((D − F) × B / (A + F))
closing assets = A + D
closing supply = B + M
```

Adding F to the price denominator credits the whole fee to the old shares.
Book D once in blast custody. The fee is part of D and earns no separate
shares. It goes to existing holders pro rata, including the permanently
locked seed and any shares the depositor already owned. The treasury and
validators receive no fee. Record fee income separately from staking yield.

The floor gives M × (A + F) ≤ (D − F) × B. Equivalently, the old shares
are worth at least A + F immediately after the mint. New shares are worth
at most D − F. The depositor bears less than one MIST of fee rounding and
less than one atomic share of issuance rounding. Subsequent native staking
conversions and redemptions have their own rounding rules under
[0146](0146-blast-sui-conversion-budget-and-metadata.md).

For example, start with 10,000 SUI backing 10,000 blastSUI. At 5 basis
points a deposit of 1,000 SUI pays 0.5 SUI and mints 999.450027498 blastSUI.
The vault holds 11,000 SUI against 10,999.450027498 blastSUI. The original
10,000 shares now represent at least 10,000.5 SUI.

## Authority

Start at 5 basis points. FeeAdmin may schedule 1 through 100 basis points.
Each proposal waits 48 hours, including replacements. CancelAdmin can cancel
until application. Anyone can apply a ready proposal. The delay is fixed
and independent of redemption settings. The instant call respects the
request and claim stops as well as its own stop.

## Reward timing and dilution

The receipt route waits for activation and prices the contributed stake
after settling earlier rewards. That is why it carries no entry fee.

An instant mint shares subsequent postings immediately. The next posting
can include rewards from existing blast stake and from SUI backing funSUI.
A current exchange rate settles known values. An annual rate estimate alone
cannot bound the next posting or how much fun stake backs each blast share.

For one isolated mint, let R be the later credit earned on earlier stake
and L the incremental cost of admitting the deposit. With no other flows,
the old cohort keeps at least its waiting value if

```text
B × (A + D + R − L) ≥ (B + M) × (A + R)
```

This checks economic compensation. Exact attribution of past earnings is a
separate requirement. A fee does not segregate rights once shares are fungible.

The instant fee compensates holders for sharing unposted rewards. It does
not guarantee the inequality above. A deposit just before a large posting
can dilute older shares, especially when funSUI backing is large relative
to blastSUI backing. Review this exposure before publication, including
repeated deposits, transfers, exits, skipped epochs and validator changes.

For example, assume 10,000 SUI of blast backing, 355,000 SUI of fun backing
and a flat 2% simple annual staking rate. One day on 365,000 SUI produces
20 SUI. In the [synthetic quote test](../../sui/defi/blast_sui/tests/math_tests.move),
the 1,000 SUI instant deposit above joins just before that credit. Redeeming
afterwards returns 1,001.117009271 SUI after both fees, excluding gas and
native conversion effects. Older shares receive 1.117009271 SUI less than
if the depositor had waited. The example illustrates timing exposure and
makes no prediction about actual rewards or the ratio of the two balances.

The [Move tests](../../sui/defi/blast_sui/tests/vault_tests.move) exercise
the quote, custody, owner values, repeated synchronization, fee administration
and independent pause and release. The [transaction tests](../../sui/launch/launchpad/ptb_tests/tests/blast_sui.rs)
check delivery without an epoch wait and rollback of a preceding reserve
top-up if the mint misses the user's minimum by one atomic share.

From the repository root, run
`python3 sui/defi/blast_sui/scripts/check_instant_quotes.py` to compare
240 deterministic Move quotes with an exact four-owner ledger. The model
varies posted rewards, fee rates and repeat deposits. It assumes zero
unposted rewards and excludes later native conversions.
