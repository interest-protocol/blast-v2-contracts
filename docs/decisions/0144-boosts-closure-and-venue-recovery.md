# 0144. Boosts closure, recovery and release identity

- Status: proposed
- Date: 2026-12-12

## Context

A minimum trade size makes small residual positions hard to redeem. Closing
an entire product is irreversible. Holders also need predictable treatment
of the maintenance reserve when a share carries a terminal claim on it.

## Decision

Apply this decision to the fresh Boosts lineage in ADR 0142. Leave existing
immutable deployments alone. Require product approval of the payout change
before publishing. This amends protected distribution and the closure trigger
in ADR 0130.

Reject mints and redemptions that leave circulating supply collectively
below the ordinary redemption minimum. A trade can require a different size
or aggregation with another holder. Redeeming every circulating share remains
possible when its order meets the existing minimum. When other position changes
create a lock, allow any caller to start a 48-hour notice. Verify the same
size lock again after the delay. Supply changes, changes in base during
rebalance and reviewed rebaselines reset the observation. No one can restart
the timer by repeating a valid observation. ShutdownAdmin can still act at once.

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
Protected entry can accept a grid change only if the entire position fits,
no orders rest and the account facts are unchanged.
Bind RiskAdmin approval to a digest of the vault ID and both reviewed
checkpoints. Cap and emit the net historical collateral movement in raw
IFixed units. Offsetting gross movements cannot be inferred from that net.
Historical funding mixed with realized PnL stays in NAV. Holders absorb
those costs and credits without reserve or deficit adjustments. Only independently
attributable settlement affects the reserve.

Bind the serving generation to the defining ID of a newly introduced marker
type. Every native upgrade, including a replacement for an unactivated build,
must add its own marker and retain all preceding types. Check the marker in
the reviewed source and rehearse a rejected predecessor before release.
The shared admin version remains distinct from this operational generation.
Existing Protocol objects without a marker are outside this release.
