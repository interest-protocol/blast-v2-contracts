## blastSUI and funSUI

### What it is

Package `blast_sui` is a liquid-staking vault that delegates its SUI across a
short list of validator staking pools and issues two coins against it. Each
deposit picks a listed pool, the pick directs that deposit's stake only, and all
holders share one pooled yield:

- **funSUI** (`fun_sui::FUN_SUI`) is a stable SUI unit: mint it with SUI and
  redeem it for SUI exactly one-to-one, with no fee. It earns no yield. It is
  meant as SUI quote liquidity for Blast launches and pools, and anyone may
  mint, transfer, or redeem it.
- **blastSUI** (`blast_sui::blast_sui::BLAST_SUI`) is a yield-bearing share of
  the vault's blast custody. It receives the staking rewards of its own SUI and
  of the SUI backing funSUI. Choose a free deposit receipt and claim after
  activation, or receive transferable blastSUI in one transaction for the instant
  fee plus a charge for the next reward posting. The flat fee defaults to 20 BPS
  (0.2%). The planned launch setting is zero. Read the applied terms for a quote.
  The reward charge still applies at zero flat fee. Both routes issue the same
  coin. Redemption starts at 2 BPS (0.02%) and the fee stays in the vault
  for remaining holders.

Both coins have 9 decimals (1 SUI = 10^9 MIST) and are registered in Sui's Coin
Registry.

### Objects and authority

| Object | Kind | Notes |
| --- | --- | --- |
| `blast_sui::vault::Vault` | shared singleton | holds both treasury caps (as dynamic object fields keyed `blast_sui::vault::TreasuryKey<CoinType>`), both coins' metadata caps and the receipt's display cap (keyed `blast_sui::vault::CapabilityKey<Capability>`), the delayed `validators` list, each listed pool's cached exchange rate (`pool_rates`), the fun and blast custody ledgers, `fun_standby`, `blast_reserve`, and the separately delayed `redeem_fee` and `instant_terms`, and the recorded `reward_history`. Only one can exist: `blast_sui::vault::create` consumes both treasury caps. No call releases any capability. `blast_sui::vault::unpause`, `blast_sui::vault::update_coin_metadata` and `blast_sui::vault::update_receipt_display` borrow it read-only. |
| `package_version::PackageVersion<BLAST_SUI_PACKAGE>` | shared singleton | holds the active package version and four deposit pause bits. Every vault call checks the compiled version first. |
| `deposit_receipt::BlastSuiDepositReceipt` | owned, `key` only | a pending blastSUI deposit: `vault_id` and the native `StakedSui`. It cannot be transferred, wrapped, or deleted except by this package's calls. |
| `blast_admin::package_admin::PackageAdmin<BLAST_SUI_PACKAGE>` | shared | seals the package `Publisher` and `UpgradeCap`, and holds the delayed upgrade slot |
| `Coin<FUN_SUI>`, `Coin<BLAST_SUI>` | owned coins | unrestricted |
| `SuiSystemState` | Sui system object at `0x5` | passed mutably to every staking call |

Roles in Blast's shared ACL (see the administration guide):

- `blast_sui_domain::FeeAdmin` schedules the redemption fee and its delay.
  It also schedules all four instant terms together with a fixed 48-hour delay.
- `blast_sui_domain::MetadataAdmin` corrects both coins and the receipt Display.
- `blast_sui_domain::ValidatorAdmin`: schedules validator admissions and their
  delay, and removes validators immediately.
- `blast_sui_domain::EmergencyRemovalAdmin`: removes an admitted validator in any
  epoch, even when that gives up rewards not yet posted.
- `blast_sui_domain::CancelAdmin`: cancels a pending fee change, validator
  admission, or validator delay.
- `blast_admin::package_admin::PauseAdmin<BLAST_SUI_PACKAGE>`: pauses deposits.
- `blast_admin::package_admin::UnpauseAdmin<BLAST_SUI_PACKAGE>`: releases deposits
  through `blast_sui::vault::unpause`.
- `blast_admin::package_admin::UpgradeAdmin<BLAST_SUI_PACKAGE>` and
  `blast_admin::package_admin::CancelAdmin<BLAST_SUI_PACKAGE>`: schedule and
  cancel upgrades.

Keep the validator and cancellation roles on separate AdminCaps controlled by
independent keys. The shared ACL permits both on one cap. Verify the grants and
signers at deployment and whenever they change.

Pausing covers deposits only. There is no administrative withdrawal and no claim
on either reserve or on fees in the current source. At most 15 validators can be
listed and pending together.

### Custody model

The vault keeps two separate ledgers, each a `custody::Custody`:

- **fun custody** backs funSUI one-to-one, plus a protocol-funded rounding
  reserve `R` = 0.1 SUI (100,000,000 MIST) that mints nothing.
- **blast custody** backs blastSUI, including the bootstrap seed whose shares
  are locked forever at `0x0`.

The separate `fun_standby` balance starts at zero. It holds public top-ups.
When fun custody is below `F + R`, the vault draws the smaller of the gap
and the available standby balance. It checks after revaluation before processing
receipts and before the protective unwind check (including on redemption). Removing or retiring a
pool and withdrawing departed stake leave the buffer to the next settlement. The permissionless
ones draw only what their own rounding took from funSUI backing. An admin removal that leaves funSUI
short draws at once up to 1,351 MIST above the supply, from the standby and then from the blast
reserve. `fun_standby_owed` records
every draw until it is repaid. Whenever fun custody is above the target, in this
settlement or a later one, its liquid SUI repays the standby before any yield is swept, and the
sweep leaves what is still owed. Unused SUI stays outside both ledgers.

The owner also supplies 10 SUI (10,000,000,000 MIST) for blast conversion
rounding. The vault keeps this balance outside both ledgers until needed.
It mints no shares and stays out of the blastSUI price. The unused balance
earns no staking rewards. Anyone can replenish it. Nobody can withdraw it.

Each ledger holds `liquid_sui`, SUI at face value, and one position per listed
pool. A position has three layers:

- `pending_stakes`: up to three native `StakedSui` receipts waiting to activate,
  each counted at its principal, ordered by activation epoch. Requests in the
  same epoch join one receipt.
- `active_stake`: at most one `FungibleStakedSui` of that pool.
- `active_sui`: the conservative SUI value of the active pool tokens:
  `floor(active_pool_tokens * rate_sui / rate_pool_tokens)` at that pool's
  cached rate, recomputed at every refresh and after every movement of active
  tokens (zero after a full exit).

A ledger's assets are `A = liquid_sui` plus every position's pending principal
and `active_sui`. Write
`A_f`, `F` for fun assets and funSUI supply, and `A_b`, `B` for blast assets and
blastSUI supply.

Minting, requesting or claiming a deposit, redeeming and calling
`blast_sui::vault::sync` refresh the vault first.

1. The vault marks a pool as departed when its validator address leaves the active
   set or the pool has no exchange-rate entry this epoch while another listed
   pool has one. The mark persists if the address rejoins with a different pool.
   Refresh keeps pending principal and active stake in backing and never
   withdraws them. A blastSUI redemption then withdraws every pending receipt at a
   departed pool. Its active stake is reached last.
