# 0150. Isolated retirement of departed staking pools

- Status: proposed
- Date: 2026-12-12

## Context

Native withdrawal of active stake can fail. A failure during shared refresh
can also block unrelated deposits and withdrawals. A safe-mode epoch can
follow several rewarded epochs without a refresh.

## Decision

Amend ADR 0141. Record a confirmed departure until retirement, even if the
validator address rejoins or a safe-mode epoch hides the rate comparison. A refresh
and a partial withdrawal both record it. The framework offers packages no way to read an
active validator's pool ID. If the only pool with a current rate leaves and its validator
rejoins before either call, the listed pools cannot show the departure. Anyone can
then record it with `record_departure` and any other staking pool that has a rate for
the current epoch. That rate proves the epoch change wrote rates for every active pool
that was already active before it. A pool needs a current rate for admission, so a listed
pool is never in its first epoch, and one without a rate has departed. Safe mode offers
no such proof.
Keep all departed positions in backing. Skip them during protective unwinds,
delegation and activation. Refresh never withdraws from or retires a departed pool.

A blastSUI redemption first withdraws the pending receipts of every departed pool on both
ledgers, then sweeps and prices. A receipt always pays at least its principal, because the
framework caps its reward at what the pool holds, and an inactive pool's withdrawal skips the
bookkeeping that could fail. So this cannot block the exit, unlike redeeming active stake.

Pay exits from every position that the price counts. Draw on departed
positions last, only when liquid SUI and all listed live stake fall short. An
exit that live backing covers never redeems a departed pool's active stake, so its
native failure cannot block that exit. An exit that needs departed stake would
otherwise abort for lack of funds. A common price cannot guarantee the same
liquidity for every exit. Earlier exits can consume healthy backing and leave a
later holder waiting for recovery of the departed stake.

Anyone can retire one confirmed departure. Validator admins use the same
isolated withdrawal for any admitted member and can discard a pending admission
without a refresh. Isolated retirement keeps the native proceeds liquid in each ledger until
a later operation delegates them. Any native failure rolls back only the attempted
transaction, so operators should retire one pool per transaction.

Anyone can also recover one confirmed departure and redelegate in one
transaction. Recovery checks the final rate search before valuing dust,
settles pending stake and bounds active withdrawals separately on both ledgers.
Only when both positions reach the existing rounding margin does it retire
the pool. Each successful step settles yield against the updated backing
before delegating idle SUI to eligible pools. The vault keeps one blastSUI
share price and preserves the funSUI reserve. Callers cannot redirect funds.
A native abort requires a smaller withdrawal in a separate transaction.
Keep the isolated operations available so an unrelated refresh failure cannot
prevent withdrawal of the departed stake.

A live pool a few MIST short of its last rewards should not block the vault. The protective unwind
and the first visit of every exit leave tokens worth up to 0.001 SUI in a position. Their share of
the rewards stays unclaimed. It covers a 30 MIST shortage once rewards are 0.003% of the stake's
value, which one epoch normally adds, and at least one MIST before that. Remainders in all fifteen
pools together stay below the 0.1 SUI fun reserve. Only an exit that still falls short takes them,
at live pools before it turns to departed stake.

Removal cannot leave a position. It first checks the pool's rate through this epoch, also in safe
mode, and writes off tokens worth at most 30 MIST per ledger instead of claiming them, which leaves
at least one MIST of rewards unclaimed. With more than 32 unchecked epochs, `sync` must finish the
search first, or removal attempts the whole claim.

Withdrawal pays at the current epoch's rate, so retirement and admin removal give
up the reward that the pool's stake is earning in that epoch. Removal of a live
pool in a normal epoch costs blastSUI holders at most one epoch of yield on that pool's
stake, pending and active. In safe mode the latest usable rate is older, and the rewards of
every epoch since then are held back, so removal would give those up too. `remove_validator`
therefore rejects a pool without a rate for the current epoch, unless it has departed and earns
nothing more. An urgent removal uses `remove_validator_and_forfeit_rewards`, under its own `EmergencyRemovalAdmin` role.

The framework aborts a full redemption when the pool holds a few MIST less
than its last rewards claim. Move cannot catch that abort, and a package cannot
read the pool's rewards balance in advance. Anyone can therefore call
`withdraw_departed_stake` to settle all pending receipts and take a chosen number
of active pool tokens while the pool stays listed. A partial redemption claims
proportionally less, and one too small to claim 1 MIST of rewards cannot fail for
lack of them. Each call checks up to 32 more epochs of this pool's rates, even
with a zero token bound, which settles receipts without touching active tokens.
After checking through this epoch, retirement may send an active remainder
worth at most 30 MIST per ledger to `0x0` and free the list slot. With an
incomplete search, retirement attempts native redemption regardless of size.

A partial withdrawal must take at least half of each ledger's active tokens,
because every native redemption can lose a few MIST and anyone can call it. A
position worth at most 0.001 SUI is exempt. That bounds what small steps can lose
there, and lets an operator drain a remainder whose rewards the pool cannot pay.
A zero bound and exact exits are not subject to this floor. When a pool's rewards
are too small for the exemption to help, it stays listed until it can pay.

When the current entry is unusable, check up to 32 epochs after the last
checked epoch. Preserve the rate epoch separately from search progress.
A final rate recorded at departure still values active stake. Claims require
current rates for live pools and complete rate searches for departed pools.
Pending stake booked at principal can hide rewards on either ledger. If it
activated before a departed pool's final rate, claims and instant mints wait
until it is settled, because an understated price would over-mint. A blastSUI
redemption settles it. Active stake in any pool pays only after the rate search has reached the
current epoch, because a later rate could be lower and an early exit would be overpaid. FunSUI
mints and redemptions wait for the same search on pools with active fun stake, and no fun yield
moves until it is done. Each successful `sync` keeps up to 32 epochs of progress and never waits
for the search, so the wait is finite. For a long gap, sync in separate transactions, because an
exit that still aborts undoes the syncs in its own. During safe mode a completed search can also
reveal a rate later than a pending activation at a live pool. Delay blastSUI
redemption until those rewards settle. Stake activating at the latest verified rate has earned no
later rewards. Round the retained pool tokens up to cover fun backing and
measure yield by the actual fun debit.

## Consequences

An unchecked rate gap blocks blastSUI redemption if a pool holds active stake, or if a
live pool holds pending stake activated before the current epoch. Anyone can
advance the search with sync, even during a prolonged safe mode. A departed pool's
receipts delay claims and instant mints until they settle, never redemptions.

An exit that needs departed stake still aborts if that one native redemption
fails. The holder then draws the pool in parts in the same or an earlier
transaction.
Operators should monitor pool membership and rates, retry retirements
separately and keep the cancellation route visible.

## Sources

| Short ref | Full commit |
| --- | --- |
| `sui@06734f6` | `06734f6ff0af45d8632a14a4dc4b100197f6b1a2` |

At this Sui revision, see `crates/sui-framework/packages/sui-system/sources/`.
`sui_system.move` exposes the validator and pool exchange-rate accessors.
`staking_pool.move` computes withdrawals of pending and fungible stake.
`validator.move` emits the native redemption event.
