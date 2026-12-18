// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// The migrators package's publication.
///
/// `init` turns the one-time witness into `blast_admin`'s owned `Publication`, which the publisher
/// wraps with the package's `UpgradeCap` through `blast_admin::package_admin::wrap`; that shares
/// `PackageVersion<BLAST_MIGRATORS>` and `PackageAdmin<BLAST_MIGRATORS>`. Venues define no pause
/// bits, so the version starts unpaused and the package has no unpause. Residual risk: the package has no
/// emergency stop of its own. Migration stops with each product's migration pause bit and
/// collection, settlement and buyback with the vault admin bit. Preparation requires
/// retiring this package's version through
/// a delayed upgrade, whose activation retires every call to the old bytecode. Upgrades are
/// scheduled, authorized and committed through the generic `package_admin` under this package's own
/// `UpgradeAdmin<BLAST_MIGRATORS>` role, then activated here by the new bytecode. The products never import this package: each venue
/// redeems the `Migration` its product's own `migrate` returned earlier in the transaction.
module blast_migrators::blast_migrators;

// === Public Types ===

/// The package's one-time witness (OTW), typing its version, administration, and roles.
public struct BLAST_MIGRATORS() has drop;

/// The package witness `blast_admin` pins at publication, the one type that authorizes this
/// package's own administration calls. Only this module constructs it, to activate an upgrade, and
/// it is never stored or returned.
public struct PackageWitness() has drop;

// === Private Initialization ===

fun init(otw: BLAST_MIGRATORS, ctx: &mut TxContext) {
    package_version::new_publication<_, PackageWitness>(otw, 0, ctx).keep(ctx);
}

// === Public Functions ===

/// Makes this bytecode the live version after its upgrade is committed. It passes its own compiled
/// version, so it aborts, and the previous bytecode keeps serving, unless that is the next one.
public fun activate_upgrade(
    package_admin: &PackageAdmin<BLAST_MIGRATORS>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_MIGRATORS>>,
    package_version: &mut PackageVersion<BLAST_MIGRATORS>,
) {
    package_admin.activate_upgrade(
        upgrade_admin,
        PackageWitness(),
        package_version,
        blast_migrators::constants::version!(),
    );
}

// === Test-Only Functions ===

#[test_only]
/// Runs publication initialization under `test_scenario`.
public fun init_for_testing(ctx: &mut TxContext) {
    init(BLAST_MIGRATORS(), ctx);
}

#[test_only]
/// An unshared current version with no pause bits, for focused tests.
public fun version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_MIGRATORS> {
    let mut version = package_version::new_for_testing<_, PackageWitness>(0, ctx);
    version.set_version_for_testing(blast_migrators::constants::version!());

    version
}

#[test_only]
/// Package administration around a test Publisher and upgrade cap, with the 48-hour delay.
public fun package_admin_for_testing(ctx: &mut TxContext): PackageAdmin<BLAST_MIGRATORS> {
    blast_admin::package_admin::new_for_testing(
        sui::package::test_claim(BLAST_MIGRATORS(), ctx),
        sui::package::test_publish(@blast_migrators.to_id(), ctx),
        ctx,
    )
}

// === Imports ===

use blast_admin::{
    blast_acl::AdminWitness,
    package_admin::{PackageAdmin, UpgradeAdmin},
    package_version::{Self, PackageVersion}
};
