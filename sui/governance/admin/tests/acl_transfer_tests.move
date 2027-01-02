// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// Stateful tests for the singleton ACL's delayed root-capability transfer.
module blast_admin::acl_transfer_tests;

// === Constants ===

const ROOT: address = @0xA11CE;

const NEW_ROOT: address = @0xB0B;

const OTHER: address = @0xDAD;

const NOW_AT_MS: u64 = 1_000;

const TRANSFER_DELAY_MS: u64 = 7 * 24 * 60 * 60 * 1_000;

// === Test-Only Types ===

public struct Fixture {
    scenario: Scenario,
    acl: ACL,
    root: Option<SuperAdminCap>,
    clock: Clock,
}

// === Tests ===

#[test]
fun the_transfer_delay_is_seven_days() {
    assert_eq!(blast_acl::super_admin_transfer_delay_ms(), TRANSFER_DELAY_MS);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_cancelled_transfer_cannot_be_accepted_even_after_its_delay() {
    let mut fixture = start();
    fixture.begin_transfer(NEW_ROOT);
    fixture.clock.set_for_testing(NOW_AT_MS + TRANSFER_DELAY_MS);

    fixture.cancel_transfer();
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.accept_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_replaced_recipient_cannot_accept_even_after_its_delay() {
    let mut fixture = start();
    fixture.begin_transfer(NEW_ROOT);
    fixture.clock.set_for_testing(NOW_AT_MS + TRANSFER_DELAY_MS);

    fixture.begin_transfer(OTHER);
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.accept_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun an_accepted_transfer_cannot_be_accepted_twice() {
    let mut fixture = start();
    fixture.begin_transfer(NEW_ROOT);
    fixture.clock.set_for_testing(NOW_AT_MS + TRANSFER_DELAY_MS);
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.accept_transfer();

    fixture.accept_transfer();

    destroy(fixture);
}

#[test]
fun transfer_accepts_at_the_exact_deadline_and_old_root_can_then_be_destroyed() {
    let mut fixture = start();
    let previous_root_id = fixture.root.borrow().super_admin_cap_id_for_testing();

    fixture.begin_transfer(NEW_ROOT);
    let started = events::collect_one<ActionScheduled<SuperAdminTransfer, address>>(0);
    let (parent, _, change, delay_ms, executable_at_ms) = started.action_scheduled_fields();
    assert_eq!(parent, object::id(&fixture.acl));
    assert_eq!(change.action(), option::some(NEW_ROOT));
    assert_eq!(delay_ms, TRANSFER_DELAY_MS);
    assert_eq!(executable_at_ms, NOW_AT_MS + TRANSFER_DELAY_MS);

    fixture.clock.set_for_testing(executable_at_ms);
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.accept_transfer();

    let transferred = events::collect_one<SuperAdminTransferred>(0);
    let (emitted_previous_id, new_root_id, emitted_recipient) =
        transferred.super_admin_transferred_fields();
    assert_eq!(emitted_previous_id, previous_root_id);
    assert_eq!(emitted_recipient, NEW_ROOT);

    fixture.scenario.next_tx(NEW_ROOT);
    let new_root = fixture.scenario.take_from_sender<SuperAdminCap>();
    assert_eq!(new_root.super_admin_cap_id_for_testing(), new_root_id);
    assert_eq!(fixture.acl.super_admin_cap_id(), new_root_id);
    fixture.acl.destroy_retired_super_admin_cap(fixture.root.extract());
    let destroyed = events::collect_one<SuperAdminCapDestroyed>(0);
    assert_eq!(destroyed.super_admin_cap_destroyed_fields(), previous_root_id);
    fixture.root.fill(new_root);

    destroy(fixture);
}

#[test]
fun replacement_cancels_the_previous_recipient_and_restarts_the_delay() {
    let mut fixture = start();

    fixture.begin_transfer(NEW_ROOT);
    fixture.clock.set_for_testing(NOW_AT_MS + 10);
    fixture.nominate(OTHER);

    let cancelled = events::collect_one<ActionCancelled<SuperAdminTransfer, address>>(0);
    let (_, _, change, _, executable_at_ms) = cancelled.action_cancelled_fields();
    assert_eq!(change.action(), option::some(NEW_ROOT));
    assert_eq!(executable_at_ms, NOW_AT_MS + TRANSFER_DELAY_MS);
    assert!(fixture.acl.super_admin_transfer().pending().is_none());

    fixture.scenario.next_tx(OTHER);
    fixture.confirm_transfer();
    let pending = fixture.acl.super_admin_transfer().pending().destroy_some();
    assert_eq!(pending.value().action(), option::some(OTHER));
    assert_eq!(pending.ready_at_ms(), NOW_AT_MS + 10 + TRANSFER_DELAY_MS);

    destroy(fixture);
}

#[test]
fun the_delay_starts_when_the_nominee_confirms() {
    let mut fixture = start();
    let root_id = fixture.acl.super_admin_cap_id();

    fixture.nominate(NEW_ROOT);
    let nominated = events::collect_one<SignerNominated<SuperAdminTransfer>>(0);
    let (nominating_root_id, nominee, expires_at_ms) = nominated.signer_nominated_fields();
    assert_eq!(nominating_root_id, root_id);
    assert_eq!(nominee, NEW_ROOT);
    assert_eq!(expires_at_ms, NOW_AT_MS + blast_acl::nomination_window_ms_for_testing());
    assert!(fixture.acl.super_admin_transfer().pending().is_none());

    fixture.clock.set_for_testing(expires_at_ms - 1);
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();
    let removed = events::collect_one<SignerNominationRemoved<SuperAdminTransfer>>(0);
    let (nominating_root_id, nominee) = removed.signer_nomination_removed_fields();
    assert_eq!(nominating_root_id, root_id);
    assert_eq!(nominee, NEW_ROOT);
    let pending = fixture.acl.super_admin_transfer().pending().destroy_some();
    assert_eq!(pending.ready_at_ms(), expires_at_ms - 1 + TRANSFER_DELAY_MS);

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENominationExpired, location = blast_admin::blast_acl)]
fun a_nomination_lapses_at_the_end_of_its_window() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);

    fixture.clock.set_for_testing(NOW_AT_MS + blast_acl::nomination_window_ms_for_testing());
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun an_unconfirmed_nominee_cannot_accept() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);

    fixture.clock.set_for_testing(NOW_AT_MS + TRANSFER_DELAY_MS);
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.accept_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun an_outsider_cannot_confirm() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);

    fixture.scenario.next_tx(OTHER);
    fixture.confirm_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_replaced_nominee_cannot_confirm() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);
    fixture.nominate(OTHER);

    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_cancelled_nominee_cannot_confirm() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);
    fixture.cancel_transfer();

    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_root_change_voids_an_unconfirmed_nomination() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);

    destroy(fixture.acl.legacy_rotation_for_testing(fixture.scenario.ctx()));
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::EProposalPending, location = blast_admin::blast_acl)]
/// An earlier package version schedules at once and leaves the older nomination in place.
fun a_stale_nominee_cannot_replace_a_transfer_scheduled_by_an_earlier_version() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);
    fixture.legacy_begin_transfer(OTHER);

    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();

    destroy(fixture);
}