2. The vault caches each usable current rate (both components positive).
   A departed pool's final rate can value active stake. Only live pools with
   current rates convert arrived blast receipts or receive new stake. When
   the current rate is missing or unusable, each sync checks up to 32 further
   epochs for the newest usable rate. A backfill preserves the rate epoch.
   A completed search can still leave pending rewards to settle.
3. The vault revalues both ledgers at each pool's cached rate and draws any
   missing fun buffer from standby up to the available balance. Live pools with
   a current rate process arrived receipts oldest first. Each conversion needs
   a budget of `L = ceil(rate_sui / rate_pool_tokens)` MIST. No receipt converts
   while `L` is above 1,000 MIST.
   - Blast custody converts only if `A_b >= B` and
     `A_b - B + blast_reserve_sui >= L`.
     It immediately revalues the joined tokens, draws only the shortfall
     below `B` from the reserve and checks the budget again for the next receipt.
   - Fun custody converts only if `A_f - F - L` stays above
     `fun_exit_low_water_mist` (1,350 MIST).
   - Either ledger keeps a receipt that cannot convert through the
     activation epoch. If it still cannot convert in a later live
     epoch with a current rate, it withdraws principal and rewards to liquid SUI.
4. **Fun yield sweep**: liquid fun assets above `F + R` first repay what the standby
   is owed, up to `fun_standby_owed`. Nothing is swept while the rate search of a pool with active fun stake
   is incomplete. Otherwise, fun assets above `F + R` and the remaining debt move to blast custody, liquid
   SUI first (keeping `R` liquid), then active pool tokens, pool by pool in list
   order. Round retained tokens up to cover backing. The swept active amount
   measures the debit to fun custody. The blast credit may differ by one MIST per pool
   (emits `FunYieldSwept`). Fun principal never moves, and nothing ever moves from
   blast to fun.
5. If funSUI exists, fun custody holds active pool tokens, and the fun buffer
   `A_f - F` is at most 1,350 MIST, the active pool tokens of every live, current-rate fun
   position unwind to liquid SUI to protect exact redemptions. Tokens worth up to
   0.001 SUI stay in each position, because the framework aborts a full redemption
   when the pool is a few MIST short of its last rewards. A pending receipt is
   withdrawn only after its activation epoch, so it keeps that epoch's reward.
   With `A_f` below `F` the stake stays, because unwinding could deepen the
   shortfall while its rewards can close it.
   A refresh does not abort when `A_f < F`. Minting and redeeming funSUI abort with
   code 12 below that. Recovery of a departed pool aborts with it only if it would itself
   cause or deepen the shortfall. `top_up_fun_reserve` with a few MIST covers that.

After these operations, idle SUI is delegated across the live pools that have a
current rate with `L` at most 1,000 MIST and a free pending slot: fun custody stakes liquid SUI above `R`,
blast custody stakes all liquid SUI, each only when that excess is at least 1 SUI.
If an even split gives each pool at least 1 SUI, each takes its share and the last
in list order takes the remainder. Otherwise it all goes to the pool with the
smallest position, the earliest on a tie. With no eligible pool, it stays liquid
instead of aborting.

Withdrawals follow the vault's order, never the caller's. Liquid SUI first. Then
pending receipts, visiting positions by pending principal, largest first (within a
position newest first, splitting a receipt when both halves stay at least 1 SUI).
Then active pool tokens, current pools before stale ones, largest `active_sui` first in each group
(requesting enough for the amount plus a 30-MIST rounding margin, rounded up). This first
visit leaves up to 0.001 SUI in each position. Only an exit that still falls short visits
the live positions again and takes those remainders. Departed pools come last, in the
same two visits, pending receipts before active pool tokens. Ties
go by list order. Any excess withdrawn stays liquid in the same ledger.

Departed stake counts in the price, so it also pays exits once everything else is
used up. An exit that other stake covers never redeems a departed pool's active
stake. A blastSUI redemption still settles its pending receipts, which cannot fail. If the framework cannot
pay a departed pool's last rewards, an exit aborts only when it needs that pool's
remainder too. Draw the pool in parts with `blast_sui::vault::withdraw_departed_stake` first.

Converting a pending receipt rounds the pool tokens down. The vault immediately
revalues the position. Each conversion can cost up to
`ceil(rate_sui / rate_pool_tokens)` MIST. Redeeming a full active position at
the same rate can return up to 3 MIST less than its booked value. Fun custody
uses its rounding buffer. Minting and redeeming funSUI recheck backing. The blast reserve covers
conversion shortfalls, and a funSUI shortfall that an admin removal leaves after the standby
is used. That draw stops 1,351 MIST above the funSUI supply and is not repaid. A blastSUI redeemer bears the native
loss of its own exit. Losses at retirement can still reduce the blastSUI share
price below one SUI.

### Lifecycle

1. **Deployment.** Publishing sends both treasury caps and metadata caps and a
   `package_version::Publication<BLAST_SUI_PACKAGE>` to the publisher.
   `blast_admin::package_admin::wrap` turns the publication and the `UpgradeCap`
   into the shared `PackageAdmin` and a `PackageVersion` with every deposit bit
   paused.
2. **Creation.** `blast_sui::vault::create` (holder of both treasury caps and both
   metadata caps) takes the Display registry, an owner seed of at least 11.1 SUI,
   the first pool ID, and the `Clock`. The pool's validator must be active and the
   pool must have a usable current-epoch rate. The vault sets aside `R` for fun
   custody and 10 SUI for the blast reserve. The remainder enters blast
   custody, mints one atomic blastSUI per MIST, is staked, and every minted blastSUI is
   sent to `0x0`. blastSUI supply is therefore never zero, and the seed's backing
   can never be redeemed. The redemption fee starts with a 48-hour delay for
   changes. Blast then lists its other validators, raises the validator delay, and
   releases all four deposit paths with mask 15.
3. **Normal.** Users can mint funSUI, request or claim blastSUI receipts,
   or mint blastSUI instantly.
4. **Safe-mode epoch** (no usable current rate entry). funSUI mints and redemptions,
   deposit requests, reserve top-ups, cancellations, and `sync` remain available.
   blastSUI redemption uses cached rates once the vault has checked for newer
   rewards and settled any earned pending rewards. Claims and instant
   mints wait. New SUI stays liquid.
5. **A validator leaves.** The vault keeps the pool listed until a separate
   retirement succeeds. Both redemptions remain callable. A payout that needs
   departed stake may have to wait for recovery. Anyone can withdraw that
   stake in parts. Picking the departed pool or claiming its receipt
   aborts with `EValidatorNotAccepted`. The receipt owner can still cancel.
6. **Empty list.** With no validator listed, mints, deposit requests, and claims
   abort; both redemptions, top-ups, `sync`, and receipt cancellation
   keep working, and all SUI stays liquid until a validator is admitted.

### Flows

