# 0148. Boosts closure, recovery and release identity

- Status: proposed
- Date: 2026-12-12, revised 2026-12-17 and 2026-12-22 for the remaining audit findings
- Amends: [0118](0118-limit-priced-vault-orders-and-a-widening-unwind-bound.md),
  [0120](0120-priority-gas-for-emergency-reductions-and-unwind.md),
  [0121](0121-reviewed-recovery-after-a-forced-venue-reduction.md),
  [0122](0122-bounded-profit-realization-before-redemption.md),
  [0123](0123-successor-activated-boosts-upgrades.md),
  [0130](0130-protected-permissionless-shutdown.md)

## Context

A minimum trade size makes small residual positions hard to redeem. Closing
an entire product is irreversible. Holders also need predictable treatment
of the maintenance reserve when a share carries a terminal claim on it.

## Decision

Apply this decision to the fresh Boosts lineage in ADR 0142. Leave existing
immutable deployments alone. Require product approval of the payout change
before publishing. This amends protected distribution and the closure trigger
in ADR 0130.

Reject a mint that leaves circulating supply collectively below the ordinary
redemption minimum. Let a redemption leave such a remainder: refusing it would
let anyone holding one share block the last large exit. Those shares settle
through protected shutdown. When the position is size-locked, for whatever
reason, allow any caller to start a 48-hour notice. Verify the same size lock
again after the delay. Supply changes, changes in base during rebalance and
reviewed rebaselines reset the observation, so a mint that restores the minimum
saves the vault. No one can restart the timer by repeating a valid observation.
ShutdownAdmin can still act at once. Emit `ClosureNoticeStarted` when a clock
starts and `ClosureNoticeCleared` when one is removed, so holders can follow it
from events alone.

Price new shares against full equity. Cap credited contribution by the deposit
net of fees and by both equity and active NAV gains. Keep exposure sizing and
active redemption on NAV excluding the admitted reserve. Immediate redemption
can therefore return less than the mint cost even before trading costs.
Disclose this difference and simulate the chosen reserve ceiling before launch.

Release the reserve into terminal equity. In protected shutdown, permanently
segregate only the locked seed fraction, rounding holder cash down. Preserve
administrator-approved distribution of all recovered cash to circulating
shares, including the seed subsidy. When only seed shares remain, admin
recovery stays unchanged.

Accept better-than-limit fills. Charge a buy its actual quote against the
notional cap. Charge a sell no more than its filled base at the reserved price,
the upper edge of the bound the order was sized under: price improvement on a
sell helps holders and must not fail the order. Size active requests against
remaining order capacity.

Keep minimum holder operations servable at any live cap. The order cap bounds
price impact per order; it must not be able to close the exit. A holder order,
meaning one of a mint or an ordinary redemption, may always fill up to one
sixteenth of two minimum operations, rounded up to a lot, even above the cap.
Two minimums, because any holding of at least one minimum can then leave without
stranding a remainder. Larger holder requests, rebalances and the increases of
profit maintenance stay under the cap. The alternative, requiring
`min_order_lots` to be at most sixteen, cannot hold: the calibrated NVDA minimum
is 65 lots.

Let a redemption realize the cash it is owed. Share value counts unrealized
profit and the venue does not release it, so a proportional close can leave too
little cash. After that close, the redemption closes and reopens the same base,
up to eight rounds, until the venue releases the payout. ADR 0122 records the
terms. Stop a rebalance
at the first checkpoint that meets the existing progress rules.
Execute one proven close-only IOC
per unwind transaction so another order cannot roll back progress on a thin
book. This can require more transactions. Only whole lots can trade. Account
for proven local funding after reporting unknown history. Direct settlement
or a compatible venue grid may still be necessary for residual exposure.

RiskAdmin can adopt a lot change against an order-free aligned position.
Reconcile attributable prior funding on the new grid with local settlement.
It can adopt a lot change together with a forced reduction when the reduced
base is whole lots on the new grid. Rejecting the pair would leave an active
vault with no recovery except irreversible shutdown. Position growth, a side
change, resting orders and free-cash moves stay refused.
Protected entry can accept a grid change only if the entire position fits,
no orders rest and the account facts are unchanged.
Bind RiskAdmin approval to a digest of the vault ID and both reviewed
checkpoints. Cap and emit the net historical collateral movement in raw
IFixed units. Offsetting gross movements cannot be inferred from that net.
Book the funding settled before a forced reduction through the reserve. A
checkpoint pair cannot separate it from realized PnL, so RiskAdmin states the
reviewed amount from venue history and the contract bounds it. The move of the
cumulative rates over the edge fixes the sign. The magnitude is clamped between
that move on the base that remains and on the base first stored, because the
venue may have settled before or after the reduction. A reviewed value of zero
books the lower bound. The same reserve and deficit rules as any settlement
apply, netted with the local settlement, and the event carries the amount. The
rest of the collateral change is realized PnL and stays in NAV.
Two checkpoints cannot show a rate that moved and came back. The true amount can
then lie outside the range, by at most the funding that the removed base settled
before the reduction. That part stays in NAV instead of the reserve. Keep it small:
synchronize often, and rebaseline soon after a reduction.

