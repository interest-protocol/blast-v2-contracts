# 0147. Optional instant blastSUI minting

- Proposed on 2026-12-15
- Extends [0053](0053-single-validator-funsui-and-blastsui.md) and
  [0136](0136-blast-sui-custody-before-activation-and-delayed-administration.md)

## Product decision

Keep the standard deposit free of entry fees. Its owner holds an NFT containing
native stake outside the vault. The owner can cancel or can exchange that stake
and its accrued value for shares after activation. Receipt holders have no
claim on fees paid to outstanding shares before they join.

Offer a separate direct deposit for review. The user chooses a validator and
sets `min_blast_out`, the minimum number of atomic shares after fees and
rounding. The fee in effect at execution may change after the quote. The
transaction accepts any rate within the protocol cap that still delivers at
least the chosen minimum. The user would receive a transferable coin in one
transaction, with no NFT or cancellation right.
A rejected call charges no protocol fee and creates no fallback deposit.
The ordinary redemption fee still applies on exit.

**Keep direct issuance locked in this version.** Publication sets all pause
bits. The sole release path refuses any mask containing bit 8, including a
combined release. Fee changes cannot clear a bit. The ordinary mask is 7.
Only an unpaused test fixture exercises successful direct issuance here.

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

For example, start with 10,000 SUI backing 10,000 blastSUI. At 30 basis
points a deposit of 1,000 SUI pays 3 SUI and mints 996.700989703 blastSUI.
The vault holds 11,000 SUI against 10,996.700989703 blastSUI. The original
10,000 shares now represent at least 10,003 SUI.

## Authority

Start at 30 basis points. FeeAdmin may schedule 1 through 100 basis points.
Each proposal waits 48 hours, including replacements. CancelAdmin can cancel
until application. Anyone can apply a ready proposal. The delay is fixed
and independent of redemption settings. The instant call respects the
request and claim stops as well as its own stop.

## Auditor decision before unlocking

A direct mint would share subsequent postings immediately. The next posting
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

Before changing the lock, agree which guarantee applies. For strict ownership,
prove how the old cohort keeps its accrued rewards. For compensation, specify
and enforce conservative bounds on both ledgers and reject quotes outside
them. Review interleaved claims, repeated deposits, transfers, exits, skipped
epochs, missing rates, validator changes and rounding. Reconcile each owner
as well as total backing against the fee-free baseline. Require maintainer
approval and independent review before release.

The [Move tests](../../sui/defi/blast_sui/tests/vault_tests.move) exercise
the quote, custody, owner values, repeated synchronization, fee administration
and release lock. The [transaction test](../../sui/launch/launchpad/ptb_tests/tests/blast_sui.rs)
checks rollback of a preceding reserve top-up when a locked mint is rejected.

From the repository root, run
`python3 sui/defi/blast_sui/scripts/check_instant_quotes.py` to compare
240 deterministic Move quotes with an exact four-owner ledger. The model
varies posted rewards, fee rates and repeat deposits. It assumes zero
unposted rewards and excludes later native conversions.
