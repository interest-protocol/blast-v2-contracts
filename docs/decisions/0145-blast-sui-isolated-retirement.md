# 0145. Isolated retirement of departed staking pools

- Status: proposed
- Date: 2026-12-12

## Context

Native withdrawal of active stake can fail. A failure during shared refresh
can also block unrelated deposits and withdrawals. A safe-mode epoch can
follow several rewarded epochs without a refresh.

## Decision

Amend ADR 0141. Automatically retire a departed pool only when neither
ledger holds active tokens. Keep other departed positions tracked. Permit
anyone to retry retirement of one proven departure atomically. Exclude both pending
and active stake at those pools from ordinary withdrawals. Keep the cached
stake in backing and prevent further deposits into the departed pool.

When the current entry is unusable, check up to 32 epochs after the last
verified epoch. Preserve the rate epoch separately from search progress.
Require current rates for claims and delegation. Round the retained pool
tokens up to cover fun backing and measure yield by the actual fun debit.

Pin the version object for pauses. Keep the serving generation and marker
ID on the vault. Native upgrade commit leaves exits on the active build.
UpgradeAdmin separately activates the latest build for the next generation.
Rehearse both steps and give every candidate a fresh marker.

## Consequences

A stale pool can still delay claims until retirement. A redemption needing
its tokens still depends on native payment. Reject blastSUI redemption when
an active rate has an unchecked gap. Anyone can advance the search with sync,
even during a prolonged safe mode. Operators should monitor pool membership and
rates, retry retirements separately and keep the cancellation route visible.
