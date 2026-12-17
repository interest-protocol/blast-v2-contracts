## Blast Orders

Place limit, take-profit, stop-loss, trailing-stop and DCA orders that run
without the owner signing each fill. The owner escrows the coin to spend in a
shared order with a price floor. A Blast keeper fills it on any venue when the
trigger is met, and every fill must pay at least the floor the owner signed.

### Objects and authority

- `order::Order` is the shared escrow, typed by the coin it spends and the coin
  it buys. It records the owner, the recipient of every fill's output, the
  trigger, the floor, the fee locked at creation, the fills left, the next fill
  time and the expiry.
- `price::Price` is an exact rate: `output` atomic units of the bought coin for
  every `input` atomic units of the spent coin. Both sides are nonzero.
- The shared `fee_rate::FeeRate` holds the fee for new orders. A
  `blast_domain::FeeAdmin` changes it with `fee_rate::set_fee_bps`, from 0
  through 100 basis points. Open orders keep their fee.
- A keeper holds a `blast_acl::AdminCap` with the `blast_orders::OrderKeeper`
  role and calls `blast_acl::sign_in` for each fill. Only a keeper may fill.
  The keeper chooses when to fill, never below the floor.
- Every fill reads the shared `blast_treasury::Treasury`; fees go to its
  current destination.
- The shared `PackageVersion` pauses creation and fills separately. Cancelling
  and retiring never pause. A Blast admin with the package's unpause role calls
  `blast_orders::unpause`, which waits until the treasury's delay is guarded.

### Triggers

On chain every trigger is a floor; the keeper watches the market off chain.

- `order::new_limit` buys at or below a price.
- `order::new_take_profit` sells at or above a price.
- `order::new_stop_loss` sells once the price falls to a level. Set the floor
  to the worst price accepted, below the stop level.
- `order::new_trailing_stop` sells once the price falls `drop_bps` below its
  highest point since creation. The floor is the worst price accepted.
- `order::new_dca` spends the escrow in 2 to 255 equal slices, the first at
  once and each later one at least `interval_duration_ms` after the previous
  fill. The last slice takes whatever is left.

### Create an order

1. Split the owner's coin to the exact amount to spend.
2. Call `price::new` with the floor's output and input amounts.
3. Call one of the `order::new_*` constructors with the read-only fee rate,
   the read-only package version, the coin, the trigger's own values, the
   price from step 2, the recipient, the expiry in Unix milliseconds, the fee
   in basis points the owner approved and Clock at `0x6`. The sender becomes
   the owner. It emits `order::OrderCreated`.
4. Pass the returned key-only order to `order::share` in the same PTB.

### Fill (keeper)

1. Call `blast_acl::sign_in` for the `blast_orders::OrderKeeper` role.
2. Call `order::request` with the mutable order, the package version, the
   keeper witness, the treasury and Clock. It returns a `Fill` and the slice
   to sell, after paying half the fee on the slice to the treasury.
3. Swap the slice on any venue in the same PTB.
4. Call `order::confirm` with the mutable order, the package version, the
   treasury, the `Fill` and the bought coin. The output must meet the floor
   measured against the whole slice. It pays half the fee on the output to the
   treasury and the rest to the recipient, and emits `order::OrderFilled`.

The `Fill` has no abilities: the PTB aborts unless it is confirmed against the
same order.

### Recover escrow

The owner calls `order::cancel` with the order by value at any time, including
while paused. It deletes the order and returns the unfilled coin. Anyone calls
`order::retire` with the order and Clock once it has no fills left or has
expired; the unfilled coin goes to the owner. Both emit `order::OrderClosed`.

### Economics

Fees are in basis points of 10,000, starting at 5 (0.05%). Each fill pays
half the fee on the slice and half on the output, each rounded down. A 1 SUI
slice that buys 2 SUI worth of output pays 0.00025 SUI on the slice and
0.0005 on the output. The floor is checked on the output before its fee.

### Time rules

An order lives at most 366 days. Fills need Clock time strictly before the
expiry. A DCA's whole schedule must fit before the expiry, and its interval is
at most 30 days.

### Reading state

`order::fills_left`, `order::next_slice`, `order::next_fill_at_ms`,
`order::expires_at_ms`, `order::balance_value`, `order::floor`,
`order::filled_input` and `order::filled_output` answer progress questions.
`fee_rate::fee_bps` is the fee for new orders.

### Common questions

- **Does the owner sign each fill?** No. The owner signs creation and
  cancellation only.
- **Can a keeper fill at a bad price?** Not below the floor. Set the floor to
  the worst price acceptable, net of slippage.
- **Why did creation abort with a fee error?** The approved fee differs from
  the current one. Read `fee_rate::fee_bps` and approve again.
- **Can I change an order?** Cancel it and create a new one.
- **Who receives the output?** The recipient named at creation.