Every `vault` user call below (mint, redeem, request, claim, `sync`)
takes the shared `Vault` (mutable), the shared `PackageVersion` (immutable), and
`SuiSystemState` at `0x5` (mutable). Only the delayed schedule and apply calls
take the `Clock`. Mints and deposit requests also take the picked `pool_id`, which
must be listed.

#### Mint funSUI (anyone)

1. Split the exact SUI amount from a gas or SUI coin.
2. `blast_sui::vault::mint_fun_sui` with the picked `pool_id` and that
   `Coin<SUI>`. Returns `Coin<FUN_SUI>` of the same value; emits `FunSuiMinted`.
   Up to that amount, keeping `R` liquid, is staked to the pick when it reaches 1
   SUI and the pool has a free slot and a current rate with `L` at most 1,000 MIST.
   Otherwise it stays liquid for the idle rule; the mint still succeeds.
3. Transfer the returned coin or pass it to the next command.

#### Redeem funSUI (anyone)

1. `blast_sui::vault::redeem_fun_sui` with a `Coin<FUN_SUI>` (positive value).
   Returns `Coin<SUI>` of exactly the same value and emits `FunSuiRedeemed`.
   There is no fee or minimum output. Safe mode allows redemption. If liquid
   SUI and all positions cannot cover the full amount, the call aborts. Minting
   and redeeming abort with code 13 while the rate search of a pool with active
   fun stake is incomplete, which takes more than 32 unchecked epochs without a
   current rate. Call `sync` in separate transactions until they pass.

#### Deposit SUI for blastSUI (anyone)

Transaction 1, epoch `E`:

1. Split at least 1 SUI (1,000,000,000 MIST) from a SUI coin. The whole coin is
   staked; no change is returned.
2. `blast_sui::vault::request_blast_sui` with the picked `pool_id` and that coin.
   It delegates the SUI to that pool immediately and returns a `BlastSuiDepositReceipt`
   whose stake activates at epoch `E + 1`. Emits `BlastSuiDepositRequested` with
   `receipt_id`, `principal_sui`, and `activation_epoch`.
3. `deposit_receipt::keep` with the receipt: it moves to the sender's account.
   The receipt has no `store`, so a TransferObjects command cannot move it;
   `keep` is the only way to hold it, and only for the sender.

Transaction 2, any epoch from `activation_epoch` on with a current rate entry:

1. `blast_sui::vault::claim_blast_sui` with the owned receipt (by value) and
   `min_blast_out`. Returns `Coin<BLAST_SUI>`; emits `BlastSuiDepositClaimed`.
   The receipt is consumed and its stake joins blast custody. Its pool must
   still be listed and live. See the rate requirements under **Time rules**.

The receipt's own stake keeps earning rewards until you claim, and the claim
values it at the current rate, subject to conversion rounding. Rewards that existing
holders earned before your stake activated stay with them.

#### Instant blastSUI (anyone)

`blast_sui::vault::mint_blast_sui_instant` checks the current version and
requires pause bits 2, 4 and 8 to be clear. A failed mint creates no receipt.
Let the user choose whether to retry or use the free receipt route. Offer that route only
while bit 2 is clear. Claiming its receipt later also needs bit 4 to be clear.

The direct call takes the shared vault, version and system state, a listed
pool ID, a SUI coin of at least 1 SUI and `min_blast_out` in atomic shares.
The vault refreshes both ledgers and requires the same rates as a receipt
claim. The quote uses the fee in effect at execution and adds a posting charge
for the rewards that earlier stake is about to post (see **Economics**).

Instant deposits in one epoch, from all accounts together, are limited to a share
(`instant_terms.epoch_limit_bps`, initially 1,000 BPS or 10%) of the blast assets that were
there without them. Let `A` be refreshed blast assets and `I` be `instant_epoch_sui` if
`instant_epoch` matches the current epoch, otherwise zero. Remaining capacity in MIST is
`max(0, floor(max(0, A - I) * epoch_limit_bps / 10000) - I)`. For example, 100 SUI of
backing followed by a 4 SUI instant mint leaves 6 SUI at 10%, assuming no other changes.
A larger deposit aborts with `EInstantDepositLimitExceeded`. A receipt claim
or limit increase can reopen capacity before the epoch resets. At 10% the route
needs at least 10 SUI of blast backing. It also needs
a complete record of the reward growth over `instant_terms.reward_lookback_epochs` (initially
30), with two usable rates of one listed pool. It adds up to ten missing epochs itself. If more
are missing it aborts with `EMissingRewardHistory`. In both cases offer the free receipt route
if bit 2 is clear.

If the charges consume the entire input, the pricing function rejects the
zero remainder with `EZeroAmount`. A positive remainder that rounds down to
zero shares aborts with `EZeroBlastShares`.
A positive output after both charges and rounding below `min_blast_out` aborts with
`ESlippageExceeded`. An output equal to a positive minimum passes even if the
fee changed. A successful call deposits all SUI into blast custody, attempts
delegation to the pick, runs the idle rule and returns a blastSUI coin.
There is no receipt to cancel. New shares participate in the next reward
posting. The posting charge pays earlier holders for it in advance, from an
estimate. If actual rewards exceed the estimate and any flat fee, earlier
holders can receive less. The limit bounds new shares only at issuance. For
example, if 10 shares join 100 and 99 older shares exit before rewards post,
the 10 new shares receive 10/11 of the posting.

#### Record the reward growth (anyone, after each epoch change)

1. `blast_sui::vault::record_reward_growth` with the vault, version, system state and
   `max_epochs`. It adds up to that many unrecorded epochs. For each, it keeps the
   largest growth in one posting of any listed pool's rate. Every call continues where the last
   one stopped. Record the first 30 epochs with, for example, three calls of 10.
2. A keeper then calls it after each epoch change. That reads one rate per listed pool. It does
   not sync the vault and also works in safe mode.
3. If a batch needs a prior rate, it searches up to 32 earlier epochs per pool.
   A longer gap can take extra calls, even back to epoch zero for a new pool.
   Each call that advances the search or records an epoch emits `RewardGrowthRecorded`.
   The interval can stay unchanged while a search advances. Submit separate
   recording transactions until complete. A failed mint rolls back its own search.
   The record is complete once
   `checked_through_epoch` is the current epoch and `from_epoch` is at or before the first epoch
   of the lookback. A call with nothing to add changes nothing and emits nothing. If a lookback
   is applied that reaches back before the record, further calls add the older epochs, latest
   first. Repeat until a call emits nothing.
4. Retirement saves unrecorded peaks by epoch before dropping the pool. It
   checks up to 90 epochs and up to 32 earlier epochs in one pool. If a
   posting has an unknown baseline beyond that scan, `unverified_epoch`
   keeps instant issuance closed while that posting is in the selected window.
   To avoid that wait, record the lookback before retiring a validator after
   a long gap. Recovery, redemptions and the receipt route stay independent
   of this history check.

#### Cancel a deposit (receipt owner)

1. `deposit_receipt::cancel` with the owned receipt and `SuiSystemState`. It
   needs neither the vault nor `PackageVersion`. Returns `Coin<SUI>`: the
   full principal plus any rewards paid by the framework. The pool's available
   reward balance can limit payment below the exchange-rate quote. There is no
   minimum output. Read `principal_sui` and `returned_sui` on
   `BlastSuiDepositCancelled` for the actual amounts. Cancellation stays open
   in safe mode and after validator removal.

