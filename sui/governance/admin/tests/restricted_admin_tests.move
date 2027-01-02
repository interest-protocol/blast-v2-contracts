// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// Track one restricted cap through wallet ownership, ACL custody and retirement.
module blast_admin::restricted_admin_tests;

// === Constants ===

const ROOT: address = @0xA11CE;
const HOLDER: address = @0xB0B;
const NEXT: address = @0xDAD;

// === Test-Only Types ===

public struct FeeAdmin()
public struct RiskAdmin()

public struct Fixture {
    scenario: Scenario,
    acl: ACL,
    root: SuperAdminCap,
    id: ID,
}

// === Tests ===

#[test]
fun grant_and_handover_keep_one_id_and_use_the_current_roles() {
    let mut f = start();
    assert!(f.acl.admin_roles(f.id).is_empty());
    f.accept(HOLDER);
    f.check_transfer(HOLDER);
    f.grant_role<FeeAdmin>(HOLDER);

    let cap = f.take_cap(HOLDER);
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&cap);
    f.begin_transfer(cap, NEXT);
    f.check_nomination(HOLDER, NEXT);

    f.scenario.next_tx(ROOT);
    f.assert_in_custody();
    f.revoke_role<FeeAdmin>();
    f.accept(NEXT);
    f.check_transfer(NEXT);
    f.grant_role<RiskAdmin>(NEXT);
    let cap = f.take_cap(NEXT);
    assert!(!f.acl.has_role<FeeAdmin>(f.id));
    let _: AdminWitness<RiskAdmin> = f.acl.sign_in_restricted(&cap);

    f.scenario.next_tx(ROOT);
    f.revoke();
    f.scenario.next_tx(NEXT);
    f.acl.destroy_restricted_admin_cap(cap);
    f.check_destroyed(false);
    f.end();
}

#[test]
fun initial_cancellation_returns_the_cap_to_the_issuer() {
    let mut f = start();
    f.cancel(ROOT);
    let cap = f.take_cap(ROOT);
    f.begin_transfer(cap, NEXT);
    f.accept(NEXT);
    let cap = f.take_cap(NEXT);
    f.acl.destroy_restricted_admin_cap(cap);
    f.check_destroyed(true);
    f.end();
}

#[test]
fun cancellation_restores_the_original_holder_and_roles() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.cancel(HOLDER);
    let returned = f.take_cap(HOLDER);
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&returned);
    f.acl.destroy_restricted_admin_cap(returned);
    f.end();
}

#[test]
fun revoked_cap_in_acl_custody_can_be_deleted_without_a_wallet() {
    let mut f = start();
    f.revoke();
    f.scenario.next_tx(NEXT);
    f.delete_revoked();
    f.check_destroyed(false);
    f.scenario.next_tx(ROOT);
    assert!(test_scenario::receivable_object_ids_for_owner_id<RestrictedAdminCap>(
        object::id(&f.acl),
    ).is_empty());
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
/// An earlier package version cannot tell who holds the cap, so it must find no such administrator.
fun an_earlier_version_cannot_grant_a_role_to_a_depositor_that_cancelled() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.cancel(HOLDER);
    f.scenario.next_tx(ROOT);
    f.legacy_grant_role<RiskAdmin>();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun an_earlier_version_cannot_grant_a_role_to_a_deposited_cap() {
    let mut f = start();
    f.legacy_grant_role<FeeAdmin>();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun an_earlier_version_cannot_grant_a_role_to_a_held_cap() {
    let mut f = held_with_fee_role();
    f.legacy_grant_role<RiskAdmin>();
    f.end();
}

#[test]
fun both_administrator_kinds_are_counted_and_revoked_by_id() {
    let mut f = held_with_fee_role();
    let admin_id = f.grant_admin_with_role<RiskAdmin>(NEXT);
    assert_eq!(f.acl.admin_count(), 2);
    assert!(f.acl.has_role<FeeAdmin>(f.id) && !f.acl.has_role<RiskAdmin>(f.id));
    assert!(f.acl.has_role<RiskAdmin>(admin_id) && !f.acl.has_role<FeeAdmin>(admin_id));

    f.revoke();
    assert_eq!(f.acl.admin_count(), 1);
    assert!(f.acl.is_admin(admin_id));
    f.revoke_id(admin_id);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun a_revoked_holder_cannot_sign_in() {
    let mut f = held_with_fee_role();
    f.scenario.next_tx(ROOT);
    f.revoke();
    let cap = f.take_cap(HOLDER);
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&cap);
    destroy(cap);
    f.end();
}

#[test]
fun a_role_revoked_in_custody_stays_revoked_after_cancellation() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.scenario.next_tx(ROOT);
    f.revoke_role<FeeAdmin>();
    f.cancel(HOLDER);
    assert!(f.acl.admin_roles(f.id).is_empty());
    let returned = f.take_cap(HOLDER);
    f.acl.destroy_restricted_admin_cap(returned);
    f.end();
}

#[test]
fun a_later_handover_records_the_roles_held_at_its_own_deposit() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.cancel(HOLDER);
    f.grant_role<RiskAdmin>(HOLDER);
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.cancel(HOLDER);
    assert!(f.acl.has_role<RiskAdmin>(f.id));
    assert!(f.acl.has_role<FeeAdmin>(f.id));
    let returned = f.take_cap(HOLDER);
    f.acl.destroy_restricted_admin_cap(returned);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotRestrictedAdminHolder, location = blast_admin::blast_acl)]
