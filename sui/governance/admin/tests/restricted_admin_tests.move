// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// A restricted handover replaces the live ID, keeping only the roles still granted at acceptance.
module blast_admin::restricted_admin_tests;

// === Constants ===

const ROOT: address = @0xA11CE;
const NOMINEE: address = @0xB0B;
const OTHER: address = @0xDAD;

// === Test-Only Types ===

public struct FeeAdmin()
public struct RiskAdmin()

public struct Fixture {
    scenario: Scenario,
    acl: ACL,
    root: SuperAdminCap,
    cap: RestrictedAdminCap,
    id: ID,
}

// === Tests ===

#[test]
fun acceptance_moves_current_roles_once_and_retires_the_previous_cap() {
    let mut f = start();
    assert!(f.acl.admin_roles(f.id).is_empty());
    f.grant_role<FeeAdmin>();
    f.nominate(NOMINEE);
    assert!(f.acl.has_nomination_field_for_testing(f.id));
    let scheduled = events::collect_one<RestrictedAdminNominated>(0);
    let (nominated_id, recipient) = scheduled.restricted_admin_nominated_fields();
    assert_eq!(nominated_id, f.id);
    assert_eq!(recipient, NOMINEE);
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&f.cap);

    f.revoke_role<FeeAdmin>();
    f.grant_role<RiskAdmin>();
    f.accept(NOMINEE);
    let moved = events::collect_one<RestrictedAdminTransferred>(0);
    let next = f.take_cap(NOMINEE);
    let next_id = object::id(&next);
    let (previous_id, issued_id) = moved.restricted_admin_transferred_fields();
    assert_eq!(previous_id, f.id);
    assert_eq!(issued_id, next_id);
    assert!(next_id != f.id);
    assert!(!f.acl.is_admin(f.id));
    assert_eq!(f.acl.admin_count(), 1);
    assert!(f.acl.pending_restricted_admin_transfer(f.id).is_none());
    assert!(!f.acl.has_nomination_field_for_testing(f.id));
    assert!(!f.acl.has_role<FeeAdmin>(next_id));
    let _: AdminWitness<RiskAdmin> = f.acl.sign_in_restricted(&next);

    f.scenario.next_tx(ROOT);
    f.revoke(next_id);
    assert!(!f.acl.is_admin(next_id));
    f.scenario.next_tx(NOMINEE);
    f.acl.destroy_restricted_admin_cap(next);
    let deleted = events::collect_one<AdminDestroyed>(0);
    let (deleted_id, roles, active) = deleted.admin_destroyed_fields();
    assert_eq!(deleted_id, next_id);
    assert!(roles.is_empty() && !active);
    f.scenario.next_tx(ROOT);
    f.end();
}

#[test]
fun cancellation_keeps_authority_and_allows_renomination() {
    let mut f = start();
    f.grant_role<FeeAdmin>();
    f.nominate(NOMINEE);
    f.cancel();
    let cancelled = events::collect_one<RestrictedAdminTransferCancelled>(0);
    assert_eq!(cancelled.restricted_admin_transfer_cancelled_fields(), f.id);
    assert!(f.acl.pending_restricted_admin_transfer(f.id).is_none());
    assert!(!f.acl.has_nomination_field_for_testing(f.id));
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&f.cap);
    f.nominate(OTHER);
    assert_eq!(f.acl.pending_restricted_admin_transfer(f.id), option::some(OTHER));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminRecipient, location = blast_admin::blast_acl)]
fun cannot_nominate_zero() {
    let mut f = start();
    f.nominate(@0x0);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminRecipient, location = blast_admin::blast_acl)]
fun cannot_nominate_self() {
    let mut f = start();
    f.nominate(ROOT);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EProposalPending, location = blast_admin::blast_acl)]
fun cannot_overwrite_an_outstanding_nomination() {
    let mut f = start();
    f.nominate(NOMINEE);
    f.nominate(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENoPending, location = blast_admin::blast_acl)]