#### Redeem blastSUI (anyone)

1. Optionally dev-inspect the same call with `min_sui_out = 0` to read the exact
   payout.
2. `blast_sui::vault::redeem_blast_sui` with a `Coin<BLAST_SUI>` and
   `min_sui_out`. Returns `Coin<SUI>`; emits `BlastSuiRedeemed` with
   `gross_sui`, `fee_sui`, and `net_sui`. An empty list is fine. Code 13 preserves
   the shares if either ledger has active stake in any pool, or stake activated
   before the current epoch in a live pool, with an incomplete rate search. Call
   `sync` in separate transactions to advance the search by up to 32 epochs each.
   Once complete, code 13 still
   applies if a live pool's pending stake activated before its latest usable
   rate. Wait for a live rate.
3. The redemption settles a departed pool's pending receipts on both ledgers and
   sweeps their yield before pricing, so the payout includes them. Its active
   stake waits for the complete search like any other, because a later rate could
   be lower and the remaining holders would bear the difference.

#### Sync (anyone)

1. `blast_sui::vault::sync`. Runs the refresh, then delegates idle SUI. Emits
   `VaultSynced` with the full custody snapshot. Use it to observe a departed
   validator, convert arrived stake, or get a fresh snapshot (dev-inspect).

#### Recover and redelegate a departed validator’s stake (anyone)

1. Call `blast_sui::vault::recover_departed_validator` with the shared vault,
   package version, system state, departed pool ID and a positive
   `max_pool_tokens`. Use the maximum u64 for a full attempt. The vault checks
   the departure and updates pool rates. If code 13 aborts recovery, run
   `blast_sui::vault::sync` in separate transactions to finish the rate search.
2. The call settles all pending receipts in the vault for that pool and takes up
   to the specified number of active pool tokens **per ledger**. If the native
   rewards balance falls short, the entire transaction aborts. Retry separately
   with a smaller bound based on the remaining token counts in the snapshot. A bound
   below half of a ledger's active tokens, rounded up, aborts with code 30, unless that
   position is worth at most 0.001 SUI.
3. When both active positions are worth at most 30 MIST each, the vault
   writes off any remainder, removes the pool and emits `PoolUnwound`.
   Otherwise it keeps the pool listed for another recovery step.
4. Every successful step settles yield, unless another pool with active fun stake
   has an incomplete rate search, and delegates available SUI across
   eligible live pools. SUI that cannot be delegated stays liquid and counts
   toward backing. The call returns no assets. Use the final `VaultSynced`
   snapshot for balances and repeat if the departed pool remains listed.

#### Retire a departed validator without redelegating (anyone)

1. Call `blast_sui::vault::retire_departed_validator`
   with the vault, package version, system state and pool ID. Anyone can use
   a recorded departure or establish it from current validator and rate data.
   Any vault refresh or departed withdrawal records it. If a validator leaves and rejoins
   before either, and no other listed pool has a current entry, the address alone cannot
   establish departure. Anyone can then call `blast_sui::vault::record_departure` with
   the old pool ID and, as `witness_pool_id`, any other staking pool on Sui that has an
   entry for the current epoch. The witness does not have to be listed. A validator in
   its first active epoch has no entry yet. Recording moves no stake and emits
   `VaultSynced`. Run it in its own transaction, or earlier in the same PTB as the
   withdrawal. If that PTB aborts, the record rolls back too, so repeat it with the next
   attempt. `remove_validator` also needs this record.
   `remove_validator_and_forfeit_rewards` does not.
2. A successful retirement withdraws both positions to their respective
   liquid balances, removes the pool and emits `PoolUnwound`. A later
   `blast_sui::vault::sync` can delegate the proceeds.
3. The framework aborts (code 2 in `sui::balance`) when the pool holds a few MIST
   less than its last rewards claim. The positions and membership stay intact.
   Then call `blast_sui::vault::withdraw_departed_stake` with the same inputs and
   a `pool_tokens` amount, read from `active_pool_tokens` in a snapshot. It takes
   every pending receipt and up to that many active pool tokens from each ledger,
   keeps the pool listed and emits `VaultSynced`. A smaller amount succeeds where
   the whole does not, and the framework can always pay an amount too small to claim
   1 MIST of rewards. An amount above zero must take at least half of each ledger's active
   tokens, rounded up, or it aborts with code 30. Positions worth at most 0.001 SUI are
   exempt, so the last part can go in smaller steps. Code 12 means that rounding would leave funSUI short: top up a
   few MIST and retry. Each withdrawal also advances the rate search for that pool alone.
   Use zero tokens to advance the search and settle receipts without redeeming
   active tokens. Once checked through this epoch, retirement can write off at
   most 30 MIST per ledger. An incomplete search forces native redemption even
   for a small balance, including on admin removal.

#### Top up the fun reserve (anyone)

1. Call `blast_sui::vault::top_up_fun_reserve` with the mutable vault, current
   `PackageVersion` and a positive `Coin<SUI>`. It adds the full amount to
   `fun_standby` and emits `FunReserveToppedUp`. No system state or refresh
   is needed. A deposit pause or a backing shortfall leaves this call open.
2. **The contribution is permanent.** There is no protocol cap, refund, receipt
   or withdrawal right. Unused SUI stays liquid, earns nothing and never enters
   share pricing. The vault has no general reward donation function.
3. For recovery, run `blast_sui::vault::sync` after funding and check the new
   custody snapshot. With active stake, cover the backing gap plus at least
   1,351 MIST to stay above the protective unwind threshold. Partial top-ups
   accumulate. An existing shortfall closes only funSUI minting and redemption.

#### Top up the blast conversion reserve (anyone)

1. Call `blast_sui::vault::top_up_blast_reserve` with the mutable vault, current
   `PackageVersion` and a positive `Coin<SUI>`. A gas coin split works. The call
   needs no system state or refresh and stays open while deposits are paused.
   It emits `BlastReserveToppedUp` with the amount and resulting custody snapshot.
2. The contribution is permanent. It increases only `blast_reserve_sui`, leaving
   both supplies, the share price and the instant deposit limit unchanged.
   Conversion draws only a realized rounding shortfall. An admin removal that
   leaves funSUI short draws what the standby could not cover, up to 1,351 MIST above
   the funSUI supply and never more than the reserve holds. No protocol cap
   limits contributions. Nobody can withdraw unused funds.

#### Change the instant terms (Blast admin, `FeeAdmin`)

1. Call `blast_sui::vault::schedule_instant_terms` with the vault, version,
   role witness, `fee_bps`, `epoch_limit_bps`, `reward_multiplier_bps`,
   `reward_lookback_epochs` and Clock. One proposal sets all four, so repeat the current value of a term that should stay. A
   replacement restarts the fixed 48-hour wait.
2. Anyone can call `blast_sui::vault::apply_instant_terms` with the vault,
   version and Clock once ready. Before application, `CancelAdmin` can call
   `blast_sui::vault::cancel_instant_terms` with the vault, version and witness.