#[test]
/// A cancellation through an earlier version leaves the nomination open; only the latest one ends it.
fun a_nomination_survives_a_transfer_scheduled_and_cancelled_by_an_earlier_version() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);
    fixture.legacy_begin_transfer(OTHER);
    fixture.acl.legacy_cancel_super_admin_transfer_for_testing();
    assert_eq!(fixture.acl.nominee_for_testing<SuperAdminTransfer>(), option::some(NEW_ROOT));

    fixture.scenario.next_tx(NEW_ROOT);
    fixture.confirm_transfer();
    let pending = fixture.acl.super_admin_transfer().pending().destroy_some();
    assert_eq!(pending.value().action(), option::some(NEW_ROOT));

    destroy(fixture);
}

#[test]
fun cancellation_drops_both_a_nomination_and_a_transfer_scheduled_by_an_earlier_version() {
    let mut fixture = start();
    fixture.nominate(NEW_ROOT);
    fixture.legacy_begin_transfer(OTHER);

    fixture.cancel_transfer();

    assert!(fixture.acl.nominee_for_testing<SuperAdminTransfer>().is_none());
    assert!(fixture.acl.super_admin_transfer().pending().is_none());

    destroy(fixture);
}

#[test]
fun the_transfer_slot_is_owned_by_the_acl_with_a_seven_day_delay() {
    let fixture = start();

    let created = events::collect_one<ActionCreated<SuperAdminTransfer, address>>(0);
    let (parent, _, delay_ms) = created.action_created_fields();
    assert_eq!(parent, object::id(&fixture.acl));
    assert_eq!(delay_ms, TRANSFER_DELAY_MS);

    destroy(fixture);
}

