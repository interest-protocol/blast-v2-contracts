// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Blast SUI's publication and its package witness.
///
/// Publication hands the deployer an owned `Publication<BLAST_SUI_PACKAGE>`, which
/// `blast_admin::package_admin::wrap` turns into the shared `PackageAdmin<BLAST_SUI_PACKAGE>` and
/// the shared `PackageVersion<BLAST_SUI_PACKAGE>`, with every deposit paused. Pausing and upgrades
/// go through `blast_admin::package_admin` under the package-scoped roles
/// `PauseAdmin<BLAST_SUI_PACKAGE>`, `UpgradeAdmin<BLAST_SUI_PACKAGE>`, and
/// `CancelAdmin<BLAST_SUI_PACKAGE>`. Making the package immutable needs a wrapper that passes the
/// package witness, and this package ships none.
///
/// The publication pins `PackageWitness`, the one witness the package passes to the generic
/// administration's pause release and upgrade activation. `vault::unpause` releases pause bits once the vault's delays
/// are guarded; it lives beside the state it reads.
module blast_sui::blast_sui_package;

// === Public Types ===

/// The package's one-time witness (OTW), typing its version, publication, and roles.
public struct BLAST_SUI_PACKAGE() has drop;

/// The package witness. Only this package constructs it, through `package_witness`; each caller
/// passes it straight into the release or activation call, and no function stores it or returns it
/// outside this package.
public struct PackageWitness() has drop;

/// Identifies the first native publication. Preserve old markers across upgrades.
public struct Release1()

// === Private Initialization ===

fun init(otw: BLAST_SUI_PACKAGE, ctx: &mut TxContext) {
    package_version::new_publication<_, PackageWitness>(otw, constants::valid_pause_bits!(), ctx)
        .keep(ctx);
}

// === Package Functions ===

/// Returns the native ID of this build. Each upgrade, including a repair, introduces
/// a fresh marker. Sui binds its defining ID when the upgrade is committed.
public(package) fun release_id(): ID {
    std::type_name::defining_id<Release1>().to_id()
}

/// Only vault activation may advance the version and install the new release together.
public(package) fun activate_upgrade(
    package_admin: &PackageAdmin<BLAST_SUI_PACKAGE>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_SUI_PACKAGE>>,
    package_version: &mut PackageVersion<BLAST_SUI_PACKAGE>,
) {
    package_admin.activate_upgrade(
        upgrade_admin,
        package_witness(),
        package_version,
        constants::version!(),
    );
}

/// The package witness, for the package's own pause release and upgrade activation.
public(package) fun package_witness(): PackageWitness {
    PackageWitness()
}

// === Test-Only Functions ===

#[test_only]
/// Runs package initialization under `test_scenario`.
public fun init_for_testing(ctx: &mut TxContext) {
    init(BLAST_SUI_PACKAGE(), ctx);
}

#[test_only]
/// An unshared, unpaused version for tests.
public fun version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_SUI_PACKAGE> {
    package_version::new_for_testing<_, PackageWitness>(constants::valid_pause_bits!(), ctx)
}

#[test_only]
/// Package administration around a test Publisher and upgrade cap, with the 48-hour delay.
public fun package_admin_for_testing(
    ctx: &mut TxContext,
): PackageAdmin<BLAST_SUI_PACKAGE> {
    admin_at_for_testing(@blast_sui.to_id(), ctx)
}

#[test_only]
/// Native upgrade tickets require a nonzero starting ID even in a local test build.
public fun admin_at_for_testing(package_id: ID, ctx: &mut TxContext): PackageAdmin<BLAST_SUI_PACKAGE> {
    package_admin::new_for_testing(
        sui::package::test_claim(BLAST_SUI_PACKAGE(), ctx),
        sui::package::test_publish(package_id, ctx),
        ctx,
    )
}

#[test_only]
public fun narrowed_admin_for_testing(ctx: &mut TxContext): PackageAdmin<BLAST_SUI_PACKAGE> {
    let mut cap = sui::package::test_publish(@blast_sui.to_id(), ctx);
    cap.only_additive_upgrades();
    package_admin::new_for_testing(sui::package::test_claim(BLAST_SUI_PACKAGE(), ctx), cap, ctx)
}

// === Imports ===

#[test_only]
use blast_admin::package_admin;

use blast_admin::{
    blast_acl::AdminWitness,
    package_admin::{PackageAdmin, UpgradeAdmin},
    package_version::{Self, PackageVersion}
};

use blast_sui::constants;
