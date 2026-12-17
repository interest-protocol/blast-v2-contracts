// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// The launchpad's publication and its package witness.
///
/// Publication hands the deployer an owned `Publication<BLAST_FUN>`, which
/// `blast_admin::package_admin::wrap` turns into the shared `PackageAdmin<BLAST_FUN>` and the
/// shared `PackageVersion<BLAST_FUN>`, fully paused. Pausing, upgrades, and immutability go through
/// `blast_admin::package_admin` under the package-scoped roles `PauseAdmin<BLAST_FUN>`,
/// `UpgradeAdmin<BLAST_FUN>`, and `CancelAdmin<BLAST_FUN>`.
///
/// The publication pins `PackageWitness`, the one witness the package passes wherever a sealed
/// call must name the launchpad: the launch fee ledger, migration hand-off, vault terms and owner
/// proofs, and the generic administration's pause release. `launch_config::unpause` releases pause
/// bits once every launchpad delay is guarded; it lives beside the configurations it reads, which
/// name `BLAST_FUN`, so this module cannot import them.
module blast_fun::blast_fun;

// === Public Types ===

/// The package's one-time witness (OTW), typing its version, publication, and roles.
public struct BLAST_FUN() has drop;

/// The launchpad's package witness. Only this package constructs it, through `package_witness`;
/// every caller passes it straight into the sealing or release call, and no function stores it or
/// returns it outside this package.
public struct PackageWitness() has drop;

// === Private Initialization ===

fun init(otw: BLAST_FUN, ctx: &mut TxContext) {
    package_version::new_publication<_, PackageWitness>(otw, constants::valid_pause_bits!(), ctx)
        .keep(ctx);
}

// === Public Functions ===

/// Makes this bytecode the live version after its upgrade is committed. It passes its own compiled
/// version, so it aborts, and the previous bytecode keeps serving, unless that is the next one.
public fun activate_upgrade(
    package_admin: &PackageAdmin<BLAST_FUN>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_FUN>>,
    package_version: &mut PackageVersion<BLAST_FUN>,
) {
    package_admin.activate_upgrade(
        upgrade_admin,
        package_witness(),
        package_version,
        constants::version!(),
    );
}

/// Ends the launchpad's upgrades once its scheduled immutability action is ready. It runs only on
/// the live version; the generic administration then checks the package witness, consumes the action
/// and destroys the upgrade capability.
public fun make_immutable(
    package_admin: &mut PackageAdmin<BLAST_FUN>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_FUN>>,
    package_version: &PackageVersion<BLAST_FUN>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    package_admin.make_immutable(upgrade_admin, package_witness(), package_version, clock);
}

// === Package Functions ===

/// The package witness, for the launchpad's own sealing and release calls.
public(package) fun package_witness(): PackageWitness {
    PackageWitness()
}

// === Test-Only Functions ===

#[test_only]
/// Runs package initialization under `test_scenario`.
public fun init_for_testing(ctx: &mut TxContext) {
    init(BLAST_FUN(), ctx);
}

#[test_only]
/// An unshared, unpaused version for tests.
public fun version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_FUN> {
    let mut version =
        package_version::new_for_testing<_, PackageWitness>(constants::valid_pause_bits!(), ctx);
    version.set_version_for_testing(constants::version!());

    version
}

#[test_only]
/// Package administration around a test Publisher and upgrade cap, with the 48-hour delay.
public fun package_admin_for_testing(
    ctx: &mut TxContext,
): PackageAdmin<BLAST_FUN> {
    package_admin::new_for_testing(
        sui::package::test_claim(BLAST_FUN(), ctx),
        sui::package::test_publish(@blast_fun.to_id(), ctx),
        ctx,
    )
}

#[test_only]
/// Clears `bits` through the generic administration without the configuration delay checks.
public fun clear_pause_bits_for_testing(
    package_version: &mut PackageVersion<BLAST_FUN>,
    bits: u8,
    ctx: &mut TxContext,
) {
    let package_admin = package_admin_for_testing(ctx);
    let unpause_admin = blast_admin::blast_acl::witness_for_testing<UnpauseAdmin<BLAST_FUN>>();
    package_admin.clear_pause_bits(&unpause_admin, PackageWitness(), package_version, bits);
    std::unit_test::destroy(package_admin);
}

// === Imports ===

#[test_only]
use blast_admin::package_admin::{Self, UnpauseAdmin};

use blast_admin::{
    blast_acl::AdminWitness,
    package_admin::{PackageAdmin, UpgradeAdmin},
    package_version::{Self, PackageVersion}
};

use blast_fun::constants;

use sui::clock::Clock;