#[test]
fun current_root_can_cancel_a_pending_transfer() {
    let mut fixture = start();

    fixture.begin_transfer(NEW_ROOT);
    fixture.cancel_transfer();

    let cancelled = events::collect_one<ActionCancelled<SuperAdminTransfer, address>>(0);
    let (_, _, change, _, executable_at_ms) = cancelled.action_cancelled_fields();
    assert_eq!(change.action(), option::some(NEW_ROOT));
    assert_eq!(executable_at_ms, NOW_AT_MS + TRANSFER_DELAY_MS);
    assert!(fixture.acl.super_admin_transfer().pending().is_none());

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminRecipient, location = blast_admin::blast_acl)]
fun transfer_rejects_zero_recipient() {
    let mut fixture = start();

    fixture.begin_transfer(@0x0);

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminRecipient, location = blast_admin::blast_acl)]
fun transfer_rejects_the_current_sender() {
    let mut fixture = start();

    fixture.begin_transfer(ROOT);

    destroy(fixture);
}

#[test]
fun renominating_the_pending_recipient_restarts_the_delay() {
    let mut fixture = start();

    fixture.begin_transfer(NEW_ROOT);
    fixture.clock.set_for_testing(NOW_AT_MS + 10);
    fixture.begin_transfer(NEW_ROOT);

    let pending = fixture.acl.super_admin_transfer().pending().destroy_some();
    assert_eq!(pending.value().action(), option::some(NEW_ROOT));
    assert_eq!(pending.ready_at_ms(), NOW_AT_MS + 10 + TRANSFER_DELAY_MS);

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotReady, location = blast_admin::delayed)]
fun transfer_cannot_be_accepted_early() {
    let mut fixture = start();

    fixture.begin_transfer(NEW_ROOT);
    fixture.scenario.next_tx(NEW_ROOT);
    fixture.accept_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun transfer_rejects_the_wrong_sender_before_time_check() {
    let mut fixture = start();

    fixture.begin_transfer(NEW_ROOT);
    fixture.scenario.next_tx(OTHER);
    fixture.accept_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ENoPending, location = blast_admin::delayed_action)]
fun cancellation_requires_a_pending_transfer() {
    let mut fixture = start();

    fixture.cancel_transfer();

    destroy(fixture);
}

#[test]
#[expected_failure(abort_code = errors::ESuperAdminCapStillActive, location = blast_admin::blast_acl)]
fun active_root_cap_cannot_be_destroyed() {
    let mut fixture = start();

    fixture.acl.destroy_retired_super_admin_cap(fixture.root.extract());

    destroy(fixture);
}

// === Test Helpers ===

fun start(): Fixture {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, acl) = blast_acl::new_for_testing(scenario.ctx());
    let mut clock = clock::create_for_testing(scenario.ctx());
    clock.set_for_testing(NOW_AT_MS);

    Fixture {
        scenario,
        acl,
        root: option::some(root),
        clock,
    }
}

/// The root nominates `recipient`, which confirms in its own transaction.
fun begin_transfer(self: &mut Fixture, recipient: address) {
    self.nominate(recipient);
    self.scenario.next_tx(recipient);
    self.confirm_transfer();
}

fun nominate(self: &mut Fixture, recipient: address) {
    let Fixture { scenario, acl, root, clock } = self;
    scenario.next_tx(ROOT);
    acl.begin_super_admin_transfer(root.borrow(), recipient, clock, scenario.ctx());
}

fun confirm_transfer(self: &mut Fixture) {
    let Fixture { scenario, acl, clock, .. } = self;
    acl.confirm_super_admin_transfer(clock, scenario.ctx());
}

fun legacy_begin_transfer(self: &mut Fixture, recipient: address) {
    let Fixture { acl, clock, .. } = self;
    acl.legacy_begin_super_admin_transfer_for_testing(recipient, clock);
}

fun accept_transfer(self: &mut Fixture) {
    let Fixture { scenario, acl, clock, .. } = self;
    acl.accept_super_admin_transfer(clock, scenario.ctx());
}

fun cancel_transfer(self: &mut Fixture) {
    let Fixture { acl, root, .. } = self;
    acl.cancel_super_admin_transfer(root.borrow());
}

// === Imports ===

use blast_admin::{
    blast_acl::{Self, ACL, SuperAdminCap, SuperAdminTransfer},
    blast_admin_events::{
        Self as events, SignerNominated, SignerNominationRemoved, SuperAdminCapDestroyed,
        SuperAdminTransferred,
    },
    delayed_action::{ActionCancelled, ActionCreated, ActionScheduled},
    errors,
};

use std::unit_test::{assert_eq, destroy};

use sui::{clock::{Self, Clock}, test_scenario::{Self, Scenario}};
