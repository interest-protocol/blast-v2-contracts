// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the abort location.
#[allow(lint(abort_without_constant))]
/// Managed orders held on chain: limit, take-profit, stop-loss, trailing stop and DCA.
///
/// The owner escrows the input coin in a shared `Order` and signs only its creation and
/// cancellation. A keeper holding `OrderKeeper` in the Blast ACL signs every fill: `request` takes
/// the next slice, the keeper swaps it on any venue in the same transaction, and `confirm` settles
/// the output, which must meet the floor the owner signed. The keeper chooses when to fill, never
/// at what worse price.
///
/// There is no on-chain oracle. A stop-loss or trailing stop is a one-fill order whose floor is the
/// worst price its owner accepts, and the keeper times the trigger off chain; that is why fills are
/// keeper-gated. The fee snapshotted at creation is paid to the core `Treasury`, half on the slice
/// and half on the output.
module blast_orders::order;

// === Public Types ===

/// What the owner asked for. On chain every trigger is a floor; the keeper watches the market.
public enum Trigger has copy, drop, store {
    /// Buy at or below a price.
    Limit,
    /// Sell at or above a price.
    TakeProfit,
    /// Sell once the price falls to a level, accepting the floor below it.
    StopLoss,
    /// Sell once the price falls `drop_bps` below its highest point since creation.
    TrailingStop { drop_bps: u64 },
    /// Trade the escrow in equal slices, one every `interval_duration_ms`.
    Dca { interval_duration_ms: u64 },
}

/// Shared escrow. Its terms are fixed for its lifetime; only fills and the owner change it.
public struct Order<phantom Input, phantom Output> has key {
    id: UID,
    owner: address,
    recipient: address,
    trigger: Trigger,
    balance: Balance<Input>,
    /// Every fill pays at least this much output per input, before fees.
    floor: Price,
    fee_bps: u64,
    /// The last fill takes whatever input is left.
    fills_left: u64,
    next_fill_at_ms: u64,
    /// Exclusive, in Unix milliseconds.
    expires_at_ms: u64,
    filled_input: u64,
    filled_output: u64,
}

/// A slice taken from one order. It has no abilities, so `confirm` must settle it against that
/// same order in the same transaction.
public struct Fill<phantom Input, phantom Output> {
    order_id: ID,
    input: u64,
}

// === Public Functions ===

// Creation

/// Buys at or below a price: escrows the paying coin with a floor of output per input.
public fun new_limit<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    new(
        fee_rate,
        package_version,
        input,
        Trigger::Limit,
        1,
        floor,
        recipient,
        expires_at_ms,
        expected_fee_bps,
        clock,
        ctx,
    )
}

/// Sells at or above a price.
public fun new_take_profit<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    new(
        fee_rate,
        package_version,
        input,
        Trigger::TakeProfit,
        1,
        floor,
        recipient,
        expires_at_ms,
        expected_fee_bps,
        clock,
        ctx,
    )
}

/// Sells once the price falls to a level; `floor` is the worst price accepted.
public fun new_stop_loss<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    new(
        fee_rate,
        package_version,
        input,
        Trigger::StopLoss,
        1,
        floor,
        recipient,
        expires_at_ms,
        expected_fee_bps,
        clock,
        ctx,
    )
}

/// Sells once the price falls `drop_bps` below its peak; `floor` is the worst price accepted.
public fun new_trailing_stop<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    drop_bps: u64,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    assert!(drop_bps > 0 && drop_bps < constants::bps!(), blast_orders::errors::invalid_drop!());

    new(
        fee_rate,
        package_version,
        input,
        Trigger::TrailingStop { drop_bps },
        1,
        floor,
        recipient,
        expires_at_ms,
        expected_fee_bps,
        clock,
        ctx,
    )
}

/// Trades the escrow in `fills` equal slices, the first at once and each later one
/// `interval_duration_ms` after the previous fill. The whole schedule must fit before expiry.
public fun new_dca<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    fills: u64,
    interval_duration_ms: u64,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    assert!(
        fills >= 2 && fills <= constants::max_fills!(),
        blast_orders::errors::invalid_fills!(),
    );
    assert!(
        interval_duration_ms > 0 && interval_duration_ms <= constants::max_interval_duration_ms!(),
        blast_orders::errors::invalid_schedule!(),
    );
    let schedule_duration_ms = ((fills - 1) as u128) * (interval_duration_ms as u128);
    assert!(
        expires_at_ms > clock.timestamp_ms()
            && schedule_duration_ms < ((expires_at_ms - clock.timestamp_ms()) as u128),
        blast_orders::errors::invalid_schedule!(),
    );

    new(
        fee_rate,
        package_version,
        input,
        Trigger::Dca { interval_duration_ms },
        fills,
        floor,
        recipient,
        expires_at_ms,
        expected_fee_bps,
        clock,
        ctx,
    )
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

/// Takes the next slice for the keeper to swap and pays the input half of the fee to the
/// treasury. The returned `Fill` must be settled by `confirm` on this order.
public fun request<Input, Output>(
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
    let input_fee = fee_rate::half_fee_down(slice, self.fee_bps);

    self.fills_left = self.fills_left - 1;
    self.next_fill_at_ms = now_ms + self.trigger.interval_duration_ms();
    let mut sold = self.balance.split(slice).into_coin(ctx);
    if (input_fee > 0)
        transfer::public_transfer(sold.split(input_fee, ctx), treasury.destination());

    (Fill { order_id: self.id.to_inner(), input: slice }, sold)
}

