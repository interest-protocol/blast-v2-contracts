# 0146. Keeper-filled managed orders

- Status: proposed
- Date: 2026-12-17

## Context

Blast's agent places limit, take-profit, stop-loss, trailing-stop and DCA
orders for users who are not online when a trigger is met. Asking the owner,
or an AI wallet acting for them, to sign each fill would keep their keys in
the fill path. Sui has no price oracle for the coins these orders trade, many
of which exist only on launch curves.

## Decision

Publish a distinct `blast_orders` package modelled on escrowed DCA keepers.
The owner escrows the coin to spend in a shared `Order` with an exact `Price`
floor and signs only creation and cancellation. A keeper whose ACL
`AdminCap` holds the new `OrderKeeper` role signs fills: it takes a slice,
swaps it on any venue in the same PTB and settles the output, which must meet
the floor on the whole slice. A no-ability `Fill` binds each slice to its
order.

Triggers are an enum. Every trigger is a floor on chain; the keeper times it
off chain, and the trigger records the facts the owner signed for that timing
(the stop level, the trailing drop, the DCA fills and interval).

Use the core `FeeAdmin` role and `Bps`. Snapshot the owner-approved fee at
creation, 5 bps initially, capped at 100. Charge half on the slice and half on
the output, each rounded down, and pay both to the shared Blast treasury.
`PackageVersion<BLAST_ORDERS>` pauses creation and fills separately; unpause
waits for the treasury's delay to be guarded. Cancellation and retirement of
finished or expired orders never pause.

## Alternatives considered

An address whitelist for keepers would duplicate the ACL's revocation. An
on-chain trigger check would need an oracle the traded coins lack. Signing
each fill with the owner's or an AI wallet's key would put user keys in the
keeper's hot path.

## Consequences

The keeper is trusted with timing: it can fill an open order whenever it
chooses and keeps nothing it does not hand to settlement, but it is bound only
by the floor. Clients must set floors at the worst price the owner accepts and
explain this. One `OrderKeeper` cap covers every order, so its holder must be a
dedicated key, revocable through the ACL. Orders use a new type origin and
event stream.

## Verification

Run the package suite against the pinned framework, the style and error gates,
and the generated integrator reference. Before unpause, rehearse a keeper PTB
of sign-in, take, swap and settle against a mainnet fork, and record the keeper
cap's holder. (Amended 2026-12-17: the package published paused first, so the
rehearsal gates the unpause rather than the publication.)