fun cannot_cancel_without_nomination() {
    let mut f = start();
    f.cancel();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingRestrictedAdminRecipient, location = blast_admin::blast_acl)]
fun wrong_sender_cannot_accept() {
    let mut f = start();
    f.nominate(NOMINEE);
    f.accept(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingRestrictedAdminRecipient, location = blast_admin::blast_acl)]
fun cancelled_nominee_cannot_accept() {
    let mut f = start();
    f.nominate(NOMINEE);
    f.cancel();
    f.accept(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun revocation_invalidates_pending_acceptance_before_sender_check() {
    let mut f = start();
    f.nominate(NOMINEE);
    f.revoke_current();
    assert!(f.acl.pending_restricted_admin_transfer(f.id).is_none());
    assert!(!f.acl.has_nomination_field_for_testing(f.id));
    f.accept(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun acceptance_cannot_replay() {
    let mut f = start();
    f.nominate(NOMINEE);
    f.accept(NOMINEE);
    f.accept(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun retired_cap_cannot_sign_in() {
    let mut f = start();
    f.grant_role<FeeAdmin>();
    f.nominate(NOMINEE);
    f.accept(NOMINEE);
    f.scenario.next_tx(ROOT);
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&f.cap);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EAdminRoleNotGranted, location = blast_admin::blast_acl)]
fun restricted_sign_in_checks_role() {
    let f = start();
    let _: AdminWitness<FeeAdmin> = f.acl.sign_in_restricted(&f.cap);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun revoked_cap_cannot_nominate_even_an_invalid_address() {
    let mut f = start();
    f.revoke_current();
    f.nominate(@0x0);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidAdminCap, location = blast_admin::blast_acl)]
fun revoked_cap_cannot_cancel_its_previous_nomination() {
    let mut f = start();
    f.nominate(NOMINEE);
    f.revoke_current();
    f.cancel();
    f.end();
}

// === Test Helpers ===

fun start(): Fixture {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, mut acl) = blast_acl::new_for_testing(scenario.ctx());
    acl.grant_restricted_admin(&root, scenario.ctx());
    let grant = events::collect_one<AdminGranted>(0);
    scenario.next_tx(ROOT);
    let cap = scenario.take_from_sender<RestrictedAdminCap>();
    let id = object::id(&cap);
    let (granted_id, owner) = grant.admin_granted_fields();
    assert_eq!(granted_id, id);
    assert_eq!(owner, ROOT);
    Fixture { scenario, root, acl, cap, id }
}

fun grant_role<Role>(self: &mut Fixture) {
    self.acl.grant_role<Role>(&self.root, self.id);
}

fun revoke_role<Role>(self: &mut Fixture) {
    self.acl.revoke_role<Role>(&self.root, self.id);
}

fun revoke(self: &mut Fixture, id: ID) {
    self.acl.revoke_admin(&self.root, id);
}

fun revoke_current(self: &mut Fixture) {
    let id = self.id;
    self.revoke(id);
}

fun cancel(self: &mut Fixture) {
    self.acl.cancel_restricted_admin_transfer(&self.cap);
}

fun nominate(self: &mut Fixture, recipient: address) {
    self.acl.begin_restricted_admin_transfer(&self.cap, recipient, self.scenario.ctx());
}

fun accept(self: &mut Fixture, recipient: address) {
    self.scenario.next_tx(recipient);
    self.acl.accept_restricted_admin_transfer(self.id, self.scenario.ctx());
}

fun take_cap(self: &mut Fixture, owner: address): RestrictedAdminCap {
    self.scenario.next_tx(owner);
    self.scenario.take_from_sender<RestrictedAdminCap>()
}

fun end(self: Fixture) {
    let Fixture { scenario, root, mut acl, cap, id } = self;
    acl.destroy_restricted_admin_cap(cap);
    assert!(!acl.is_admin(id));
    assert!(acl.pending_restricted_admin_transfer(id).is_none());
    assert!(!acl.has_nomination_field_for_testing(id));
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
