# 0151. Blast SUI conversion budget and wallet metadata

- Status: proposed
- Date: 2026-12-13
- Amends [0053](0053-single-validator-funsui-and-blastsui.md),
  [0060](0060-blastsui-metadata-cap-custody.md) and
  [0136](0136-blast-sui-custody-before-activation-and-delayed-administration.md)

## Context

Converting 1,000,000,001 MIST at two MIST per pool token yields 500,000,000
tokens worth 1,000,000,000 MIST. Before the first reward, a bootstrap that
minted one share per MIST would lack the surplus to absorb this loss.

The vault holds the two currency metadata caps and the receipt Display cap.
A correction previously required a package upgrade. That route disappears
if governance makes the package immutable.

## Decision

Set aside 10 SUI from the owner seed for blast conversion rounding.
This initial balance gives the vault room for repeated rounding losses even
when no rewards accrue. At two MIST per draw it covers five billion draws.
The vault still checks the live rate and available budget for each receipt.

Revalue existing positions first. Require blast assets to cover supply
before conversion so a prior deficit cannot consume the reserve. Convert
only when the surplus plus the unused reserve covers the loss bound. Revalue immediately
and transfer just enough reserve into blast custody to cover any shortfall
against supply. Check again before the next receipt. With insufficient
headroom, keep the receipt through its activation epoch and recover it as
liquid SUI in a later live epoch with a usable current rate.

One conversion may lose at most 1,000 MIST, whatever the budget. A pool token
worth more than that would let a receipt lose a large part of its value, or
yield no token at all, which makes the framework abort every refresh. Such a
pool's receipts return as SUI in the same way, and it gets no new stake, because
the SUI would only go around again. A depositor's own receipt is outside custody,
so its claim still converts there. `min_blast_out` bounds that loss, and
cancellation returns the SUI.

A receipt converts at its activation rate. If the rate has fallen since, the loss
can pass the bound. The draw then takes at most what the reserve holds.

Allow anyone to replenish the blast reserve with SUI, including while deposits
are paused. A top-up changes only the unspent reserve. It creates no claim and
requires no validator refresh.

An admin removal that leaves funSUI short may also draw on the blast reserve after the standby
(ADR 0136). Otherwise a loss of a few MIST would close funSUI redemptions until someone tops up.

Remove general reward donations. A payment to the current supply would include
shares issued just before payment. Reserve funding must never create a lump-sum
reward or require a pause window. Anyone can add any positive amount of SUI
to either reserve. Neither grants a withdrawal right. Unused balances stay
liquid, earn no yield and never enter share pricing.

Keep public funSUI contributions in a separate balance, initially empty.
After revaluation, draw at most the missing amount to reach funSUI supply
plus the 0.1 SUI rounding buffer. Recheck before a protective unwind.
After receipts settle, return what their rewards replaced. Removing or retiring
a pool and withdrawing departed stake leave the buffer to the next settlement,
because a draw there could later be swept to blastSUI. The permissionless ones
draw only the backing that their own rounding took. An admin removal draws only when it leaves
funSUI short, and stops 1,351 MIST above the supply (ADR 0136). This lets a team
pre-fund recovery without immediately increasing priced blast backing.
Custody snapshots record both unspent balances. Only the buffer funded
at creation counts in the initial fun ledger.

Grant wallet corrections to a dedicated MetadataAdmin through the shared
ACL. Require the current package version and borrow the matching sealed
capability inside the vault. Emit the object IDs and all written fields.
The role has no treasury, staking, validator or upgrade powers.

Check every field before writing it. Names and descriptions must be non-empty.
The receipt link must use `https://` or `http://`. Coin icons and the receipt
image also accept `data:image/<subtype>;base64,<payload>` so artwork can live
on chain. Check the subtype and Base64 syntax without decoding the image.
Both coins start with inline SVG logos, so their icons need no web host. The receipt
starts with `https://www.blast.fun/api/v1/lst/receipts/{id}/image`, because a picture of
the time left to claim must be drawn when it is viewed. Display puts each receipt's ID in
the path. Its image depends on that server, and the versioned path must keep working.
If the server is retired, MetadataAdmin can set an inline image for every receipt.
All URLs must contain only printable ASCII without spaces. Wallets read a coin's icon through a conversion to the ASCII `Url`
type, which aborts on other bytes [sui@06734f6]. Creation writes its Display defaults through
the same checks, and a test applies them to both coins' initial fields.

## Consequences

Creation requires at least 11.1 SUI, covering the 10 SUI blast reserve,
the 0.1 SUI fun reserve and a minimum 1 SUI bootstrap. The blast reserve
mints no shares and stays outside both ledgers until drawn. Unused funds
earn no staking rewards and cannot be withdrawn. Indexers read the
remaining balance separately in custody snapshots. Staking rewards
can cover future conversions even after the reserve runs out. A blastSUI
redeemer bears what native rounding takes from its own exit: the retained fee
is never smaller than that loss. Rounding at retirement and changes in pool
value can still affect the share price.

Corrections take effect immediately, including while deposits are paused.
Coin symbols remain fixed. A compromised metadata signer could change
wallet text, artwork or links. Verify the signer and monitor update events.

## Sources

| Short ref | Full commit |
| --- | --- |
| `sui@06734f6` | `06734f6ff0af45d8632a14a4dc4b100197f6b1a2` |

The conversion is in `crates/sui-framework/packages/sui-framework/sources/url.move` and
`crates/sui-framework/packages/move-stdlib/sources/ascii.move`.
