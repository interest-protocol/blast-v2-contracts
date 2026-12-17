# 0148. Boosts closure, recovery and release identity

- Status: proposed
- Date: 2026-12-12, revised 2026-12-17 for the remaining audit findings
- Amends: [0118](0118-limit-priced-vault-orders-and-a-widening-unwind-bound.md),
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

Bind the serving generation to the defining ID of a newly introduced marker
type. Every native upgrade, including a replacement for an unactivated build,
must add its own marker and retain all preceding types. Activation refuses a
build whose marker is the active one, so a forgotten rotation fails on chain.
It cannot see a marker shared by two builds that were never activated: check the
marker in the reviewed source and rehearse a rejected predecessor before release.
The shared admin version remains distinct from this operational generation.
Existing Protocol objects without a marker are outside this release.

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
- RiskAdmin's statement of historical funding is bounded, not proved.

## Verification

Core and adapter tests cover each rule, with exact abort codes. They use
substituted venue reads: venue interfaces are type declarations. Before the
first issuance, rehearse on mainnet a profitable redemption in both directions,
an exit to dust followed by the 48-hour closure, and a reviewed rebaseline.
