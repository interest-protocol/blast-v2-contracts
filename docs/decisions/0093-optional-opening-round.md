# 0093: An optional opening round replaces purchase protection

- Status: accepted
- Date: 2026-09-25
- Amends: [0088](0088-reusable-launch-accounting-and-atomic-migration.md) and
  [0090](0090-minimal-launchpad-surface.md)

## Context

Purchase protection capped each purchase and each sender's running total for a
window after share. The founder ruled on 2026-09-25 that it does not stop
snipers, who split a purchase across wallets, and only limits honest buyers
with one wallet. With a fixed curve and more early demand than cheap supply,
something must ration: speed, identity, capital, or price. Per-sender caps
ration by identity, which addresses make free. A uniform-price batch rations by
capital: splitting a deposit across wallets changes nothing, and arrival order
within the window changes nothing.

The founder also ruled that the mechanism must be simple enough for traders to
understand in one sentence, and optional: the platform is generic, and some
creators want trading to start at share.

## Decision

**Setting.** `set_opening_round(opening_round_ms)` replaces `set_protection`.
Zero, the default, has no opening round. Otherwise `finalize` requires one
minute to five minutes (package constants) and the launch starts in a new first
lifecycle state, `OpeningRound`.

**Joining.** `join_opening_round` adds Quote to the sender's bid, recorded as a
launch-owned dynamic field, until `opening_round_ms` after share. Before share
only the creator's transaction reaches the launch, so the creator's early
purchase is a bid at the same price as everyone's. A zero bid aborts. No bid
can be withdrawn, so a large bid cannot fake demand and leave.

**Nothing trades.** `buy` and `sell` need `Live`, so no one can trade before
or ahead of the pot, including the creator before share.

**Minimum output at the target.** For a new opening round, finalization
checks that the target buys at least one Meme atom after fees on the initial
curve. The target is already net of the Quote fee. This check applies to the
whole round. Individual shares still round down. Launches without a round
keep their existing rules.

**Settlement.** Once the round ends, anyone may call `settle_opening_round`.
The launch quotes the whole pot once with the usual fees and graduation cap.
If net Meme is zero, the launch holds the entire pot for refund, charges no
fees, emits no `Bought` and opens for trading in `Live`. This applies even
when the pot could fill the target. Bidders cannot choose a minimum output,
so only a public buyer may accept zero Meme to complete graduation.

With positive net Meme, the launch holds the tokens and any excess Quote for
delivery. It becomes `MigrationReady` if the reserve reaches the target and
`Live` otherwise.

**Delivery.** Anyone may `deliver_opening_round(bidder)` after settlement, in
any later lifecycle, including after migration. It retires the bid record and
sends the bidder its bid's share of the held Meme and Quote among the
undelivered bids, rounded down; the last delivery takes the remainder, so no
dust is stranded and each bidder's share moves only by rounding across
delivery orders. No bidder receives a full atomic unit less than its exact share of
either asset. With `n` bidders the last one delivered can receive a remainder
of under `n - 1` atomic units above its own, and the callers choose that order. Delivery transfers to the bidder, never to the caller, and one
bidder whose transfer fails cannot block the others.

**Removed.** The per-transaction and cumulative limits, their errors, and the
per-sender purchase records. `buy` no longer takes the `Clock`. The launch
records `public_start_ms` at share, which also marks it shared for `sell` and
creator claims.

**Events.** `LaunchCreated` carries `opening_round_ms` instead of the
protection settings. `OpeningRoundJoined` (the bidder is the sender),
`OpeningRoundSettled`, and `OpeningRoundDelivered` (the bidder can differ from
the sender) are new. The pot's purchase emits `Bought` in the same transaction
as `OpeningRoundSettled`; indexers attribute it to the round, not the settler.

## Consequences

- Everyone in a round pays the same price, whether they bid first or last and
  from one wallet or many. Speed can still pay in the first sales after
  settlement; that race is accepted.
- The round needs one settlement and one delivery per bidder; Blast's keeper
  runs both, and bidders can run them too. Deleting each record refunds its
  storage to whoever delivers.
- The launchpad ABI, lifecycle tags, event layouts, and error codes change; the
  SDK, the indexer's decoders, and the harnesses must follow.
