// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::blast_sui_domain_tests;

// === Tests ===

#[test]
fun separate_caps_can_administer_and_veto() {
    let (root, mut acl, validator, cancel) = setup();
    let validator_id = object::id(&validator);
    // The upgrade veto belongs to a different role domain.
    acl.grant_role<package_admin::CancelAdmin<BLAST_SUI_PACKAGE>>(&root, validator_id);
    domain::grant_validator_admin(&mut acl, &root, validator_id);
    domain::grant_cancel_admin(&mut acl, &root, object::id(&cancel));
    let _ = domain::sign_in_validator(&acl, &validator);
    let _ = acl.sign_in<CancelAdmin>(&cancel);
    assert!(!acl.has_role<CancelAdmin>(validator_id));
    assert!(!acl.has_role<ValidatorAdmin>(object::id(&cancel)));
    destroy(root);
    destroy(acl);
    destroy(validator);
    destroy(cancel);
}

#[test]
#[expected_failure(abort_code = errors::EConflictingValidatorRoles, location = blast_sui::blast_sui_domain)]
fun validator_cap_cannot_receive_veto() {
    let (root, mut acl, cap, _other) = setup();
    domain::grant_validator_admin(&mut acl, &root, object::id(&cap));
    domain::grant_cancel_admin(&mut acl, &root, object::id(&cap));
    abort
}

#[test]
#[expected_failure(abort_code = errors::EConflictingValidatorRoles, location = blast_sui::blast_sui_domain)]
fun veto_cap_cannot_receive_validator_role() {
    let (root, mut acl, cap, _other) = setup();
    domain::grant_cancel_admin(&mut acl, &root, object::id(&cap));
    domain::grant_validator_admin(&mut acl, &root, object::id(&cap));
    abort
}

#[test]
#[expected_failure(abort_code = errors::EConflictingValidatorRoles, location = blast_sui::blast_sui_domain)]
fun overlapping_generic_grants_do_not_authorize_validator_actions() {
    let (root, mut acl, cap, _other) = setup();
    acl.grant_role<ValidatorAdmin>(&root, object::id(&cap));
    acl.grant_role<CancelAdmin>(&root, object::id(&cap));
    let _ = domain::sign_in_validator(&acl, &cap);
    abort
}

#[test]
fun veto_remains_available_and_revocation_restores_validator_access() {
    let (root, mut acl, cap, other) = setup();
    let id = object::id(&cap);
    acl.grant_role<CancelAdmin>(&root, id);
    acl.grant_role<ValidatorAdmin>(&root, id);
    let _ = acl.sign_in<CancelAdmin>(&cap);
    acl.revoke_role<CancelAdmin>(&root, id);
    domain::grant_cancel_admin(&mut acl, &root, object::id(&other));
    let _ = domain::sign_in_validator(&acl, &cap);
    let _ = acl.sign_in<CancelAdmin>(&other);
    destroy(root);
    destroy(acl);
    destroy(cap);
    destroy(other);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EAdminRoleNotGranted, location = blast_admin::blast_acl)]
fun validator_sign_in_requires_live_membership() {
    let (root, mut acl, cap, _other) = setup();
    domain::grant_validator_admin(&mut acl, &root, object::id(&cap));
    acl.revoke_role<ValidatorAdmin>(&root, object::id(&cap));
    let _ = domain::sign_in_validator(&acl, &cap);
    abort
}

// === Test Helpers ===

fun setup(): (SuperAdminCap, ACL, AdminCap, AdminCap) {
    let mut scenario = test_scenario::begin(@0xA);
    let (root, mut acl) = blast_acl::new_for_testing(scenario.ctx());
    acl.grant_admin(&root, @0xB, scenario.ctx());
    acl.grant_admin(&root, @0xC, scenario.ctx());
    scenario.next_tx(@0xB);
    let validator = scenario.take_from_sender<AdminCap>();
    scenario.next_tx(@0xC);
    let cancel = scenario.take_from_sender<AdminCap>();
    scenario.end();
    (root, acl, validator, cancel)
}

// === Imports ===

use blast_admin::{blast_acl::{Self, ACL, AdminCap, SuperAdminCap}, package_admin};
use blast_sui::{
    blast_sui_domain::{Self as domain, CancelAdmin, ValidatorAdmin},
    blast_sui_package::BLAST_SUI_PACKAGE,
    errors,
};
use std::unit_test::destroy;
use sui::test_scenario;