fun a_role_for_the_nominee_cannot_reach_a_depositor_that_cancelled() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.cancel(HOLDER);
    f.scenario.next_tx(ROOT);
    f.grant_role<RiskAdmin>(NEXT);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotRestrictedAdminHolder, location = blast_admin::blast_acl)]
fun no_role_can_be_granted_to_the_nominee_before_it_accepts() {
    let mut f = start();
    f.grant_role<FeeAdmin>(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotRestrictedAdminHolder, location = blast_admin::blast_acl)]
fun no_role_can_be_granted_to_the_depositor_during_a_handover() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.scenario.next_tx(ROOT);
    f.grant_role<RiskAdmin>(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotRestrictedAdminHolder, location = blast_admin::blast_acl)]
fun no_role_can_be_granted_to_the_previous_holder_after_acceptance() {
    let mut f = held_with_fee_role();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.accept(NEXT);
    f.scenario.next_tx(ROOT);
    f.grant_role<RiskAdmin>(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotRestrictedAdminHolder, location = blast_admin::blast_acl)]
fun an_admin_cap_takes_no_restricted_role() {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, mut acl) = blast_acl::new_for_testing(scenario.ctx());
    acl.grant_admin(&root, HOLDER, scenario.ctx());
    let (id, _) = events::collect_one<AdminGranted>(0).admin_granted_fields();
    acl.grant_restricted_role<FeeAdmin>(&root, id, HOLDER);
    abort
}

#[test]
#[expected_failure(abort_code = errors::ERestrictedAdminCap, location = blast_admin::blast_acl)]
fun a_held_restricted_cap_takes_no_role_without_naming_its_holder() {
    let mut f = held_with_fee_role();
    f.grant_role_without_holder<RiskAdmin>();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERestrictedAdminCap, location = blast_admin::blast_acl)]
fun a_deposited_restricted_cap_takes_no_role_without_naming_its_holder() {
    let mut f = start();
    f.grant_role_without_holder<RiskAdmin>();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun a_revoked_restricted_cap_takes_no_role() {
    let mut f = held_with_fee_role();
    f.revoke();
    f.grant_role<RiskAdmin>(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminCap, location = blast_admin::blast_acl)]
fun a_former_root_cannot_grant_a_restricted_role() {
    let mut f = held_with_fee_role();
    let next_root = f.acl.legacy_rotation_for_testing(f.scenario.ctx());
    f.grant_role<RiskAdmin>(HOLDER);
    destroy(next_root);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EAdminRoleAlreadyGranted, location = blast_admin::blast_acl)]
fun a_restricted_role_cannot_be_granted_twice() {
    let mut f = held_with_fee_role();
    f.grant_role<FeeAdmin>(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminRecipient, location = blast_admin::blast_acl)]
fun cannot_grant_to_zero() {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, mut acl) = blast_acl::new_for_testing(scenario.ctx());
    acl.grant_restricted_admin(&root, @0x0, scenario.ctx());
    destroy(acl);
    destroy(root);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminRecipient, location = blast_admin::blast_acl)]
