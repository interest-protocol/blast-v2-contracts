# 0145. Isolated retirement of departed staking pools

- Status: proposed
- Date: 2026-12-12

## Context

Native withdrawal of active stake can fail. A failure during shared refresh
can also block unrelated deposits and withdrawals. A safe-mode epoch can
follow several rewarded epochs without a refresh.

## Decision

Amend ADR 0141. Record a confirmed departure until retirement, even if the
validator address rejoins or a safe-mode epoch hides the rate comparison.
Keep all departed positions in backing. Skip them during ordinary withdrawals,
protective unwinds, delegation and activation. Refresh never retires a pool.

Anyone can retire one confirmed departure. Validator admins use the same
isolated withdrawal for any admitted member and can discard a pending admission
without a refresh. Both ledgers keep the native proceeds liquid until a later
operation delegates them. Any native failure rolls back only the attempted
transaction, so operators should retire one pool per transaction.

When the current entry is unusable, check up to 32 epochs after the last
checked epoch. Preserve the rate epoch separately from search progress.
A final rate recorded at departure still values active stake. Claims require
current rates for live pools and complete rate searches for departed pools.
Pending stake booked at principal that activated before the final rate can
hide rewards, so claims wait for that pool's retirement. Round the retained pool
tokens up to cover fun backing and measure yield by the actual fun debit.

## Consequences

A stale pool can still delay claims until retirement. A redemption needing
its tokens still depends on native payment. Reject blastSUI redemption when
an active rate has an unchecked gap. Anyone can advance the search with sync,
even during a prolonged safe mode. Operators should monitor pool membership and
rates, retry retirements separately and keep the cancellation route visible.
