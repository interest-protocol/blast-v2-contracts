// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// The generic PackageAdmin owns native upgrade custody, the digest timelock and pause roles, and
/// its PackageVersion holds the live version. Committing an upgrade leaves that version alone, so a
/// bad build cannot block exits: only the new bytecode's `activate_upgrade` advances it.
module blast_boosts_aftermath::package_admin;

// === Public Functions ===

/// Makes this bytecode the live version after its upgrade is committed. It passes its own compiled
/// version, so it aborts, and the previous bytecode keeps serving, unless that is the next one.
public fun activate_upgrade(
    package_admin: &PackageAdmin<BLAST_BOOSTS_AFTERMATH>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_BOOSTS_AFTERMATH>>,
    package_version: &mut PackageVersion<BLAST_BOOSTS_AFTERMATH>,
) {
    package_admin.activate_upgrade(
        upgrade_admin,
        marker::package_witness(),
        package_version,
        constants::version!(),
    );
}

public fun unpause(
    admin: &PackageAdmin<BLAST_BOOSTS_AFTERMATH>,
    version: &mut PackageVersion<BLAST_BOOSTS_AFTERMATH>,
    treasury: &Treasury,
    witness: &AdminWitness<UnpauseAdmin<BLAST_BOOSTS_AFTERMATH>>,
) {
    version.assert_current(constants::version!());
    let policy = admin.upgrade_policy();
    assert!(
        policy.is_none() || *policy.borrow() == sui::package::compatible_policy(),
        EIncompatibleUpgradePolicy,
    );
    assert!(treasury.is_guarded(), EUnguardedTreasuryDelay);
    admin.clear_pause_bits(witness, marker::package_witness(), version, marker::deposits!());
}

public fun make_immutable(
    admin: &mut PackageAdmin<BLAST_BOOSTS_AFTERMATH>,
    version: &PackageVersion<BLAST_BOOSTS_AFTERMATH>,
    witness: &AdminWitness<UpgradeAdmin<BLAST_BOOSTS_AFTERMATH>>,
    clock: &Clock,
) {
    version.assert_current(constants::version!());
    assert!(admin.is_upgrade_delay_guarded(), EUnguardedUpgradeDelay);
    admin.make_immutable(witness, marker::package_witness(), version, clock);
}

// === Errors ===

const EUnguardedTreasuryDelay: u64 = 0;

const EIncompatibleUpgradePolicy: u64 = 1;

const EUnguardedUpgradeDelay: u64 = 2;

// === Imports ===

use blast_core::blast_treasury::Treasury;

use blast_admin::{
    blast_acl::AdminWitness,
    package_admin::{PackageAdmin, UnpauseAdmin, UpgradeAdmin},
    package_version::PackageVersion,
};

use blast_boosts_aftermath::{
    blast_boosts_aftermath::{Self as marker, BLAST_BOOSTS_AFTERMATH},
    constants,
};

use sui::clock::Clock;