| Term | Start | Allowed |
| --- | --- | --- |
| `fee_bps` | 20 | 0 to 100 |
| `epoch_limit_bps` | 1,000 | 1 to 2,500 |
| `reward_multiplier_bps` | 10,500 (1.05 times) | 10,000 to 20,000 |
| `reward_lookback_epochs` | 30 | 7 to 90 |

The shared delayed events carry `blast_sui::vault::BlastSuiInstantTermsKey`, the
`BlastSuiInstantTerms` value and the vault ID. These changes leave all pause bits intact. To stop the
route at once, `PauseAdmin` sets bit 8.

#### Change the redemption fee (Blast admin, `FeeAdmin`)

1. `blast_acl::sign_in` with type argument `blast_sui_domain::FeeAdmin`.
2. `blast_sui::vault::schedule_redeem_fee` with the vault, `PackageVersion`, the
   witness, the new BPS (0 to 100), the delay in force after this change (at least
   48 hours, else code 29), and the `Clock`. A new schedule replaces a pending one and restarts its wait. A change
   of neither value aborts with code 16 from `blast_admin`'s `delayed` module.
3. After the applied delay, *anyone* calls `blast_sui::vault::apply_redeem_fee`
   with the vault, `PackageVersion`, and the `Clock`.
4. A holder of `blast_sui_domain::CancelAdmin` may call
   `blast_sui::vault::cancel_redeem_fee` at any time before it applies, even once
   ready.

The fee's lifecycle events come from `blast_admin::delayed`, typed by
`blast_sui::vault::RedeemFeeKey`, with the vault's ID as their parent.

#### List and remove validators (Blast admin, `ValidatorAdmin`)

1. `blast_sui::vault::schedule_validator` with the witness, the `pool_id`, and the
   `Clock`. Admitted and pending pools together cannot exceed 15. Rescheduling a
   pending pool restarts its wait and takes no new slot.
2. After the applied delay, *anyone* calls `blast_sui::vault::apply_validator` with
   `SuiSystemState`, the `pool_id`, and the `Clock`. The pool must be active with a
   usable current-epoch rate. It emits `VaultSynced` including the new pool, without
   refreshing the others, so their rates may predate the current epoch.
3. A holder of `blast_sui_domain::CancelAdmin` may call
   `blast_sui::vault::cancel_validator` at any time before it applies.
4. `blast_sui::vault::remove_validator` immediately discards a pending admission
   or withdraws only the selected member's positions into liquid SUI. Other pools
   keep their cached rates. Call `blast_sui::vault::sync` separately to refresh
   and delegate idle SUI. The withdrawal always gives up the reward that pool's
   stake is earning in the current epoch, on pending receipts and active stake of
   both ledgers. That costs blastSUI holders at most one epoch of yield on one
   pool's stake. An admitted pool without a rate for the current epoch aborts with
   code 13 unless it has departed, because safe mode defers rewards that removal
   would lose. Wait for a normal epoch. If removal cannot wait,
   `blast_sui::vault::remove_validator_and_forfeit_rewards` takes the same inputs
   with an `AdminWitness<blast_sui_domain::EmergencyRemovalAdmin>` instead. It accepts only an admitted pool and gives up everything that is deferred.
5. `blast_sui::vault::schedule_validator_delay`,
   `blast_sui::vault::apply_validator_delay`, and
   `blast_sui::vault::cancel_validator_delay` change the delay. It is zero only
   during setup. A new delay under 48 hours aborts with code 29.

Admission lifecycle events come from `blast_admin::delayed_set`, typed by
`blast_sui::vault::ValidatorKey`, with the vault's ID as their parent.

#### Pause and release (Blast admin)

- `blast_admin::package_admin::pause` (`PauseAdmin<BLAST_SUI_PACKAGE>`) sets any
  of four bits immediately. Bit 1 stops `blast_sui::vault::mint_fun_sui`,
  2 stops `blast_sui::vault::request_blast_sui`, and 4 stops
  `blast_sui::vault::claim_blast_sui`. Bits 2, 4 and 8 each stop direct
  issuance. Both redemptions, top-ups, `sync` and cancellation stay open.
- `blast_sui::vault::unpause` (`UnpauseAdmin<BLAST_SUI_PACKAGE>`) clears selected
  deposit bits, including bit 8. Mask 15 opens all paths at setup. The call
  aborts with `EUnguardedDelay` while the validator delay is still zero or an
  admission is pending. The fee delay is never below 48 hours.

#### Package custody and upgrades (Blast admin)

Upgrades use the generic `blast_admin::package_admin` calls typed by
`BLAST_SUI_PACKAGE`: `UpgradeAdmin<BLAST_SUI_PACKAGE>` schedules the exact digest,
waits the applied delay (48 hours at wrap), then authorizes, upgrades, and commits
in one PTB. The old version keeps serving until `blast_sui::blast_sui_package::activate_upgrade`
runs in the reviewed package. Activation aborts with `EVersionNotHigher` (27) if the
compiled version is equal to or lower than the stored version. A repair can
skip an unactivated build, for example by going from version 1 directly to 3.
Vault calls still
require equality with the active version. See the administration guide.
Run `python3 scripts/check_release_version.py upgrade blast_sui` before scheduling.
Repeat with `--scheduled` before committing to check the live version and digest.
A build that reuses the live number can serve immediately. Activate only the
reviewed package ID and record its compiled version.

#### Wallet corrections (Blast admin)

Both calls require the current `PackageVersion`, the shared vault and an
`AdminWitness<MetadataAdmin>` obtained with `blast_acl::sign_in`. Changes
take effect immediately, including during deposit pauses. The vault borrows
the matching sealed cap and keeps it after each call.

- `blast_sui::vault::update_coin_metadata<CoinType>` takes the mutable
  Coin Registry `Currency<CoinType>` for `FUN_SUI` or `BLAST_SUI` and writes
  `name`, `description` and `icon_url` together. The symbol stays fixed.
- `blast_sui::vault::update_receipt_display` takes the mutable shared
  `Display<BlastSuiDepositReceipt>` and writes `name`, `description`,
  `image_url` and `link` for all receipts. Individual receipt objects stay
  unchanged. The image starts as
  `https://www.blast.fun/api/v1/lst/receipts/{id}/image`, where Display fills in
  the receipt's ID: a live SVG of the time left to claim.

Every field is replaced, so pass the current value of the ones you keep. A name
or description must be non-empty (`EEmptyMetadataField`). Web URLs must start
with `https://` or `http://`, continue after the scheme and contain only printable
ASCII without spaces. Percent-encode other characters. Coin icons and the receipt
image also accept `data:image/<subtype>;base64,<payload>`. The subtype starts
with a letter or digit and may also contain dots, plus signs and hyphens.
Use standard Base64 with padding when needed and no line breaks. The contract
checks the format. Verify the artwork and wallet rendering before submitting it.
The receipt link accepts web URLs only. Invalid formats abort with `EInvalidMetadataUrl`.

### Economics