fun cannot_nominate_self() {
    let mut f = start();
    f.accept(HOLDER);
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminRecipient, location = blast_admin::blast_acl)]
fun cannot_nominate_the_acl() {
    let mut f = start();
    f.accept(HOLDER);
    let cap = f.take_cap(HOLDER);
    let acl_address = object::id(&f.acl).to_address();
    f.begin_transfer(cap, acl_address);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingRestrictedAdminRecipient, location = blast_admin::blast_acl)]
fun nomination_for_one_cap_does_not_authorize_another() {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, mut acl) = blast_acl::new_for_testing(scenario.ctx());
    acl.grant_restricted_admin(&root, HOLDER, scenario.ctx());
    let (first_id, _) = events::collect_one<AdminGranted>(0).admin_granted_fields();
    acl.grant_restricted_admin(&root, NEXT, scenario.ctx());

    scenario.next_tx(NEXT);
    let ticket = test_scenario::receiving_ticket_by_id<RestrictedAdminCap>(first_id);
    acl.accept_restricted_admin_transfer(ticket, scenario.ctx());
    destroy(acl);
    destroy(root);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingRestrictedAdminRecipient, location = blast_admin::blast_acl)]
fun issuer_cannot_accept_for_nominee() {
    let mut f = start();
    f.accept(ROOT);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingRestrictedAdminSender, location = blast_admin::blast_acl)]
fun nominee_cannot_cancel() {
    let mut f = start();
    f.cancel(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingRestrictedAdminRecipient, location = blast_admin::blast_acl)]