Let anyone close a vault that venue drift has frozen for 48 hours. A
liquidation, auto-deleveraging or lot change that synchronization cannot
explain refuses every mint, redemption and rebalance, and before this change
only RiskAdmin or ShutdownAdmin could end that. `begin_drift_shutdown` starts a
notice when the stored checkpoint cannot explain the live account. Tie the
notice to the unresolved state, not to one position: later liquidations must not
restart the clock. Remove it on any clean synchronization or rebaseline. After
48 hours the same call starts closure, emits `CheckpointDrifted` and
`ProtectedShutdownBegun`, and adopts the live account, so later funding is
booked from a known baseline. Refuse resting orders and exposure on the wrong
side, because no close can finish from them. Read no prices, so that a paused
market cannot keep the exit shut.

Pay out a drift closure in protected mode. Holders receive their pro-rata share
and the seed's share stays locked, so nobody gains by letting a vault drift or by
starting the clock. An outsider cannot create drift at will: every deposit into,
withdrawal from or order on the venue account needs the vault's own authority cap,
and a liquidation needs a position below maintenance margin. The mainnet ABI,
read on 22 December 2026, agrees. The one call that lets anyone change the account
without that cap or Aftermath's own executor object, beyond settling funding, is
`close_position_at_settlement_prices`. It works only once Aftermath has closed the
market, and there a closure is the right outcome.

Keep a closing vault at ordinary gas for its first hour. Aftermath adds a flat
taker fee to fills in a transaction priced above the reference gas price, and
holders pay it. ADR 0120 let any caller trigger that fee on any close. The core
now calls a close overdue one hour after shutdown began, and only an overdue
market close may pay priority gas. Closed-market settlement places no order and
stays unrestricted. Emergency rebalances keep their exemption.

Cap the admin's share of fees at half in `new_vault_policy`. The previous limit,
the whole fee, let a policy leave the reserve without fee income.

Use the shared `PackageVersion` as the only version, as every other Blast package does
([ADR 0149](0149-upgrades-activate-from-new-bytecode.md)). `Protocol` keeps only the accepted partners.
An earlier revision of this decision kept a separate generation in `Protocol` and a marker type per
build. It is removed: two version systems cost more to operate than the marker saved.

## Alternatives considered

- **Keep refusing a redemption that leaves sub-minimum shares.** Rejected: one
  share given away blocks the last large holder until the dust holder agrees.
- **Pay a redemption only what the venue releases.** Rejected: it discounts an
  exit for a reason the holder cannot see, and the discount goes to those who stay.
- **Ask holders to call `realize_profit` first.** Rejected as the only route: it
  needs a separate transaction, charges every holder, and can stall. It stays
  available as maintenance.
- **Derive the historical funding from the stored base alone.** Rejected as an
  exact amount: it overstates the funding whenever the venue settled after the
  reduction. It is kept as the upper bound.
- **Book any signed amount RiskAdmin states.** Rejected: it would be exact when the
  rate turned back, but one role could then move the whole reserve into NAV, or NAV
  into the reserve. The range costs a small, known error instead.
- **Watch for drift off chain and rely on an administrator.** Rejected as the only
  exit: monitoring stays, but a holder's exit must not need our keys.
- **Restart the drift notice when the position changes again.** Rejected: a falling
  market liquidates in steps, and each step would lock holders in for longer.
- **Cap a close at the reference gas price for good.** Rejected: under lasting
  congestion a closing vault could then make no progress, the case ADR 0120 fixed.
- **Refuse sells above the cap and ask for a larger cap.** Rejected: a bid
  resting above the reference would then block an exit or a deleveraging step.

## Consequences

- Anyone left with sub-minimum shares can be settled 48 hours after the notice.
  Those holders still receive their share of terminal cash.
- The redeemer pays the trading cost of realizing its own payout, bounded by
  `minimum_collateral`. Those who stay keep their full claim and exposure.
- A redemption can place up to 16 further orders. A redemption above the hard
  cap, on a losing position, or larger than eight rounds can free still fails
  with `redemption_exceeds_releasable` and needs a rebalance, a larger order cap
  or a smaller size. A claim smaller than its own conversion cost fails in the
  payout quote.
- A minimum holder order can exceed the live cap by up to the guaranteed slice.
- RiskAdmin's statement of historical funding is bounded, not proved. After a rate
  that turned back, holders can bear or gain a small part that belonged to the reserve.
- RiskAdmin has 48 hours from the first `begin_drift_shutdown` call to keep a
  drifted vault open. Rebaseline needs an open market and fresh prices, so a stock
  market's weekend can use up the notice. The vault then ends, and holders are paid.
- A vault with only seed shares cannot use the drift closure; ShutdownAdmin ends it.
- After the first hour of a shutdown any caller can make holders pay the priority
  fee, congested or not. Keepers avoid it by finishing inside the hour.
- While Aftermath keeps a market paused without settlement prices, a closing vault
  can pay nobody. Only Aftermath can resume or settle its market.

## Verification

Core and adapter tests cover each rule, with exact abort codes. They use
substituted venue reads: venue interfaces are type declarations. Before the
first issuance, rehearse on mainnet a profitable redemption in both directions,
an exit to dust followed by the 48-hour closure, and a reviewed rebaseline. A real
liquidation cannot be rehearsed at will, so the drift closure rests on local tests.
