// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the abort location.
#[allow(lint(abort_without_constant))]
/// The orders package's publication, its package witness and its keeper role.
///
/// Publication hands the deployer an owned `Publication<BLAST_ORDERS>`, which
/// `blast_admin::package_admin::wrap` turns into the shared `PackageAdmin<BLAST_ORDERS>` and
/// `PackageVersion<BLAST_ORDERS>`, fully paused. Pausing and upgrades go through
/// `blast_admin::package_admin` under the package-scoped roles; `unpause` releases pause bits once
/// the core treasury's delay is guarded, and `activate_upgrade` makes a committed upgrade live.
module blast_orders::blast_orders;

// === Public Types ===

/// The package's one-time witness (OTW), typing its version, publication, and roles.
public struct BLAST_ORDERS() has drop;

/// The package witness. Only this package constructs it and passes it straight into the generic
/// administration's pause release.
public struct PackageWitness() has drop;

/// May take and settle fills of any order, never below the order's floor. An `AdminCap` holding
/// this role in the shared Blast ACL signs in to `AdminWitness<OrderKeeper>`.
public struct OrderKeeper()

// === Private Initialization ===

fun init(otw: BLAST_ORDERS, ctx: &mut TxContext) {
    package_version::new_publication<_, PackageWitness>(otw, constants::valid_pause_bits!(), ctx)
        .keep(ctx);
}

// === Public Functions ===

/// Clears the requested pause bits once the core treasury's delay is guarded, so fees can never
/// be redirected without notice while orders run; the generic administration then checks the
/// upgrade delay and the pinned witness.
public fun unpause(
    package_version: &mut PackageVersion<BLAST_ORDERS>,
    unpause_admin: &AdminWitness<UnpauseAdmin<BLAST_ORDERS>>,
    package_admin: &PackageAdmin<BLAST_ORDERS>,
    treasury: &Treasury,
    bits: u8,
) {
    package_version.assert_current(constants::version!());
    assert!(treasury.is_guarded(), blast_orders::errors::unguarded_delay!());

    package_admin.clear_pause_bits(unpause_admin, PackageWitness(), package_version, bits);
}

/// Makes this bytecode the live version after its upgrade is committed. It passes its own compiled
/// version, so it aborts, and the previous bytecode keeps serving, unless that is the next one.
public fun activate_upgrade(
    package_admin: &PackageAdmin<BLAST_ORDERS>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_ORDERS>>,
    package_version: &mut PackageVersion<BLAST_ORDERS>,
) {
    package_admin.activate_upgrade(
        upgrade_admin,
        PackageWitness(),
        package_version,
        constants::version!(),
    );
}

// === Test-Only Functions ===

#[test_only]
/// Runs package initialization under `test_scenario`.
public fun init_for_testing(ctx: &mut TxContext) {
    init(BLAST_ORDERS(), ctx);
}

#[test_only]
/// An unshared, unpaused version for tests.
public fun version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_ORDERS> {
    let mut version =
        package_version::new_for_testing<_, PackageWitness>(constants::valid_pause_bits!(), ctx);
    version.set_version_for_testing(constants::version!());

    version
}

#[test_only]
/// Package administration around a test Publisher and upgrade cap.
public fun package_admin_for_testing(ctx: &mut TxContext): PackageAdmin<BLAST_ORDERS> {
    package_admin::new_for_testing(
        sui::package::test_claim(BLAST_ORDERS(), ctx),
        sui::package::test_publish(@blast_orders.to_id(), ctx),
        ctx,
    )
}

// === Imports ===

use blast_admin::{
    blast_acl::AdminWitness,
    package_admin::{Self, PackageAdmin, UnpauseAdmin, UpgradeAdmin},
    package_version::{Self, PackageVersion},
};

use blast_core::blast_treasury::Treasury;

use blast_orders::constants;
