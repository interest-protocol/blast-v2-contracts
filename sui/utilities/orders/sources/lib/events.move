// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Order event payloads and their package-only emitters, typed by the coin an order spends and the
/// coin it buys. Pauses and versions emit from `blast_admin`.
module blast_orders::events;

// === Package Functions ===

public(package) fun fee_changed(previous_bps: u64, fee_bps: u64) {
    sui::event::emit(FeeChanged { previous_bps, fee_bps });
}

public(package) fun order_created<Input, Output>(
    order_id: ID,
    recipient: address,
    trigger: Trigger,
    input_amount: u64,
    floor: Price,
    expires_at_ms: u64,
    fee_bps: u64,
) {
    sui::event::emit(OrderCreated<Input, Output> {
        order_id,
        recipient,
        trigger,
        input_amount,
        floor,
        expires_at_ms,
        fee_bps,
    });
}

public(package) fun order_filled<Input, Output>(
    order_id: ID,
    input: u64,
    output: u64,
    input_fee: u64,
    output_fee: u64,
    fills_left: u64,
) {
    sui::event::emit(OrderFilled<Input, Output> {
        order_id,
        input,
        output,
        input_fee,
        output_fee,
        fills_left,
    });
}

public(package) fun order_closed<Input, Output>(order_id: ID, refund: u64, cancelled: bool) {
    sui::event::emit(OrderClosed<Input, Output> { order_id, refund, cancelled });
}

// === Test-Only Functions ===

#[test_only]
public fun fee_changed_fields(self: &FeeChanged): (u64, u64) {
    (self.previous_bps, self.fee_bps)
}

#[test_only]
public fun order_created_fields<Input, Output>(
    self: &OrderCreated<Input, Output>,
): (ID, address, Trigger, u64, Price, u64, u64) {
    (
        self.order_id,
        self.recipient,
        self.trigger,
        self.input_amount,
        self.floor,
        self.expires_at_ms,
        self.fee_bps,
    )
}

#[test_only]
public fun order_filled_fields<Input, Output>(
    self: &OrderFilled<Input, Output>,
): (ID, u64, u64, u64, u64, u64) {
    (self.order_id, self.input, self.output, self.input_fee, self.output_fee, self.fills_left)
}

#[test_only]
public fun order_closed_fields<Input, Output>(self: &OrderClosed<Input, Output>): (ID, u64, bool) {
    (self.order_id, self.refund, self.cancelled)
}

// === Events ===

/// Change in the fee applied to new orders.
public struct FeeChanged has copy, drop {
    previous_bps: u64,
    fee_bps: u64,
}

/// The transaction sender escrowed an order with these terms; it is the order's owner.
public struct OrderCreated<phantom Input, phantom Output> has copy, drop {
    order_id: ID,
    recipient: address,
    trigger: Trigger,
    input_amount: u64,
    floor: Price,
    expires_at_ms: u64,
    fee_bps: u64,
}

/// A keeper filled one slice. The fees went to the treasury and `output - output_fee` to the
/// recipient.
public struct OrderFilled<phantom Input, phantom Output> has copy, drop {
    order_id: ID,
    input: u64,
    output: u64,
    input_fee: u64,
    output_fee: u64,
    fills_left: u64,
}

/// The order was deleted and `refund` returned to its owner: by the owner when `cancelled`,
/// otherwise retired once finished or expired.
public struct OrderClosed<phantom Input, phantom Output> has copy, drop {
    order_id: ID,
    refund: u64,
    cancelled: bool,
}

// === Imports ===

use blast_orders::{price::Price, trigger::Trigger};
