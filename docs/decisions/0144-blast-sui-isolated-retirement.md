# 0144. Isolated retirement of departed staking pools

- Status: proposed
- Date: 2026-12-12

## Context

Native withdrawal of active stake can fail. A failure during shared refresh
can also block unrelated deposits and withdrawals. A safe-mode epoch can
follow several rewarded epochs without a refresh.

## Decision

Amend ADR 0141. Automatically retire a departed pool only when neither
ledger holds active tokens. Keep other departed positions tracked. Permit
anyone to retry retirement of one proven departure atomically. Use current
positions ahead of stale active positions for exits and avoid automatic
redemption of stale active tokens at the low-water threshold.

Search a bounded window of 32 epochs including the current epoch for usable
rates, preserving the last cached observation if none is newer. Require
current rates for claims and delegation. Retain enough pool tokens to cover
fun backing rounded up and measure yield by the actual blast custody gain.

## Consequences

A stale pool can still delay claims until retirement. A redemption needing
its tokens still depends on native payment. Safe-mode valuation can lag
beyond the search window. Operators should monitor pool membership and
rates, retry retirements separately and keep the cancellation route visible.
