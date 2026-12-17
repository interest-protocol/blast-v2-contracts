# Blast Orders

Limit, take-profit, stop-loss, trailing-stop and DCA orders that run without
the owner signing each fill. The owner escrows the coin to spend with an exact
price floor and signs only creation and cancellation. A Blast keeper holding
the `OrderKeeper` role in the Blast ACL fills each order on any venue, and every
fill must pay at least the floor.

The keeper is trusted with timing, not price: it decides when a trigger is met
and can fill an open order at any time, never below its floor. Set the floor to
the worst price the owner accepts.

Each order locks the fee its owner approved, 0.05% at publication, charged half
on each slice and half on its output and paid to the shared Blast treasury.
Owners can always cancel, including while the package is paused.

See the [integration guide](../../../docs/llms/orders.md) and
[ADR 0146](../../../docs/decisions/0146-keeper-filled-orders.md). The
[generated reference](../../../llms/orders.txt) reports publication status.
