// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the treasury's abort location.
#[allow(lint(abort_without_constant))]
/// The one address every Blast fee is paid to, for every product and vault. The new address first
/// accepts by signing, then a `TreasuryAdmin` schedules the change behind the applied delay, a
/// `CancelAdmin` cancels it, and anyone applies a ready one.
///
/// Acceptance comes before scheduling, so every scheduled change already names an address someone
/// can sign for. `apply_destination` needs no check of its own, and this package has no version
/// gate that could stop a caller of an earlier `apply_destination`.
module blast_core::blast_treasury;

// === Public Types ===

/// Shared singleton holding the protocol destination. It has no destroy: every ledger pays
/// through it, so deleting it would strand Blast's held fees in every launch, presale, and vault.
public struct Treasury has key {
    id: UID,
    destination: Delayed<DestinationKey, address>,
}

/// Keys the destination's delayed lifecycle.
public struct DestinationKey() has copy, drop, store;

/// Keys one address's signed acceptance on the treasury's UID; scheduling that address consumes it.
public struct DestinationAcceptanceKey has copy, drop, store {
    destination: address,
}

// === Private Initialization ===

fun init(ctx: &mut TxContext) {
    transfer::share_object(new(@blast_treasury, ctx));
}

// === Public Functions ===

/// Accepts the treasury role for the transaction's sender, so a `TreasuryAdmin` may schedule it as
/// the destination. Only an account can sign this, and Quote fees arrive as a `PayoutCredit` its
/// owner must sign for, so an object address or a mistyped address never becomes the destination.
/// Accepting grants nothing by itself; accepting twice aborts.
public fun accept_destination(self: &mut Treasury, ctx: &mut TxContext) {
    let key = DestinationAcceptanceKey { destination: ctx.sender() };
    assert!(!dynamic_field::exists(&self.id, key), blast_core::errors::already_accepted!());

    dynamic_field::add(&mut self.id, key, true);

    blast_core_events::treasury_destination_accepted(self.id.to_inner(), key.destination);
}

/// Schedules a new nonzero destination and next delay, ready after the applied delay. A destination
/// other than the current one must be a signing account that called `accept_destination`; each
/// acceptance serves one call, so replacing or repeating a proposal needs a new one. A change of
/// only the delay keeps the current destination and needs no acceptance.
public fun schedule_destination(
    self: &mut Treasury,
    _: &AdminWitness<TreasuryAdmin>,
    destination: address,
    delay_ms: u64,
    clock: &Clock,
) {
    assert!(destination != @0x0, blast_core::errors::invalid_treasury!());
    if (destination != self.destination()) {
        assert!(
            self.is_destination_accepted(destination),
            blast_core::errors::destination_not_accepted!(),
        );
        let _: bool = dynamic_field::remove(
            &mut self.id,
            DestinationAcceptanceKey { destination },
        );
    };

    self.destination.schedule(destination, delay_ms, clock);
}

/// Applies the scheduled destination once ready.
public fun apply_destination(self: &mut Treasury, clock: &Clock) {
    self.destination.apply(clock);
}

/// Cancels the pending change, even a ready one.
public fun cancel_destination(self: &mut Treasury, _: &AdminWitness<CancelAdmin>) {
    self.destination.cancel();
}

/// The address Blast's fees are paid to now.
public fun destination(self: &Treasury): address {
    self.destination.value()
}

/// Whether `destination` has signed an acceptance that no schedule has consumed.
public fun is_destination_accepted(self: &Treasury, destination: address): bool {
    dynamic_field::exists(&self.id, DestinationAcceptanceKey { destination })
}

/// The delay the next change waits, in milliseconds.
public fun delay_ms(self: &Treasury): u64 {
    self.destination.delay_ms()
}

/// The scheduled destination with its next delay and ready time, if any.
public fun pending_destination(self: &Treasury): Option<Proposal<address>> {
    self.destination.pending()
}

/// Whether `apply_destination` would succeed now: a destination is scheduled, its ready time has
/// passed, and its next delay still fits in a Unix millisecond timestamp.
public fun is_destination_ready(self: &Treasury, clock: &Clock): bool {
    self.destination.is_ready(clock)
}

/// Whether every change waits a nonzero delay.
public fun is_guarded(self: &Treasury): bool {
    self.destination.is_guarded()
}

// === Private Functions ===

fun new(destination: address, ctx: &mut TxContext): Treasury {
    assert!(destination != @0x0, blast_core::errors::invalid_treasury!());
    let id = object::new(ctx);
    let destination_setting = delayed::new(
        DestinationKey(),
        &id,
        destination,
        constants::initial_treasury_delay_ms!(),
    );

    Treasury { id, destination: destination_setting }
}

// === Test-Only Functions ===

#[test_only]
public fun new_for_testing(destination: address, ctx: &mut TxContext): Treasury {
    new(destination, ctx)
}

#[test_only]
/// Accepts as `destination`, for tests whose transaction another account sends.
public fun accept_destination_for_testing(self: &mut Treasury, destination: address) {
    self.accept_destination(&mut tx_context::new_from_hint(destination, 0, 0, 0, 0));
}

// === Imports ===

use blast_admin::{blast_acl::AdminWitness, delayed::{Self, Delayed, Proposal}};

use blast_core::{blast_core_events, blast_domain::{CancelAdmin, TreasuryAdmin}, constants};

use sui::{clock::Clock, dynamic_field};
