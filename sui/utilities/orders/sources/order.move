// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the abort location.
#[allow(lint(abort_without_constant))]
/// Managed orders held on chain: limit, take-profit, stop-loss, trailing stop and DCA.
///
/// The owner escrows the input coin in a shared `Order` and signs only its creation and
/// cancellation. A keeper holding `OrderKeeper` in the Blast ACL signs every fill: `take_slice`
/// takes the next slice, the keeper swaps it on any venue in the same transaction, and
/// `settle_fill` pays out the output, which must meet the floor the owner signed.
///
/// There is no on-chain oracle. The keeper times every trigger off chain and is trusted with that
/// timing: it can fill at any time the order is open, never below the floor, and the owner keeps
/// only what the keeper hands to `settle_fill`. The floor is therefore the owner's guarantee, and
/// should be the worst price the owner accepts. The fee snapshotted at creation is paid to the core
/// `Treasury`, half on the slice and half on the output.
module blast_orders::order;

// === Public Types ===

/// Shared escrow. Its terms are fixed for its lifetime; only fills and the owner change it.
public struct Order<phantom Input, phantom Output> has key {
    id: UID,
    owner: address,
    recipient: address,
    trigger: Trigger,
    balance: Balance<Input>,
    /// Every fill pays at least this much output per input, before fees.
    floor: Price,
    fee: Bps,
    /// The last fill takes whatever input is left.
    fills_left: u64,
    next_fill_at_ms: u64,
    /// Exclusive, in Unix milliseconds.
    expires_at_ms: u64,
    filled_input: u64,
    filled_output: u64,
}

/// A slice taken from one order. It has no abilities, so `settle_fill` must settle it against
/// that same order in the same transaction.
public struct Fill<phantom Input, phantom Output> {
    order_id: ID,
    input: u64,
}

// === Public Functions ===

/// Anyone escrows `input` for `trigger` (built by `blast_orders::trigger`) with `floor`, paying
/// every fill's output to `recipient` until `expires_at_ms`. The sender becomes the owner. A
/// stop-loss's stop must be at or above the floor, and a DCA's whole schedule must fit before the
/// expiry. `expected_fee_bps` must equal the current fee, which the order keeps for its lifetime.
public fun new<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    trigger: Trigger,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::create_pause_bit!());
    let fee = fee_rate.fee();
    assert!(expected_fee_bps == fee.value(), blast_orders::errors::fee_changed!());
    assert!(recipient != @0x0, blast_orders::errors::invalid_recipient!());
    assert!(
        type_name::with_original_ids<Input>() != type_name::with_original_ids<Output>(),
        blast_orders::errors::same_coin!(),
    );
    assert!(
        trigger.stop().is_none_or!(|stop| stop.is_at_least(&floor)),
        blast_orders::errors::invalid_stop!(),
    );

    let now_ms = clock.timestamp_ms();
    assert!(
        expires_at_ms > now_ms && expires_at_ms - now_ms <= constants::max_lifetime_duration_ms!(),
        blast_orders::errors::invalid_expiry!(),
    );
    let fills = trigger.fills();
    let schedule_duration_ms = (fills - 1) * trigger.interval_duration_ms();
    assert!(
        schedule_duration_ms < expires_at_ms - now_ms,
        blast_orders::errors::invalid_schedule!(),
    );
    let input_amount = input.value();
    assert!(input_amount >= fills, blast_orders::errors::invalid_amount!());

    let order = Order {
        id: object::new(ctx),
        owner: ctx.sender(),
        recipient,
        trigger,
        balance: input.into_balance(),
        floor,
        fee,
        fills_left: fills,
        next_fill_at_ms: now_ms,
        expires_at_ms,
        filled_input: 0,
        filled_output: 0,
    };

    events::order_created<Input, Output>(
        order.id.to_inner(),
        recipient,
        trigger,
        input_amount,
        floor,
        expires_at_ms,
        fee.value(),
    );

    order
}

/// Publishes a new order as top-level shared state.
public fun share<Input, Output>(self: Order<Input, Output>) {
    transfer::share_object(self);
}

// Exits

/// Only the owner can delete the order and recover the unfilled input, at any time, including
/// while the package is paused or after an upgrade.
public fun cancel<Input, Output>(self: Order<Input, Output>, ctx: &mut TxContext): Coin<Input> {
    assert!(self.owner == ctx.sender(), blast_orders::errors::not_owner!());

    self.delete_into_refund(true).into_coin(ctx)
}

/// Anyone may delete a finished or expired order; any unfilled input is transferred to its owner.
public fun retire<Input, Output>(self: Order<Input, Output>, clock: &Clock, ctx: &mut TxContext) {
    assert!(
        self.fills_left == 0 || clock.timestamp_ms() >= self.expires_at_ms,
        blast_orders::errors::still_open!(),
    );

    let owner = self.owner;
    let refund = self.delete_into_refund(false);
    if (refund.value() == 0) refund.destroy_zero()
    else transfer::public_transfer(refund.into_coin(ctx), owner);
}

// Fills