fun previous_nominee_cannot_accept_after_cancellation_and_renomination() {
    let mut f = start();
    f.cancel(ROOT);
    let cap = f.take_cap(ROOT);
    f.begin_transfer(cap, NEXT);
    f.accept(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun revoked_grant_cannot_be_accepted() {
    let mut f = start();
    f.revoke();
    f.accept(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun revoked_handover_cannot_be_cancelled() {
    let mut f = start();
    f.accept(HOLDER);
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.scenario.next_tx(ROOT);
    f.revoke();
    f.cancel(HOLDER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EAdminCapStillActive, location = blast_admin::blast_acl)]
fun cleanup_cannot_delete_a_live_grant() {
    let mut f = start();
    f.delete_revoked();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EAdminRoleNotGranted, location = blast_admin::blast_acl)]
fun restricted_sign_in_checks_role() {
    let mut f = start();
    f.accept(HOLDER);
    let cap = f.take_cap(HOLDER);
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&cap);
    destroy(cap);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun revoked_holder_cannot_nominate() {
    let mut f = start();
    f.accept(HOLDER);
    f.scenario.next_tx(ROOT);
    f.revoke();
    let cap = f.take_cap(HOLDER);
    f.begin_transfer(cap, NEXT);
    f.end();
}

// === Test Helpers ===

fun start(): Fixture {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, mut acl) = blast_acl::new_for_testing(scenario.ctx());
    acl.grant_restricted_admin(&root, HOLDER, scenario.ctx());
    let grant = events::collect_one<AdminGranted>(0);
    let (id, owner) = grant.admin_granted_fields();
    assert_eq!(owner, object::id(&acl).to_address());
    let mut f = Fixture { scenario, root, acl, id };
    f.check_nomination(ROOT, HOLDER);
    f.scenario.next_tx(ROOT);
    f.assert_in_custody();
    f
}

fun held_with_fee_role(): Fixture {
    let mut f = start();
    f.accept(HOLDER);
    f.grant_role<FeeAdmin>(HOLDER);
    f
}

fun assert_in_custody(self: &Fixture) {
    let ids = test_scenario::receivable_object_ids_for_owner_id<RestrictedAdminCap>(
        object::id(&self.acl),
    );
    assert_eq!(ids, vector[self.id]);
    assert!(test_scenario::ids_for_address<RestrictedAdminCap>(ROOT).is_empty());
    assert!(test_scenario::ids_for_address<RestrictedAdminCap>(HOLDER).is_empty());
    assert!(test_scenario::ids_for_address<RestrictedAdminCap>(NEXT).is_empty());
    assert_eq!(self.acl.admin_count(), 1);
}

fun grant_role<Role>(self: &mut Fixture, holder: address) {
    self.acl.grant_restricted_role<Role>(&self.root, self.id, holder);
}

fun grant_role_without_holder<Role>(self: &mut Fixture) {
    self.acl.grant_role<Role>(&self.root, self.id);
}

fun legacy_grant_role<Role>(self: &mut Fixture) {
    self.acl.legacy_grant_role_for_testing<Role>(self.id);
}

fun revoke_role<Role>(self: &mut Fixture) {
    self.acl.revoke_role<Role>(&self.root, self.id);
}

fun revoke(self: &mut Fixture) {
    let admin_cap_id = self.id;
    self.revoke_id(admin_cap_id);
}

fun revoke_id(self: &mut Fixture, admin_cap_id: ID) {
    self.acl.revoke_admin(&self.root, admin_cap_id);
    assert!(!self.acl.is_admin(admin_cap_id));
}

fun grant_admin_with_role<Role>(self: &mut Fixture, recipient: address): ID {
    self.scenario.next_tx(ROOT);
    self.acl.grant_admin(&self.root, recipient, self.scenario.ctx());
    let (admin_cap_id, _) = events::collect_one<AdminGranted>(0).admin_granted_fields();
    self.acl.grant_role<Role>(&self.root, admin_cap_id);
    admin_cap_id
}

fun begin_transfer(self: &mut Fixture, cap: RestrictedAdminCap, recipient: address) {
    self.acl.begin_restricted_admin_transfer(cap, recipient, self.scenario.ctx());
}

fun cancel(self: &mut Fixture, sender: address) {
    self.scenario.next_tx(sender);
    let ticket = test_scenario::receiving_ticket_by_id<RestrictedAdminCap>(self.id);
    self.acl.cancel_restricted_admin_transfer(ticket, self.scenario.ctx());
    let cancelled = events::collect_one<RestrictedAdminTransferCancelled>(0);
    assert_eq!(cancelled.restricted_admin_transfer_cancelled_fields(), self.id);
}

fun accept(self: &mut Fixture, recipient: address) {
    self.scenario.next_tx(recipient);
    let ticket = test_scenario::receiving_ticket_by_id<RestrictedAdminCap>(self.id);
    self.acl.accept_restricted_admin_transfer(ticket, self.scenario.ctx());
}

fun delete_revoked(self: &mut Fixture) {
    let ticket = test_scenario::receiving_ticket_by_id<RestrictedAdminCap>(self.id);
    self.acl.destroy_revoked_restricted_admin_cap(ticket);
}

fun take_cap(self: &mut Fixture, owner: address): RestrictedAdminCap {
    self.scenario.next_tx(owner);
    let cap = self.scenario.take_from_sender<RestrictedAdminCap>();
    assert_eq!(object::id(&cap), self.id);
    assert!(!cap.is_pending_for_testing());
    cap
}

fun check_nomination(self: &Fixture, sender: address, recipient: address) {
    let nomination = events::collect_one<RestrictedAdminNominated>(0);
    let (id, from, to) = nomination.restricted_admin_nominated_fields();
    assert_eq!(id, self.id);
    assert_eq!(from, sender);
    assert_eq!(to, recipient);
}

fun check_transfer(self: &Fixture, recipient: address) {
    let moved = events::collect_one<RestrictedAdminTransferred>(0);
    let (id, to) = moved.restricted_admin_transferred_fields();
    assert_eq!(id, self.id);
    assert_eq!(to, recipient);
    assert_eq!(self.acl.admin_count(), 1);
}

fun check_destroyed(self: &Fixture, was_active: bool) {
    let deleted = events::collect_one<AdminDestroyed>(0);
    let (id, _, active) = deleted.admin_destroyed_fields();
    assert_eq!(id, self.id);
    assert!(!self.acl.is_admin(id));
    assert_eq!(active, was_active);
}

fun end(self: Fixture) {
    let Fixture { scenario, root, acl, id: _ } = self;
    assert_eq!(acl.admin_count(), 0);
    destroy(acl);
    destroy(root);
    scenario.end();
}

// === Imports ===

use blast_admin::{
    blast_acl::{Self, ACL, AdminWitness, RestrictedAdminCap, SuperAdminCap},
    blast_admin_events::{
        Self as events, AdminDestroyed, AdminGranted, RestrictedAdminNominated,
        RestrictedAdminTransferCancelled, RestrictedAdminTransferred,
    },
    errors,
};
use std::unit_test::{assert_eq, destroy};
use sui::test_scenario::{Self, Scenario};
