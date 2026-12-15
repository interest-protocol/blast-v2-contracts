// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Blast SUI's administration roles in the shared Blast ACL.
///
/// Validator actions require a separate proof that the signing cap has no veto.
/// The shared ACL remains the source of role membership across all packages.
/// Upgrades and pausing use the generic `blast_admin::package_admin` roles typed
/// by `BLAST_SUI_PACKAGE`.
#[allow(lint(abort_without_constant))]
module blast_sui::blast_sui_domain;

// === Public Types ===

/// Schedules the blastSUI redemption fee and its delay, and the separate instant fee.
public struct FeeAdmin()

/// Cancels a scheduled change to the vault's delayed values.
public struct CancelAdmin()

/// Corrects wallet metadata for both currencies and the receipt Display.
public struct MetadataAdmin()

/// Admits and removes the validators users may pick.
public struct ValidatorAdmin()

/// Transaction-local proof of validator authority without the Blast SUI veto.
public struct ValidatorWitness() has drop;

// === Public Functions ===

/// Grants validator authority to a cap without the Blast SUI cancellation role.
public fun grant_validator_admin(acl: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    assert_no_cancel_role(acl, admin_cap_id);
    acl.grant_role<ValidatorAdmin>(root, admin_cap_id);
}

/// Grants the Blast SUI veto to a cap without validator authority.
public fun grant_cancel_admin(acl: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    assert!(
        !acl.has_role<ValidatorAdmin>(admin_cap_id),
        blast_sui::errors::conflicting_validator_roles!(),
    );
    acl.grant_role<CancelAdmin>(root, admin_cap_id);
}

/// Check both roles at sign-in because the shared ACL also accepts generic grants.
/// A cap with both roles can still veto pending changes.
public fun sign_in_validator(acl: &ACL, admin_cap: &AdminCap): ValidatorWitness {
    let _ = acl.sign_in<ValidatorAdmin>(admin_cap);
    assert_no_cancel_role(acl, object::id(admin_cap));
    ValidatorWitness()
}

// === Private Functions ===

fun assert_no_cancel_role(acl: &ACL, admin_cap_id: ID) {
    assert!(!acl.has_role<CancelAdmin>(admin_cap_id), blast_sui::errors::conflicting_validator_roles!());
}

// === Test-Only Functions ===

#[test_only]
public(package) fun validator_witness_for_testing(): ValidatorWitness {
    ValidatorWitness()
}

// === Imports ===

use blast_admin::blast_acl::{ACL, AdminCap, SuperAdminCap};
