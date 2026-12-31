## Blast Orders

Place limit, take-profit, stop-loss, trailing-stop and DCA orders that run
without the owner signing each fill. The owner escrows the coin to spend in a
shared order with a price floor. A Blast keeper fills it on any venue when the
trigger is met, and every fill must pay at least the floor the owner signed.

The package is published but fully paused: creation and fills abort until
Blast grants the `OrderKeeper` role and clears both pause bits.

### Objects and authority

- `order::Order` is the shared escrow, typed by the coin it spends and the coin
  it buys. It records the owner, the recipient of every fill's output, the
  trigger, the floor, the fee locked at creation, the fills left, the next fill
  time and the expiry.
- `price::Price` is an exact rate: `output` atomic units of the bought coin for
  every `input` atomic units of the spent coin. Both sides are nonzero.
- `trigger::Trigger` is what the owner asked for. Build it with
  `trigger::limit`, `trigger::take_profit`, `trigger::stop_loss` (with the
  stop level as a `Price`), `trigger::trailing_stop` (with the drop in basis
  points, from 1 through 9,999) or `trigger::dca` (with 2 through 255 fills
  and an interval of at most 30 days).
- The shared `fee_rate::FeeRate` holds the fee for new orders. A Blast admin
  with `blast_domain::FeeAdmin` changes it with `fee_rate::set_fee_bps`, from 0
  through 100 basis points. Open orders keep their fee.
- A keeper is a Blast admin whose `blast_acl::AdminCap` holds the
  `blast_orders::OrderKeeper` role; it calls `blast_acl::sign_in` for each
  fill. Only a keeper may fill.
- Every fill reads the shared `blast_treasury::Treasury`; fees go to its
  current destination.
- The shared `PackageVersion` pauses creation and fills separately. Cancelling
  and retiring never pause. A Blast admin with the package's unpause role calls
  `blast_orders::unpause`, which waits until the treasury's delay is guarded.
- After a committed upgrade, a Blast admin with the package's upgrade role calls
  `blast_orders::activate_upgrade` in the new package. It aborts unless the new
  bytecode compiles a higher version. Until then the previous bytecode serves.

### Trust

There is no on-chain oracle: the keeper watches the market and decides when a
trigger is met. The keeper can fill an open order at any time and settles
whatever its swap returned, never less than the floor. The floor is the owner's
guarantee. Set it to the worst price the owner accepts, net of slippage, and
never far below the market for a DCA.

### Create an order (anyone)

1. Split the owner's coin to the exact amount to spend.
2. Call `price::new` with the floor's output and input amounts.
3. Call the matching `trigger` constructor.
4. Call `order::new` with the read-only fee rate, the read-only package
   version, the coin, the trigger, the floor, the recipient, the expiry in
   Unix milliseconds, the fee in basis points the owner approved and Clock at
   `0x6`. The sender becomes the owner. It emits `blast_orders::events::OrderCreated`.
5. Pass the returned key-only order to `order::share` in the same PTB.

A stop-loss's stop must be at or above its floor. A DCA's whole schedule,
`(fills - 1) * interval`, must end before the expiry.

### Fill (keeper)

1. Call `blast_acl::sign_in` for the `blast_orders::OrderKeeper` role.
2. Call `order::take_slice` with the mutable order, the package version, the
   keeper witness, the treasury and Clock. It returns a `Fill` and the slice
   to sell, after transferring half the fee on the slice to the treasury.
3. Swap the slice on any venue in the same PTB.
4. Call `order::settle_fill` with the mutable order, the package version, the
   treasury, the `Fill` and the bought coin. It emits `blast_orders::events::OrderFilled`.

The `Fill` has no abilities: the PTB aborts unless it is settled against the
same order.

### Recover escrow

The owner calls `order::cancel` with the order by value at any time, including
while paused. It deletes the order and returns the unfilled coin. Anyone calls
`order::retire` with the order and Clock once it has no fills left or has
expired; the unfilled coin goes to the owner. Both emit `blast_orders::events::OrderClosed`.

### Economics

Fees are in basis points of 10,000, starting at 5 (0.05%). Each fill pays
half the fee on the slice and half on the output, each rounded down, so a
slice under 4,000 atomic units at 5 bps pays nothing. The floor is checked
on the whole slice and its output before fees, so the recipient receives the
output less its fee half. A 1 SUI slice that returns 2 units of output pays
0.00025 SUI on the slice and 0.0005 units on the output.

A DCA slice is the unfilled balance divided by the fills left, rounded down;
the last slice takes the rest.

### Time rules

An order lives at most 366 days. Fills need Clock time strictly before the
expiry. Each DCA fill makes the next one wait the interval from that fill, so
a late fill pushes the rest of the schedule back, and slices still left at
expiry go back to the owner through `order::retire` or `order::cancel`.

### Reading state

`order::trigger`, `order::fills_left`, `order::next_slice`,
`order::next_fill_at_ms`, `order::expires_at_ms`, `order::balance_value`,
`order::floor`, `order::filled_input` and `order::filled_output` answer
progress questions. `fee_rate::fee` is the fee for new orders.

### Events

Every order event is typed by the spent and bought coins.

- `blast_orders::events::OrderCreated`: the order's ID, recipient, trigger, escrowed
  amount, floor, expiry and fee. The transaction sender is the owner.
- `blast_orders::events::OrderFilled`: each fill's slice, gross output, both fee halves and
  the fills left. The recipient received `output - output_fee`.
- `blast_orders::events::OrderClosed`: the refund and whether the owner cancelled.
- `blast_orders::events::FeeChanged`: the fee for new orders changed.

### Aborts

- Creation: `EFeeChanged` (read `fee_rate::fee` and approve again),
  `EInvalidRecipient`, `ESameCoin`, `EInvalidStop`, `EInvalidExpiry`,
  `EInvalidSchedule` (shorten the DCA or extend the expiry) and
  `EInvalidAmount` (fewer atomic units than fills).
- Triggers and prices: `EInvalidFills`, `EInvalidSchedule`, `EInvalidDrop`,
  `EInvalidPrice`.
- Fills: `EFinished`, `EExpired`, `ETooEarly`, `EWrongOrder`, `EBelowFloor`.
- Exits: `ENotOwner` on `order::cancel`, `EStillOpen` on `order::retire`.
- Paused or stale packages abort in `blast_admin` before any of these.

### Pitfalls

- Express the floor in atomic units of each coin, not display units.
- A floor far below the market gives the keeper room to settle low.
- The recipient is fixed at creation; to change it, cancel and create again.

### Common questions

- **Does the owner sign each fill?** No. The owner signs creation and
  cancellation only.
- **Can a keeper fill at a bad price?** Not below the floor.
- **Can I change an order?** Cancel it and create a new one.
- **Who receives the output?** The recipient named at creation, less the
  output fee half.