All amounts are atomic units (MIST for SUI, 10^-9 of a coin for funSUI and
blastSUI). BPS are out of 10,000.

- **funSUI**: mint `x` SUI → `x` funSUI; redeem `x` funSUI → `x` SUI. No fee, no
  rounding. funSUI earns nothing.
- **blastSUI value**: one blastSUI is worth `A_b / B` SUI at the conservative
  valuation.
- **Claim**: the receipt's stake converts natively to `pool_tokens`; then
  `contributed_sui = floor(pool_tokens * rate_sui / rate_pool_tokens)` at that
  receipt's own pool's rate and
  `blast_out = floor(contributed_sui * B / (A_b + Y))`, with `A_b`, `Y` and `B` measured
  after the refresh and before the deposit joins. `Y = max(0, A_f - F - R - fun_standby_owed)`
  is the fun yield that the sweep left behind, normally a few MIST. A later sweep pays it to
  every share, so new shares pay for it too. `blast_out` must be positive
  and at least `min_blast_out`.
- **Instant quote**. With `A = A_b + Y`, for input `D` in MIST, the flat fee is
  `fee = ceil(D * fee_bps / 10,000)` and `net = D - fee`. With `P` the
  estimated next posting, the posting charge is
  `charge = ceil(net * P / (A + net + P))`. A quote needs `P <= u64::MAX - A - net`,
  or the mint aborts with code 28. A recorded growth of `u64::MAX` aborts with code 31. The output is
  `floor((net - charge) * B / (A + fee + charge))`. Both charges raise the value
  of pre-existing shares including locked seed. Count gross input once. Future
  postings accrue to all shares, including those just minted.
- **Posting estimate `P`**. Take all stake now earning at live pools, in fun and
  blast custody together, because fun yield reaches blastSUI. Multiply it by the
  largest recorded growth (a fraction of 10^18, between two consecutive usable rates of
  any listed pool within the last `reward_lookback_epochs` epochs) and by
  `reward_multiplier_bps / 10,000`, rounded up. A growth and `P` each stop at `u64::MAX`. Reserve top-ups and share supply do not change it.
  Dev-inspect the mint and read `posting_charge_sui` instead of rebuilding it.
- **Instant example with the 20 BPS default**. `A` = 10,000 SUI, `B` = 10,000 blastSUI, 355,000 SUI of fun
  backing, a 2% yearly rate. One epoch posts 20 SUI, so `P` = 21 SUI at 1.05 times. A 1,000
  SUI deposit pays `fee` = 2 SUI and `charge` = 1.901987477 SUI for 995.709487927
  blastSUI. Redeeming right after the 20 SUI post returns 997.709517997 SUI.
- **Redemption** of `s` blastSUI: `gross = floor(s * A_b / B)`,
  `fee = max(ceil(gross * redeem_fee_bps / 10,000), loss)`, `net = gross - fee`. `net`
  must be positive and at least `min_sui_out`. The fee stays in blast custody,
  where it first covers `loss`; the rest raises the share price.
  `loss` is what native rounding takes when active stake pays: up to 46 MIST
  across 15 positions, and zero otherwise. At 2 BPS it can matter only below about
  230,000 MIST. Leave that room in `min_sui_out` when the applied fee is zero.
  Because the seed shares are never presented, every redemption is partial and
  pays the fee.
- **Redemption fee**: default 2 BPS, maximum 100 BPS (1%), changed by `FeeAdmin`
  after its delay. At zero, only native rounding losses are charged.
- **Dust**: share minting and gross redemption round down and fees round up.
  These remainders favor existing holders. Native conversion and redemption
  can reduce backing as described under **Custody model**. Over-withdrawn SUI
  stays liquid in the ledger.
- **Picks**: a pick directs stake only. Yield from every pool is shared by every
  blastSUI holder, and a pick pays no one.
- **Yield**: blast custody keeps its own staking rewards, what is left of every
  redemption fee after native rounding, and fun custody's yield above `F + R` and the standby's debt. The locked
  seed shares earn their pro-rata part forever.
- Example: `A_b` = 1,050 SUI, `B` = 1,000 blastSUI, fee 2 BPS. Redeeming 10
  blastSUI gives `gross` = 10,500,000,000 MIST, `fee` = 2,100,000 MIST, `net` =
  10,497,900,000 MIST.

### Time rules

- Native stake requested in epoch `E` activates at `E + 1`. A receipt can be
  claimed when `activation_epoch <= current epoch`.
- Claims require a current rate for every live pool. In safe mode retry after
  a normal epoch. A departed pool can use its final rate once the vault has
  checked through the current epoch. If either ledger has pending stake that
  activated before that final rate, it may have unbooked rewards. Claims and
  instant mints wait until `blast_sui::vault::withdraw_departed_stake`,
  retirement or a blastSUI redemption settles them. Stake activating at the final
  rate has earned no later rewards and is already counted at principal.
- `blast_sui::vault::create` requires the pool to have a usable current-epoch
  rate entry.
- A redemption-fee change or validator admission waits the delay applied when it
  was scheduled. Validator removal has no delay.
- New SUI is delegated only in an epoch with a current rate; in a safe-mode
  epoch it stays liquid (still counted at face value) until a later call.
- Cancellation has no time limit and no epoch requirement.

### Reading state

The vault has no public getters; read object content over RPC, or use events.

- Vault fields: `validators` (the listed pools, any pending admissions, and the
  delay), `pool_rates`, `fun_custody` and
  `blast_custody` (`liquid_sui`, and `positions`, each with `pending_stakes`,
  `active_stake`, `active_sui`), `fun_standby`, `fun_standby_owed`, `blast_reserve`, `redeem_fee` and `instant_terms` (each
  with `value`, `delay_ms` and any pending change), `instant_epoch`, `instant_epoch_sui`,
  and `reward_history` (`from_epoch`,
  `checked_through_epoch`, `rates`, the latest usable rate of each pool, `gaps`, up to one verified interval without a usable rate per listed pool, and `postings`, each
  with `epoch` and `growth`). `postings` holds only those larger than every later one, so the
  first with `epoch` in the lookback is the largest. `retired_peaks` saves up to
  90 epoch maxima for backfill. `unverified_epoch` is zero or the most recent
  epoch whose baseline retirement could not verify.
- Each entry in `pool_rates` stores `sui`, `pool_tokens` and `departed`.
  `epoch` identifies the applied rate. `checked_through_epoch` records how far
  the vault has checked for a newer rate, including epochs with no usable entry.
- Supplies: the `total_supply` of the treasury caps under the vault's dynamic
  object fields `TreasuryKey<FUN_SUI>` and `TreasuryKey<BLAST_SUI>`, or
  `fun_supply` and `blast_supply` at the time of a given snapshot.
- The blastSUI price in a `custody` snapshot is `A_b / B`. Start with `blast_liquid`,
  add each pool's `blast_position.pending_sui` and `blast_position.active_sui`,
  then divide by `blast_supply`. Exclude `fun_standby_sui` and `blast_reserve_sui`. Check the epoch on each
  applied rate against the transaction epoch. Earlier rates give a cached
  valuation. Admission, admin removal and isolated retirement leave other rates unchanged.
  Check `pool_rates` for `departed` before offering a deposit. A final rate
  can have the current epoch even though the pool has left.