/// Settles a slice. The output must meet the floor against the whole slice, before fees; the
/// output half of the fee goes to the treasury and the rest to the recipient.
public fun confirm<Input, Output>(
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

    let input_fee = fee_rate::half_fee_down(input, self.fee_bps);
    let output_fee = fee_rate::half_fee_down(output, self.fee_bps);

    self.filled_input = self.filled_input + input;
    self.filled_output = self.filled_output + output;
    if (output_fee > 0)
        transfer::public_transfer(bought.split(output_fee, ctx), treasury.destination());
    transfer::public_transfer(bought, self.recipient);

    event::emit(OrderFilled {
        order_id,
        input,
        output,
        input_fee,
        output_fee,
        fills_left: self.fills_left,
    });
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

/// The unfilled input.
public fun balance_value<Input, Output>(self: &Order<Input, Output>): u64 {
    self.balance.value()
}

/// The worst rate any fill may pay.
public fun floor<Input, Output>(self: &Order<Input, Output>): Price {
    self.floor
}

/// The fee, in basis points, snapshotted at creation.
public fun fee_bps<Input, Output>(self: &Order<Input, Output>): u64 {
    self.fee_bps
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

/// Input taken and output paid by every fill so far, before fees.
public fun filled_input<Input, Output>(self: &Order<Input, Output>): u64 {
    self.filled_input
}

/// Output returned by every fill so far, before fees.
public fun filled_output<Input, Output>(self: &Order<Input, Output>): u64 {
    self.filled_output
}

/// The input the next `request` takes, before its fee.
public fun next_slice<Input, Output>(self: &Order<Input, Output>): u64 {
    if (self.fills_left == 0) 0 else self.balance.value() / self.fills_left
}

// === Private Functions ===

fun new<Input, Output>(
    fee_rate: &FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    input: Coin<Input>,
    trigger: Trigger,
    fills: u64,
    floor: Price,
    recipient: address,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Order<Input, Output> {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::create_pause_bit!());
    assert!(expected_fee_bps == fee_rate.fee_bps(), blast_orders::errors::fee_changed!());
    assert!(recipient != @0x0, blast_orders::errors::invalid_recipient!());

    let input_type = type_name::with_original_ids<Input>();
    let output_type = type_name::with_original_ids<Output>();
    assert!(input_type != output_type, blast_orders::errors::same_coin!());

    let now_ms = clock.timestamp_ms();
    assert!(
        expires_at_ms > now_ms && expires_at_ms - now_ms <= constants::max_lifetime_duration_ms!(),
        blast_orders::errors::invalid_expiry!(),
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
        fee_bps: expected_fee_bps,
        fills_left: fills,
        next_fill_at_ms: now_ms,
        expires_at_ms,
        filled_input: 0,
        filled_output: 0,
    };

    event::emit(OrderCreated {
        order_id: order.id.to_inner(),
        owner: order.owner,
        recipient,
        trigger,
        input_type,
        output_type,
        input_amount,
        fills,
        floor_output: floor.output(),
        floor_input: floor.input(),
        expires_at_ms,
        fee_bps: expected_fee_bps,
    });

    order
}

/// The wait after a fill before the next one.
fun interval_duration_ms(self: &Trigger): u64 {
    match (self) {
        Trigger::Dca { interval_duration_ms } => *interval_duration_ms,
        _ => 0,
    }
}

fun delete_into_refund<Input, Output>(self: Order<Input, Output>, cancelled: bool): Balance<Input> {
    let Order { id, balance, .. } = self;
    let order_id = id.to_inner();
    id.delete();

    event::emit(OrderClosed { order_id, refund: balance.value(), cancelled });

    balance
}

// === Test-Only Functions ===

#[test_only]
public fun order_created_fields(
    self: &OrderCreated,
): (ID, address, address, u64, u64, u64, u64, u64, u64) {
    (
        self.order_id,
        self.owner,
        self.recipient,
        self.input_amount,
        self.fills,
        self.floor_output,
        self.floor_input,
        self.expires_at_ms,
        self.fee_bps,
    )
}

#[test_only]
public fun order_filled_fields(self: &OrderFilled): (ID, u64, u64, u64, u64, u64) {
    (self.order_id, self.input, self.output, self.input_fee, self.output_fee, self.fills_left)
}

#[test_only]
public fun order_closed_fields(self: &OrderClosed): (ID, u64, bool) {
    (self.order_id, self.refund, self.cancelled)
}

// === Events ===

/// The owner escrowed an order with these terms.
public struct OrderCreated has copy, drop {
    order_id: ID,
    owner: address,
    recipient: address,
    trigger: Trigger,
    input_type: TypeName,
    output_type: TypeName,
    input_amount: u64,
    fills: u64,
    floor_output: u64,
    floor_input: u64,
    expires_at_ms: u64,
    fee_bps: u64,
}

/// A keeper filled one slice; the fees went to the treasury and the rest to the recipient.
public struct OrderFilled has copy, drop {
    order_id: ID,
    input: u64,
    output: u64,
    input_fee: u64,
    output_fee: u64,
    fills_left: u64,
}

/// The order was deleted; `cancelled` when by its owner, otherwise retired once finished or
/// expired.
public struct OrderClosed has copy, drop {
    order_id: ID,
    refund: u64,
    cancelled: bool,
}

// === Imports ===

use blast_admin::{blast_acl::AdminWitness, package_version::PackageVersion};

use blast_core::blast_treasury::Treasury;

use blast_orders::{
    blast_orders::{BLAST_ORDERS, OrderKeeper},
    constants,
    fee_rate::{Self, FeeRate},
    price::Price,
};

use std::type_name::{Self, TypeName};

use sui::{balance::Balance, clock::Clock, coin::Coin, event};
