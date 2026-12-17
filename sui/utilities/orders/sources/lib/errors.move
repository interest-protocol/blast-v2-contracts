// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[allow(unused_const)]
/// Package error registry: numeric macros and matching test-only constants.
module blast_orders::errors;

// === Errors ===

#[test_only]
/// The order's input and output coins are the same type.
const ESameCoin: u64 = 0;

#[test_only]
/// The recipient is the zero address.
const EInvalidRecipient: u64 = 1;

#[test_only]
/// A price has a zero side.
const EInvalidPrice: u64 = 2;

#[test_only]
/// The expiry is not in the future, or is further than the longest order lifetime.
const EInvalidExpiry: u64 = 3;

#[test_only]
/// A DCA has fewer than two fills or more than the maximum.
const EInvalidFills: u64 = 4;

#[test_only]
/// A DCA interval is zero, too long, or its schedule cannot finish before expiry.
const EInvalidSchedule: u64 = 5;

#[test_only]
/// The escrow cannot give every fill at least one unit.
const EInvalidAmount: u64 = 6;

#[test_only]
/// The fee differs from the rate the owner approved.
const EFeeChanged: u64 = 7;

#[test_only]
/// The fee is above its maximum.
const EFeeTooHigh: u64 = 8;

#[test_only]
/// The fee is already that rate.
const EFeeUnchanged: u64 = 9;

#[test_only]
/// Only the order's owner may cancel it.
const ENotOwner: u64 = 10;

#[test_only]
/// The order has no fills left.
const EFinished: u64 = 11;

#[test_only]
/// The order has expired.
const EExpired: u64 = 12;

#[test_only]
/// The next DCA fill is not due yet.
const ETooEarly: u64 = 13;

#[test_only]
/// A fill is settled against an order other than the one it was taken from.
const EWrongOrder: u64 = 14;

#[test_only]
/// A fill pays less than the order's floor.
const EBelowFloor: u64 = 15;

#[test_only]
/// The order is neither finished nor expired.
const EStillOpen: u64 = 16;

#[test_only]
/// A Blast delay is unguarded, so the package cannot be unpaused.
const EUnguardedDelay: u64 = 17;

#[test_only]
/// A trailing stop's drop is zero or the whole price.
const EInvalidDrop: u64 = 18;

#[test_only]
/// A stop-loss's stop level is below its floor.
const EInvalidStop: u64 = 19;

macro public(package) fun same_coin(): u64 { 0 }

macro public(package) fun invalid_recipient(): u64 { 1 }

macro public(package) fun invalid_price(): u64 { 2 }

macro public(package) fun invalid_expiry(): u64 { 3 }

macro public(package) fun invalid_fills(): u64 { 4 }

macro public(package) fun invalid_schedule(): u64 { 5 }

macro public(package) fun invalid_amount(): u64 { 6 }

macro public(package) fun fee_changed(): u64 { 7 }

macro public(package) fun fee_too_high(): u64 { 8 }

macro public(package) fun fee_unchanged(): u64 { 9 }

macro public(package) fun not_owner(): u64 { 10 }

macro public(package) fun finished(): u64 { 11 }

macro public(package) fun expired(): u64 { 12 }

macro public(package) fun too_early(): u64 { 13 }

macro public(package) fun wrong_order(): u64 { 14 }

macro public(package) fun below_floor(): u64 { 15 }

macro public(package) fun still_open(): u64 { 16 }

macro public(package) fun unguarded_delay(): u64 { 17 }

macro public(package) fun invalid_drop(): u64 { 18 }

macro public(package) fun invalid_stop(): u64 { 19 }