- For a refreshed snapshot, dev-inspect `blast_sui::vault::sync` and read its
  `VaultSynced`. A long gap can require more than one committed sync. For an
  exact quote, dev-inspect the intended claim or redemption with a zero minimum.
- Validators: derive each from its pool ID through the Sui system state;
  `VaultCreated` records the first.
- A receipt: `vault_id` and `staked_sui` (`pool_id`, `stake_activation_epoch`,
  `principal`).
- Locked seed: `VaultCreated.locked_blast_sui`.

### Events

Every event is wrapped in the envelope `blast_sui::blast_events::Event<T>`;
filter on the envelope type with the payload as its type argument.

Snapshot types embedded in most events:

- `blast_sui::events::VaultCustody`: `fun_liquid`, `blast_liquid`, `fun_standby_sui`, `blast_reserve_sui`, `pools`,
  `fun_supply`, `blast_supply`.
- `blast_sui::events::PoolSnapshot`: `pool_id`, `exchange_rate`, `fun_position`,
  `blast_position`, one per listed pool.
- `blast_sui::events::PositionCustody`: `pending_sui`, `active_pool_tokens`,
  `active_sui`. A ledger's assets are its liquid plus every position's
  `pending_sui + active_sui`.
- `blast_sui::events::ExchangeRate` contains the applied entry's `epoch`,
  `sui_amount` and `pool_token_amount`. Its epoch can be older than the
  transaction on a backfill, a departed pool or an unrefreshed snapshot.

| Event | Emitted by | Key fields |
| --- | --- | --- |
| `blast_sui::events::VaultCreated` | `create` | `vault_id`, `validator`, `pool_id`, `fun_reserve_sui`, `bootstrap_sui`, `locked_blast_sui`, `redeem_fee_bps`, `custody` |
| `blast_sui::events::CoinMetadataUpdated<CoinType>` | `update_coin_metadata` | `vault_id`, `currency_id`, `name`, `description`, `icon_url` |
| `blast_sui::events::ReceiptDisplayUpdated` | `update_receipt_display` | `vault_id`, `display_id`, `name`, `description`, `image_url`, `link` |
| `blast_sui::events::FunSuiMinted` | `mint_fun_sui` | `pool_id`, `sui_in`, `delegated_sui`, `custody` |
| `blast_sui::events::FunSuiRedeemed` | `redeem_fun_sui` | `fun_in`, `custody` |
| `blast_sui::events::BlastSuiDepositRequested` | `request_blast_sui` | `receipt_id`, `vault_id`, `pool_id`, `principal_sui`, `activation_epoch`, `custody` |
| `blast_sui::events::BlastSuiDepositClaimed` | `claim_blast_sui` | `receipt_id`, `principal_sui`, `contributed_sui`, `claimed_pool_tokens`, `blast_out`, `custody` |
| `blast_sui::events::BlastSuiInstantMinted` | `mint_blast_sui_instant` | `pool_id`, `sui_in`, `fee_bps`, `fee_sui`, `posting_charge_sui`, `blast_out`, `delegated_sui`, `custody` |
| `blast_sui::events::BlastSuiDepositCancelled` | `deposit_receipt::cancel` | `receipt_id`, `vault_id`, `principal_sui`, `returned_sui` (no snapshot: the vault is untouched) |
| `blast_sui::events::BlastSuiRedeemed` | `redeem_blast_sui` | `blast_in`, `gross_sui`, `fee_sui`, `net_sui`, `custody` |
| `blast_sui::events::FunYieldSwept` | any refresh that moves yield | `swept_liquid_sui`, `swept_active_sui`, `swept_sui`, `custody` at that point |
| `blast_sui::events::PoolUnwound` | completed `recover_departed_validator`, `retire_departed_validator` or removal of an admitted pool by `remove_validator` or `remove_validator_and_forfeit_rewards` | `pool_id`, `custody` after it left. The next settlement refills the fun buffer, so read reserves from `VaultSynced` |
| `blast_sui::events::RewardGrowthRecorded` | `record_reward_growth` or `mint_blast_sui_instant`, on a batch or search advance | `from_epoch`, `checked_through_epoch`, `growth` (the largest recorded in the lookback so far) |
| `blast_sui::events::VaultSynced` | `sync` and `recover_departed_validator` (after refresh), `withdraw_departed_stake` and `record_departure` (selected pool only), `remove_validator`, `remove_validator_and_forfeit_rewards` and `apply_validator` (without refresh) | `custody`. A listed pool's validator may already have left |
| `blast_sui::events::FunReserveToppedUp` | `top_up_fun_reserve` | `sui_in`, `custody` |
| `blast_sui::events::BlastReserveToppedUp` | `top_up_blast_reserve` | `sui_in`, `custody` |

Events for the redemption fee, the instant terms, the validator list, pauses and upgrades come from `blast_admin`
without an envelope. Snapshots show custody at emission. A yield sweep can
precede later withdrawals and delegation. Recovery emits `PoolUnwound` only on
retirement, before settling yield and delegating. Use its final `VaultSynced`
for the settled balances. Admission, admin removal, isolated withdrawal,
isolated retirement and reserve top-up can include cached rates. Read the resulting vault for final
balances and use `sync` for a refreshed snapshot. Link receipts by `receipt_id`.

### Aborts

Codes are plain `u64` values, raised in the `blast_sui` module that detects them
(`vault`, `custody`, `math`, or `deposit_receipt`).

