# 0144. Boosts closure, recovery and release identity

- Status: proposed
- Date: 2026-12-12

## Context

A minimum trade size makes small residual positions hard to redeem. Closing
an entire product is irreversible. Holders also need predictable treatment
of the maintenance reserve, which a new minter does not pay for.

## Decision

Apply this decision to the fresh Boosts lineage in ADR 0142. Leave existing
immutable deployments alone. Require product approval of the payout change
before publishing. This amends the admin distribution and protected trigger
in ADR 0130.

Reject mints and redemptions that leave circulating supply collectively
below the ordinary redemption minimum. A trade can require a different size
or aggregation with another holder. Redeeming every circulating share remains
possible when its order meets the existing minimum. When other position changes
create a lock, allow any caller to start a 48-hour notice. Verify the same
size lock again after the delay. Supply changes, changes in base during
rebalance and reviewed rebaselines reset the observation. No one can restart
the timer by repeating a valid observation. ShutdownAdmin can still act at once.

For any shutdown with circulating shares, segregate the recorded maintenance
reserve up to actual cash recovered. Protected shutdown also segregates the
locked seed fraction of the remainder. Admin shutdown keeps the existing
seed distribution. If only seed shares remain, admin recovery is unchanged.
There is no withdrawal path for segregated balances. Holders may receive
zero even if some cash was recovered. This is a permanent forfeiture under
the proposed code, and any change needs a separate governance decision.

Accept better-than-limit fills subject to the actual notional cap. Size active
requests against remaining order capacity. Check the calibrated minimum at
live prices before minting or redeeming. If even the minimum exceeds the
budget, the cap needs review or the vault may need shutdown. Stop a rebalance
at the first checkpoint that meets the existing progress rules.
Execute one proven close-only IOC
per unwind transaction so another order cannot roll back progress on a thin
book. This can require more transactions. Only whole lots can trade. Account
for proven local funding after reporting unknown history. Direct settlement
or a compatible venue grid may still be necessary for residual exposure.

RiskAdmin can adopt a lot change against an order-free aligned position.
Reconcile attributable prior funding on the new grid with local settlement.
It cannot combine the grid update with an unexplained cash or base change.
The separate forced-reduction path trusts review of live state at execution.
Historical funding mixed with realized PnL stays in NAV. Holders absorb
those costs and credits without reserve or deficit adjustments. Only independently
attributable settlement affects the reserve.

Bind the serving generation to the defining ID of a newly introduced marker
type. Every native upgrade, including a replacement for an unactivated build,
must add its own marker and retain all preceding types. Check the marker in
the reviewed source and rehearse a rejected predecessor before release.
The shared admin version remains distinct from this operational generation.
Existing Protocol objects without a marker are outside this release.