/// A keeper takes the next slice to swap; half the fee on the slice is transferred to the
/// treasury and the rest returned. The returned `Fill` must be settled by `settle_fill` on this
/// order in the same transaction.
public fun take_slice<Input, Output>(
    self: &mut Order<Input, Output>,
    package_version: &PackageVersion<BLAST_ORDERS>,
    _: &AdminWitness<OrderKeeper>,
    treasury: &Treasury,
    clock: &Clock,
    ctx: &mut TxContext,
): (Fill<Input, Output>, Coin<Input>) {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::fill_pause_bit!());
    assert!(self.fills_left > 0, blast_orders::errors::finished!());
    let now_ms = clock.timestamp_ms();
    assert!(now_ms < self.expires_at_ms, blast_orders::errors::expired!());
    assert!(now_ms >= self.next_fill_at_ms, blast_orders::errors::too_early!());

    let slice = self.balance.value() / self.fills_left;
    let input_fee = fee_rate::half_fee_down(self.fee, slice);

    self.fills_left = self.fills_left - 1;
    self.next_fill_at_ms = now_ms + self.trigger.interval_duration_ms();
    let mut sold = self.balance.split(slice).into_coin(ctx);
    if (input_fee > 0)
        transfer::public_transfer(sold.split(input_fee, ctx), treasury.destination());

    (Fill { order_id: self.id.to_inner(), input: slice }, sold)
}

/// Settles a slice: `bought` must meet the floor against the whole slice, before fees. Half the
/// fee on it is transferred to the treasury and the rest to the recipient.
public fun settle_fill<Input, Output>(
    self: &mut Order<Input, Output>,
    package_version: &PackageVersion<BLAST_ORDERS>,
    treasury: &Treasury,
    fill: Fill<Input, Output>,
    mut bought: Coin<Output>,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    let Fill { order_id, input } = fill;
    assert!(order_id == self.id.to_inner(), blast_orders::errors::wrong_order!());
    let output = bought.value();
    assert!(self.floor.is_met_by(input, output), blast_orders::errors::below_floor!());

    let input_fee = fee_rate::half_fee_down(self.fee, input);
    let output_fee = fee_rate::half_fee_down(self.fee, output);

    self.filled_input = self.filled_input + input;
    self.filled_output = self.filled_output + output;
    if (output_fee > 0)
        transfer::public_transfer(bought.split(output_fee, ctx), treasury.destination());
    transfer::public_transfer(bought, self.recipient);

    events::order_filled<Input, Output>(
        order_id,
        input,
        output,
        input_fee,
        output_fee,
        self.fills_left,
    );
}

// Readers

/// The account that escrowed the order and alone may cancel it.
public fun owner<Input, Output>(self: &Order<Input, Output>): address {
    self.owner
}

/// The account every fill's output is paid to.
public fun recipient<Input, Output>(self: &Order<Input, Output>): address {
    self.recipient
}

/// What the owner asked for.
public fun trigger<Input, Output>(self: &Order<Input, Output>): Trigger {
    self.trigger
}

/// The unfilled input.
public fun balance_value<Input, Output>(self: &Order<Input, Output>): u64 {
    self.balance.value()
}

/// The worst rate any fill may pay.
public fun floor<Input, Output>(self: &Order<Input, Output>): Price {
    self.floor
}

/// The fee snapshotted at creation.
public fun fee<Input, Output>(self: &Order<Input, Output>): Bps {
    self.fee
}

/// Fills still to run.
public fun fills_left<Input, Output>(self: &Order<Input, Output>): u64 {
    self.fills_left
}

/// The earliest time the next fill may run, in Unix milliseconds.
public fun next_fill_at_ms<Input, Output>(self: &Order<Input, Output>): u64 {
    self.next_fill_at_ms
}

/// The exclusive expiry, in Unix milliseconds.
public fun expires_at_ms<Input, Output>(self: &Order<Input, Output>): u64 {
    self.expires_at_ms
}

/// Input taken by every fill so far, before fees.
public fun filled_input<Input, Output>(self: &Order<Input, Output>): u64 {
    self.filled_input
}

/// Output returned by every fill so far, before fees.
public fun filled_output<Input, Output>(self: &Order<Input, Output>): u64 {
    self.filled_output
}

/// The input the next `take_slice` takes, before its fee.
public fun next_slice<Input, Output>(self: &Order<Input, Output>): u64 {
    if (self.fills_left == 0) 0 else self.balance.value() / self.fills_left
}

// === Private Functions ===

fun delete_into_refund<Input, Output>(self: Order<Input, Output>, cancelled: bool): Balance<Input> {
    let Order { id, balance, .. } = self;
    let order_id = id.to_inner();
    id.delete();

    events::order_closed<Input, Output>(order_id, balance.value(), cancelled);

    balance
}

// === Imports ===

use blast_admin::{blast_acl::AdminWitness, package_version::PackageVersion};

use blast_core::{blast_treasury::Treasury, bps::Bps};

use blast_orders::{
    blast_orders::{BLAST_ORDERS, OrderKeeper},
    constants,
    events,
    fee_rate::{Self, FeeRate},
    price::Price,
    trigger::Trigger,
};

use std::type_name;

use sui::{balance::Balance, clock::Clock, coin::Coin};
