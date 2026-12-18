// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_core::blast_treasury_tests;

// === Constants ===

const GENESIS: address = @0x7EA5;
const NEXT: address = @0x7EA6;
const DELAY_MS: u64 = 48 * 60 * 60 * 1_000;

// === Tests ===

#[test]
fun a_new_destination_waits_the_applied_delay_and_anyone_applies_it() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    assert!(treasury.is_guarded());

    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    assert_eq!(treasury.destination(), GENESIS);

    clock.increment_for_testing(DELAY_MS);
    treasury.apply_destination(&clock);
    assert_eq!(treasury.destination(), NEXT);
    assert!(treasury.pending_destination().is_none());

    destroy(treasury);
    destroy(clock);
}

#[test]
fun the_treasury_reads_its_delay_and_pending_destination() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    assert_eq!(treasury.delay_ms(), DELAY_MS);
    assert!(treasury.pending_destination().is_none());

    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    assert_eq!(treasury.pending_destination().destroy_some().value(), NEXT);

    treasury.cancel_destination(&blast_acl::witness_for_testing<CancelAdmin>());
    assert!(treasury.pending_destination().is_none());
    assert_eq!(treasury.destination(), GENESIS);

    destroy(treasury);
    destroy(clock);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed)]
fun a_destination_cannot_apply_before_its_delay() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);

    clock.increment_for_testing(DELAY_MS - 1);
    treasury.apply_destination(&clock);

    abort
}

#[test]
/// `is_destination_ready` answers what `apply_destination` would do: false with nothing scheduled,
/// before the delay, after cancellation, and once applied; true from the ready time on.
fun destination_readiness_follows_the_schedule_and_its_delay() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    assert!(!treasury.is_destination_ready(&clock));

    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    clock.increment_for_testing(DELAY_MS - 1);
    assert!(!treasury.is_destination_ready(&clock));
    clock.increment_for_testing(1);
    assert!(treasury.is_destination_ready(&clock));
    clock.increment_for_testing(1);
    assert!(treasury.is_destination_ready(&clock));

    treasury.cancel_destination(&blast_acl::witness_for_testing<CancelAdmin>());
    assert!(!treasury.is_destination_ready(&clock));

    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    clock.increment_for_testing(DELAY_MS);
    treasury.apply_destination(&clock);
    assert!(!treasury.is_destination_ready(&clock));

    destroy(treasury);
    destroy(clock);
}

#[test]
/// A ready time whose next delay no longer fits in a timestamp is not ready, as
/// `apply_destination` would abort.
fun a_destination_is_not_ready_once_its_next_delay_would_overflow() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);

    clock.set_for_testing(std::u64::max_value!() - DELAY_MS);
    assert!(treasury.is_destination_ready(&clock));
    clock.increment_for_testing(1);
    assert!(!treasury.is_destination_ready(&clock));

    destroy(treasury);
    destroy(clock);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EInvalidDelay, location = blast_admin::delayed)]
fun a_destination_cannot_apply_once_its_next_delay_would_overflow() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);

    clock.set_for_testing(std::u64::max_value!() - DELAY_MS + 1);
    treasury.apply_destination(&clock);

    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed)]
fun a_cancelled_destination_cannot_apply() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    treasury.cancel_destination(&blast_acl::witness_for_testing<CancelAdmin>());

    clock.increment_for_testing(DELAY_MS);
    treasury.apply_destination(&clock);

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EInvalidTreasury,
    location = blast_core::blast_treasury,
)]
fun a_destination_must_be_a_nonzero_address() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);

    treasury.schedule_destination(&treasury_admin(), @0x0, DELAY_MS, &clock);

    abort
}

#[test]
/// The finding: an address nobody signs for, such as a mistyped one, was accepted and later paid.
#[expected_failure(
    abort_code = blast_core::errors::EDestinationNotAccepted,
    location = blast_core::blast_treasury,
)]
fun a_destination_that_never_accepted_cannot_be_scheduled() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);

    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EDestinationNotAccepted,
    location = blast_core::blast_treasury,
)]
fun one_accounts_acceptance_does_not_cover_another_destination() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    treasury.accept_destination_for_testing(NEXT);

    treasury.schedule_destination(&treasury_admin(), @0xBAD, DELAY_MS, &clock);

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EDestinationNotAccepted,
    location = blast_core::blast_treasury,
)]
fun an_acceptance_serves_one_schedule() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    treasury.accept_destination_for_testing(NEXT);
    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    treasury.cancel_destination(&blast_acl::witness_for_testing<CancelAdmin>());

    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);

    abort
}

#[test]
fun accepting_records_the_signer_until_a_schedule_consumes_it() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);
    assert!(!treasury.is_destination_accepted(NEXT));

    treasury.accept_destination(&mut tx_context::new_from_hint(NEXT, 0, 0, 0, 0));
    assert!(treasury.is_destination_accepted(NEXT));
    assert_eq!(treasury.destination(), GENESIS);
    let events = event::events_by_type<TreasuryDestinationAccepted>();
    assert_eq!(events.length(), 1);
    let (treasury_id, destination) = events[0].treasury_destination_accepted_fields();
    assert_eq!(treasury_id, object::id(&treasury));
    assert_eq!(destination, NEXT);

    treasury.schedule_destination(&treasury_admin(), NEXT, DELAY_MS, &clock);
    assert!(!treasury.is_destination_accepted(NEXT));

    destroy(treasury);
    destroy(clock);
}

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EAlreadyAccepted,
    location = blast_core::blast_treasury,
)]
fun an_account_cannot_accept_twice() {
    let mut treasury = blast_treasury::new_for_testing(GENESIS, &mut tx_context::dummy());

    treasury.accept_destination_for_testing(NEXT);
    treasury.accept_destination_for_testing(NEXT);

    abort
}

#[test]
fun changing_only_the_delay_needs_no_acceptance() {
    let ctx = &mut tx_context::dummy();
    let mut clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);

    treasury.schedule_destination(&treasury_admin(), GENESIS, 2 * DELAY_MS, &clock);
    clock.increment_for_testing(DELAY_MS);
    treasury.apply_destination(&clock);
    assert_eq!(treasury.delay_ms(), 2 * DELAY_MS);

    destroy(treasury);
    destroy(clock);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EUnchanged, location = blast_admin::delayed)]
fun an_unchanged_destination_and_delay_is_rejected() {
    let ctx = &mut tx_context::dummy();
    let clock = clock::create_for_testing(ctx);
    let mut treasury = blast_treasury::new_for_testing(GENESIS, ctx);

    treasury.schedule_destination(&treasury_admin(), GENESIS, DELAY_MS, &clock);

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EInvalidTreasury,
    location = blast_core::blast_treasury,
)]
fun the_genesis_destination_must_be_set() {
    destroy(blast_treasury::new_for_testing(@0x0, &mut tx_context::dummy()));
}

// === Test Helpers ===

fun treasury_admin(): AdminWitness<TreasuryAdmin> { blast_acl::witness_for_testing() }

// === Imports ===

use blast_admin::blast_acl::{Self, AdminWitness};

use blast_core::{
    blast_core_events::TreasuryDestinationAccepted,
    blast_domain::{CancelAdmin, TreasuryAdmin},
    blast_treasury
};

use std::unit_test::{assert_eq, destroy};

use sui::{clock, event};
