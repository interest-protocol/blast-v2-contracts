// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_boosts_aftermath::package_admin_tests;

// === Tests ===

#[test]
fun wrap_pauses_deposits_and_seals_the_cap_under_notice() {
    let mut scenario = wrapped();
    let mut admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    assert!(admin.has_upgrade_cap());
    assert!(version.is_paused(marker::deposits!()));
    let treasury = blast_core::blast_treasury::new_for_testing(@0xB, scenario.ctx());
    package_admin::unpause(&admin, &mut version, &treasury, &blast_acl::witness_for_testing());
    std::unit_test::destroy(treasury);
    version.assert_not_paused(marker::deposits!());
    shared_admin::pause(&mut version, &blast_acl::witness_for_testing(), marker::deposits!());
    assert!(version.is_paused(marker::deposits!()));
    let mut clock = clock::create_for_testing(scenario.ctx());
    let witness = blast_acl::witness_for_testing();
    admin.schedule_make_immutable(&witness, &clock);
    assert!(admin.has_upgrade_cap());
    clock.set_for_testing(172_800_000);
    package_admin::make_immutable(&mut admin, &version, &witness, &clock);
    assert!(!admin.has_upgrade_cap());
    clock.destroy_for_testing();
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = package_admin::EUnguardedTreasuryDelay, location = blast_boosts_aftermath::package_admin)]
fun a_pending_zero_treasury_delay_prevents_releasing_deposits() {
    let mut scenario = wrapped();
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    let mut treasury = blast_core::blast_treasury::new_for_testing(@0xB, scenario.ctx());
    let clock = clock::create_for_testing(scenario.ctx());
    treasury.accept_destination_for_testing(@0xC);
    treasury.schedule_destination(&blast_acl::witness_for_testing(), @0xC, 0, &clock);
    package_admin::unpause(&admin, &mut version, &treasury, &blast_acl::witness_for_testing());
    clock.destroy_for_testing();
    std::unit_test::destroy(treasury);
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = package_admin::EIncompatibleUpgradePolicy, location = blast_boosts_aftermath::package_admin)]
fun narrowed_policy_prevents_deposit_release() {
    let mut scenario = wrap_with_policy(true);
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    let treasury = blast_core::blast_treasury::new_for_testing(@0xB, scenario.ctx());
    package_admin::unpause(&admin, &mut version, &treasury, &blast_acl::witness_for_testing());
    std::unit_test::destroy(treasury);
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = package_admin::EUnguardedUpgradeDelay, location = blast_boosts_aftermath::package_admin)]
fun zero_upgrade_delay_prevents_irreversible_cap_destruction() {
    let mut scenario = wrapped();
    let mut admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    let mut clock = clock::create_for_testing(scenario.ctx());
    let witness = blast_acl::witness_for_testing();
    admin.schedule_upgrade_delay(&witness, 0, &clock);
    clock.set_for_testing(172_800_000);
    admin.apply_upgrade_delay(&clock);
    admin.schedule_make_immutable(&witness, &clock);
    package_admin::make_immutable(&mut admin, &version, &witness, &clock);
    clock.destroy_for_testing();
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
fun activation_moves_the_version_to_the_one_this_bytecode_compiles() {
    let scenario = wrapped();
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    version.set_version_for_testing(constants::version!() - 1);
    package_admin::activate_upgrade(&admin, &blast_acl::witness_for_testing(), &mut version);
    assert!(version.version() == constants::version!());
    version.assert_current(constants::version!());
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotNextVersion, location = blast_admin::package_version)]
fun a_build_that_kept_the_live_version_cannot_activate() {
    let scenario = wrapped();
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    version.set_version_for_testing(constants::version!());
    package_admin::activate_upgrade(&admin, &blast_acl::witness_for_testing(), &mut version);
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotNextVersion, location = blast_admin::package_version)]
fun a_build_that_skipped_a_version_cannot_activate() {
    let scenario = wrapped();
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    version.set_version_for_testing(constants::version!() + 1);
    package_admin::activate_upgrade(&admin, &blast_acl::witness_for_testing(), &mut version);
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotNextVersion, location = blast_admin::package_version)]
fun activation_cannot_be_replayed() {
    let scenario = wrapped();
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    version.set_version_for_testing(constants::version!() - 1);
    package_admin::activate_upgrade(&admin, &blast_acl::witness_for_testing(), &mut version);
    package_admin::activate_upgrade(&admin, &blast_acl::witness_for_testing(), &mut version);
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun superseded_bytecode_cannot_release_deposits() {
    let mut scenario = wrapped();
    let admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    version.set_version_for_testing(constants::version!() + 1);
    let treasury = blast_core::blast_treasury::new_for_testing(@0xB, scenario.ctx());
    package_admin::unpause(&admin, &mut version, &treasury, &blast_acl::witness_for_testing());
    std::unit_test::destroy(treasury);
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun superseded_bytecode_cannot_end_upgrades() {
    let mut scenario = wrapped();
    let mut admin = scenario.take_shared<PackageAdmin<BLAST_BOOSTS_AFTERMATH>>();
    let mut version = scenario.take_shared<PackageVersion<BLAST_BOOSTS_AFTERMATH>>();
    version.set_version_for_testing(constants::version!() + 1);
    let mut clock = clock::create_for_testing(scenario.ctx());
    let witness = blast_acl::witness_for_testing();
    admin.schedule_make_immutable(&witness, &clock);
    clock.set_for_testing(172_800_000);
    package_admin::make_immutable(&mut admin, &version, &witness, &clock);
    clock.destroy_for_testing();
    test_scenario::return_shared(version);
    test_scenario::return_shared(admin);
    scenario.end();
}

// === Test Helpers ===

fun wrapped(): test_scenario::Scenario { wrap_with_policy(false) }

fun wrap_with_policy(narrow: bool): test_scenario::Scenario {
    let mut scenario = test_scenario::begin(@0xA);
    marker::init_for_testing(scenario.ctx());
    scenario.next_tx(@0xA);
    let proof = scenario.take_from_sender<Publication<BLAST_BOOSTS_AFTERMATH>>();
    let mut cap = package::test_publish(@blast_boosts_aftermath.to_id(), scenario.ctx());
    if (narrow) cap.only_additive_upgrades();
    shared_admin::wrap(proof, cap, scenario.ctx());
    scenario.next_tx(@0xA);
    scenario
}

// === Imports ===

use blast_admin::{blast_acl, package_admin::{Self as shared_admin, PackageAdmin}, package_version::{PackageVersion, Publication}};
use blast_boosts_aftermath::{blast_boosts_aftermath::{Self as marker, BLAST_BOOSTS_AFTERMATH}, constants, package_admin};
use sui::{clock, package, test_scenario};