| Code | Name | Typical flow | Fix |
| --- | --- | --- | --- |
| 0 | `EZeroAmount` | any mint, redeem, top-up, recovery | pass a positive amount or recovery bound |
| 1 | `EInvalidShareAmount` | redeem blastSUI | cannot exceed supply (unreachable in practice) |
| 2 | `EZeroBlastShares` | claim, instant mint | the deposit rounded to zero shares |
| 3 | `EZeroSuiRedemption` | redeem blastSUI | redeem more shares |
| 4 | `EValidatorNotAccepted` | mint funSUI, request, claim, instant mint, record a departure, remove, recover or retire validator | pick a live listed pool for deposits or cancel a receipt for a departed pool |
| 5 | `EValidatorNotActive` | create, apply validator | choose an active validator |
| 6 | `ENonzeroInitialSupply` | create | treasury caps must have zero supply |
| 7 | `ESlippageExceeded` | claim, instant mint, redeem blastSUI | refresh the quote and review the minimum |
| 8 | `EInsufficientNativeRedemption` | redemptions | liquid SUI and all positions cannot cover this amount. Retry with a smaller amount |
| 9 | `EBlastAssetsDepleted` | claim, instant mint, redeem blastSUI | blast custody holds nothing to price shares |
| 10 | `EBootstrapBelowNativeMinimum` | create | seed at least 11.1 SUI |
| 11 | `ERedeemFeeAboveMaximum` | schedule fee | at most 100 BPS |
| 12 | `EFunBackingBelowSupply` | funSUI mint or redeem, recovery that would cause or deepen a shortfall | fun custody fell below supply. Other calls stay open; fund `blast_sui::vault::top_up_fun_reserve` separately, then sync. With active stake cover the gap plus at least 1,351 MIST |
| 13 | `EStaleExchangeRate` | claim, instant mint, create, apply or remove validator, mint or redeem funSUI, redeem blastSUI, recovery | sync to cover skipped epochs or wait for a current rate. For a claim or instant mint, also settle or retire a departed pool |
| 14 | `EBlastDepositBelowNativeMinimum` | request, instant mint | deposit at least 1 SUI |
| 15 | `EBlastDepositNotActive` | claim | wait for `activation_epoch` |
| 16 | `EWrongReceiptVault` | claim | the receipt belongs to another vault |
| 17 | `EZeroSuiAfterFee` | redeem blastSUI | the fee consumed the payout; redeem more |
| 18 | `EWrongDelegationPool` | request, or any call that stakes | the validator address now runs a different pool than the listed one; pick another pool, redeem, or cancel |
| 19 | `EUnguardedDelay` | `blast_sui::vault::unpause` | raise the validator delay above zero and clear pending admissions first |
| 20 | `EMaxValidatorsReached` | schedule validator | remove or cancel one first |
| 21 | `EValidatorStillActive` | withdraw departed stake, record a departure, recover or retire departed validator | check membership and current pool entries. To record a departure, the listed pool must have no entry this epoch and the witness must have one |
| 22 | `EIncompatibleUpgradePolicy` | unpause | review native upgrade custody before opening deposits |
| 23 | `EInvalidInstantTerms` | schedule instant terms | keep every term within its range |
| 24 | `EEmptyMetadataField` | update coin metadata, update receipt display | pass a non-empty name and description |
| 25 | `EInvalidMetadataUrl` | update coin metadata, update receipt display | use a printable ASCII HTTP(S) URL without spaces or a Base64 image data URL for artwork |
| 26 | `EInstantDepositLimitExceeded` | instant mint | deposit less, wait for the next epoch or use the receipt route |
| 27 | `EMissingRewardHistory` | instant mint | call `record_reward_growth` until it emits nothing. Wait for two usable rates and for any `unverified_epoch` to leave the lookback, or use the receipt route if bit 2 is clear |
| 28 | `EPostingEstimateTooLarge` | instant mint | the largest recent reward growth is too large to price; use the receipt route or wait until it leaves the lookback |
| 29 | `EDelayBelowMinimum` | schedule redemption fee, schedule validator delay | pass a next delay of at least 48 hours |
| 30 | `EPartialWithdrawalTooSmall` | departed withdrawal, departed recovery | take at least half of the larger active token count, rounded up, or pass zero to `withdraw_departed_stake`. Positions worth at most 0.001 SUI are exempt |
| 31 | `ERewardGrowthCapped` | instant mint | a pool's rate grew about 18.4 times or more in the lookback; use the receipt route or wait until it leaves the lookback |

A version mismatch aborts with code 9 from `blast_admin::package_version`.
Rebuild the PTB against the package whose compiled version matches the shared
version. A paused deposit aborts with code 21 from the same module. A role
failure in `blast_acl::sign_in` aborts with `blast_admin` code 1 or 5.

### Pitfalls

- `blast_sui::vault::request_blast_sui` stakes the whole coin. Split the exact
  amount first; the minimum is 1 SUI.
- Call `deposit_receipt::keep` in the same PTB as the request. A TransferObjects
  command on the receipt fails, and an unconsumed receipt aborts the PTB.
- A receipt cannot be given to another account; only the requesting account can
  claim or cancel it.
- A claim in the request's epoch or in a safe-mode epoch aborts (codes 15, 13).
- funSUI does not earn yield; blastSUI does.
- Exits ignore the pool you picked: they follow the vault's order.
- The blastSUI price uses a conservative valuation at the cached rates. Always
  set `min_sui_out` and `min_blast_out`, ideally from a dev-inspect of the same
  call.
- The fee applies to every blastSUI redemption, however small or large.
- Vault calls take the shared `Vault` mutably, so vault transactions are
  sequenced through consensus.
- Use the approved active package ID. Keep using the old ID after commit until
  the successor activates. A version match alone does not identify a package.
  Receipt cancellation remains independent of the shared version.

### Q&A

**What is the difference between funSUI and blastSUI?** funSUI is always worth
exactly 1 SUI and earns nothing. blastSUI is a share of blast custody whose SUI
value grows with staking rewards, including the rewards on the SUI backing
funSUI.

**How long until my deposit becomes blastSUI?** The instant route returns the
coin in the deposit transaction. On the free route, your stake
activates at the next epoch. Claim with `blast_sui::vault::claim_blast_sui`
when the pool is live and the vault can price all rewards. See **Time rules**.
If the pool has departed, cancel the receipt.

**Can I get my SUI back before claiming?** Yes. `deposit_receipt::cancel`
returns your full principal and any rewards the pool can pay, without touching
the vault.

**What does redeeming blastSUI cost?** `ceil(gross * redeem_fee_bps / 10,000)`
MIST, or the native rounding loss of at most 46 MIST when that is larger. The rate
starts at 2 BPS and can never exceed 100 BPS. What native rounding does not take
stays in the vault for the remaining holders.

**Is funSUI always redeemable one-to-one?** A successful redemption returns
exactly one MIST per unit with no fee. Stake at a departed pool also pays, after
everything else. If the framework cannot pay that pool's last rewards, draw it in
parts with `blast_sui::vault::withdraw_departed_stake` and redeem again.

**Which validators does the vault use, and can they change?** The pools in
`validators`, up to 15. Blast admits a pool after a delay and can remove one at once.
Each deposit picks one of them, and all holders share the yield.

**What happens if a validator leaves the active set?** The vault keeps that
pool in backing and pays exits from its active stake last, after liquid SUI and live stake.
Anyone can recover the stake and redelegate it. An exit that needs the departed
stake can still require partial recovery first. blastSUI claims and instant mints
may have to wait until it settles pending rewards.
Receipt owners can still cancel.

**Can Blast pause the vault or take user funds?** Blast can pause deposits only:
funSUI mints, blastSUI requests, claims and direct issuance. Redemptions, reserve top-ups, and receipt
cancellation never pause, and no call withdraws funds for anyone but coin holders
and receipt owners. Blast's `UpgradeAdmin<BLAST_SUI_PACKAGE>` can upgrade the
package after its 48-hour delay.

**How do I compute the blastSUI to SUI rate?** Divide blast custody's assets
(`blast_liquid` plus every pool's `blast_position.pending_sui` and
`blast_position.active_sui`) by `blast_supply` in a dev-inspected `sync`.
Check each applied rate's epoch against the transaction epoch. A snapshot
can still include cached rates. For a payout quote, inspect the redemption.

**Why can't blastSUI supply reach zero?** Creation sends the bootstrap shares to
`0x0`, where no one can redeem them. This removes every empty-vault edge case,
and those shares keep their pro-rata part of the vault forever.
