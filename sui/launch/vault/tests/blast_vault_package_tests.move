// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_vault::blast_vault_package_tests;

// === Constants ===

const ADMISSION_DELAY_MS: u64 = 48 * 60 * 60 * 1_000;

// === Test-Only Types ===

/// A venue that applies for admission during a test.
public struct NewVenue() has drop;

/// A second product's package witness.
public struct OtherProduct() has drop;

/// One of many distinct witnesses, told apart by its type arguments.
public struct Filler<phantom Group, phantom Member>() has drop;

// === Tests ===

// Launch

#[test]
/// Publication leaves the package fully paused with a zero admission delay: Blast lists its
/// product and venue witnesses at once, raises the delay, and only then unpauses.
fun products_and_venues_are_listed_at_launch_while_the_package_is_paused() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::valid_pause_bits!());

    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<NewVenue>(f.version(), f.clock());
    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());
    registry.schedule_witness_delay(&venue_admin(), f.version(), ADMISSION_DELAY_MS, f.clock());
    registry.apply_witness_delay(f.version(), f.clock());
    registry.schedule_terms_witness_delay(&venue_admin(), f.version(), ADMISSION_DELAY_MS, f.clock());
    registry.apply_terms_witness_delay(f.version(), f.clock());
    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::valid_pause_bits!(),
    );

    assert_eq!(f.version().paused_for_testing(), 0);
    let terms = f.terms_for(owner_split(), 0, 0, false, false);
    let vault = vault::new<VAULT_FIXTURE, QUOTE, _>(
        &mut registry,
        &NewVenue(),
        f.version(),
        terms,
        vault_fixture::pool_id(),
        scenario.ctx(),
    );
    destroy(vault);
    destroy(treasury);
    destroy(package_admin);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
fun unpause_waits_for_a_nonzero_admission_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
fun unpause_waits_while_a_zero_admission_delay_is_pending() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    registry.schedule_witness_delay(&venue_admin(), f.version(), 0, f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
/// An admission still pending when the delay is raised keeps the set unguarded until it is
/// applied or cancelled.
fun unpause_waits_while_an_admission_is_pending() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
/// The core treasury's delay is part of the vault's release gate: a pending change to zero keeps
/// the package paused until it is cancelled.
fun unpause_waits_while_a_zero_treasury_delay_is_pending() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = guarded_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let mut treasury = guarded_treasury(scenario.ctx());
    let treasury_admin: AdminWitness<TreasuryAdmin> = blast_acl::witness_for_testing();
    treasury.schedule_destination(&treasury_admin, vault_fixture::treasury_address(), 0, f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
/// Stale vault bytecode cannot release pause bits, whatever its own gate checked.
fun unpause_rejects_a_stale_version() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = guarded_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());
    f.version_mut().set_version_for_testing(constants::version!() + 1);

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
fun venues_are_admitted_while_paused_after_launch() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);
    registry.apply_witness<NewVenue>(f.version(), f.clock());

    destroy(registry);
    f.end();
    scenario.end();
}

// Venue admission after launch

#[test]
fun an_admitted_venue_creates_vaults_after_its_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);

    registry.apply_witness<NewVenue>(f.version(), f.clock());

    let terms = f.terms_for(owner_split(), 0, 0, false, false);
    let vault = vault::new<VAULT_FIXTURE, QUOTE, _>(
        &mut registry,
        &NewVenue(),
        f.version(),
        terms,
        vault_fixture::pool_id(),
        scenario.ctx(),
    );
    destroy(vault);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed_set)]
fun a_venue_cannot_be_admitted_before_its_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS - 1);

    registry.apply_witness<NewVenue>(f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::ETooManyWitnesses,
    location = blast_vault::blast_vault_package,
)]
fun a_full_venue_list_rejects_another_venue() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    fill_venues(&mut registry, &f);
    registry.apply_witness<Filler<u8, u8>>(f.version(), f.clock());

    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::ETooManyWitnesses,
    location = blast_vault::blast_vault_package,
)]
fun a_full_terms_witness_list_rejects_another_product() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    fill_terms_witnesses(&mut registry, &f);
    registry.apply_terms_witness<Filler<u8, u8>>(f.version(), f.clock());

    registry.schedule_terms_witness<OtherProduct>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EUnchanged, location = blast_admin::delayed_set)]
/// A venue already admitted is reported as a duplicate, not as one too many.
fun a_full_venue_list_reports_an_admitted_venue_as_unchanged() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    fill_venues(&mut registry, &f);
    registry.apply_witness<Filler<u8, u8>>(f.version(), f.clock());

    registry.schedule_witness<Filler<u8, u8>>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
/// Rescheduling keeps a full list full; applying, cancelling and removing still work, and the last
/// two each free one place.
fun a_full_venue_list_still_reschedules_applies_cancels_and_removes() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    fill_venues(&mut registry, &f);

    registry.schedule_witness<Filler<u8, u8>>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<Filler<u8, u8>>(f.version(), f.clock());
    registry.cancel_witness<Filler<u8, u16>>(&cancel_admin(), f.version());
    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    registry.remove_witness<Filler<u8, u8>>(&venue_admin(), f.version());
    registry.schedule_witness<OtherProduct>(&venue_admin(), f.version(), f.clock());

    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
fun a_full_terms_witness_list_still_reschedules_applies_cancels_and_removes() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    fill_terms_witnesses(&mut registry, &f);

    registry.schedule_terms_witness<Filler<u8, u8>>(&venue_admin(), f.version(), f.clock());
    registry.apply_terms_witness<Filler<u8, u8>>(f.version(), f.clock());
    registry.cancel_terms_witness<Filler<u8, u16>>(&cancel_admin(), f.version());
    registry.schedule_terms_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    registry.remove_terms_witness<Filler<u8, u8>>(&venue_admin(), f.version());
    registry.schedule_terms_witness<OtherProduct>(&venue_admin(), f.version(), f.clock());

    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
fun a_cancelled_admission_cannot_apply() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    registry.cancel_witness<NewVenue>(&cancel_admin(), f.version());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);

    registry.apply_witness<NewVenue>(f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedVenue,
    location = blast_vault::blast_vault_package,
)]
fun a_removed_venue_cannot_create_vaults() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::registry_for_testing<NewVenue, SaleWitness>(scenario.ctx());
    registry.remove_witness<NewVenue>(&venue_admin(), f.version());

    let terms = f.terms_for(owner_split(), 0, 0, false, false);
    destroy(
        vault::new<VAULT_FIXTURE, QUOTE, _>(
            &mut registry,
            &NewVenue(),
            f.version(),
            terms,
            vault_fixture::pool_id(),
            scenario.ctx(),
        ),
    );

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EInvalidWitness,
    location = blast_vault::blast_vault_package,
)]
fun a_primitive_type_cannot_be_admitted() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());

    registry.schedule_witness<u64>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EInvalidWitness,
    location = blast_vault::blast_vault_package,
)]
fun a_move_standard_library_type_cannot_be_admitted() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());

    registry.schedule_witness<String>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EInvalidWitness,
    location = blast_vault::blast_vault_package,
)]
fun a_sui_framework_type_cannot_be_admitted() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());

    registry.schedule_witness<ID>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
fun the_admin_pause_never_stops_cancellation_or_removal() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::registry_for_testing<TestVenue, SaleWitness>(scenario.ctx());
    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.cancel_witness<NewVenue>(&cancel_admin(), f.version());
    registry.remove_witness<TestVenue>(&venue_admin(), f.version());

    destroy(registry);
    f.end();
    scenario.end();
}

// Unpause and delay changes

#[test]
fun unpause_clears_the_bits_while_every_delay_is_guarded() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = guarded_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    assert_eq!(f.version().paused_for_testing(), 0);
    destroy(treasury);
    destroy(package_admin);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
fun the_immutable_vault_can_unpause_with_a_zero_upgrade_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = guarded_registry(&f, scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    let package_admin = immutable_vault_with_zero_upgrade_delay(&mut f, scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    assert_eq!(f.version().paused_for_testing(), 0);
    destroy(treasury);
    destroy(package_admin);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
fun the_immutable_vault_still_checks_the_treasury_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = guarded_registry(&f, scenario.ctx());
    let mut treasury = guarded_treasury(scenario.ctx());
    let package_admin = immutable_vault_with_zero_upgrade_delay(&mut f, scenario.ctx());
    let treasury_admin: AdminWitness<TreasuryAdmin> = blast_acl::witness_for_testing();
    treasury.schedule_destination(&treasury_admin, vault_fixture::treasury_address(), 0, f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
fun an_admission_delay_change_applies_after_the_current_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    registry.schedule_witness_delay(&venue_admin(), f.version(), 1, f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);
    registry.apply_witness_delay(f.version(), f.clock());

    registry.schedule_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(1);
    registry.apply_witness<NewVenue>(f.version(), f.clock());

    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
fun a_cancelled_admission_delay_change_cannot_apply() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    registry.schedule_witness_delay(&venue_admin(), f.version(), 1, f.clock());
    registry.cancel_witness_delay(&cancel_admin(), f.version());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);

    registry.apply_witness_delay(f.version(), f.clock());

    abort
}

#[test]
/// The new bytecode takes over from the version before its own.
fun the_vault_activates_its_own_next_version() {
    let ctx = &mut tx_context::dummy();
    let mut version = blast_vault_package::version_for_testing(ctx);
    let package_admin = new_package_admin(ctx);
    version.set_version_for_testing(constants::version!() - 1);

    blast_vault_package::activate_upgrade(&package_admin, &upgrade_admin(), &mut version);

    version.assert_current(constants::version!());
    destroy(version);
    destroy(package_admin);
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionNotHigher,
    location = blast_admin::package_version,
)]
/// Bytecode that kept the live version cannot take over.
fun the_vault_cannot_activate_the_live_version() {
    let ctx = &mut tx_context::dummy();
    let mut version = blast_vault_package::version_for_testing(ctx);
    let package_admin = new_package_admin(ctx);

    blast_vault_package::activate_upgrade(&package_admin, &upgrade_admin(), &mut version);

    abort
}

#[test]
/// After its delay, the vault's own make_immutable on the live version destroys the cap.
fun the_vault_makes_itself_immutable_after_the_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut package_admin = new_package_admin(scenario.ctx());
    package_admin.schedule_make_immutable(&upgrade_admin(), f.clock());
    f.clock_mut().increment_for_testing(package_admin.upgrade_delay_ms());

    blast_vault_package::make_immutable(&mut package_admin, &upgrade_admin(), f.version(), f.clock());

    assert!(!package_admin.has_upgrade_cap());
    assert!(package_admin.upgrade_cap_id().is_none());
    destroy(package_admin);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
/// Stale vault bytecode cannot end the package's upgrades.
fun make_immutable_rejects_a_stale_version() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut package_admin = new_package_admin(scenario.ctx());
    package_admin.schedule_make_immutable(&upgrade_admin(), f.clock());
    f.clock_mut().increment_for_testing(package_admin.upgrade_delay_ms());
    f.version_mut().set_version_for_testing(constants::version!() + 1);

    blast_vault_package::make_immutable(&mut package_admin, &upgrade_admin(), f.version(), f.clock());

    abort
}

// Venues and terms witnesses are independent lists

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedPackageWitness,
    location = blast_vault::blast_vault_package,
)]
fun an_admitted_venue_cannot_seal_a_vaults_terms() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::registry_for_testing<TestVenue, OtherProduct>(scenario.ctx());
    registry.schedule_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<SaleWitness>(f.version(), f.clock());
    let terms = f.terms_for(owner_split(), 0, 0, false, false);

    destroy(
        vault::new<VAULT_FIXTURE, QUOTE, _>(
            &mut registry,
            &vault_fixture::venue(),
            f.version(),
            terms,
            vault_fixture::pool_id(),
            scenario.ctx(),
        ),
    );

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedVenue,
    location = blast_vault::blast_vault_package,
)]
fun an_admitted_terms_witness_cannot_act_as_a_venue() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::registry_for_testing<TestVenue, SaleWitness>(scenario.ctx());
    registry.schedule_terms_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    registry.apply_terms_witness<NewVenue>(f.version(), f.clock());
    let terms = f.terms_for(owner_split(), 0, 0, false, false);

    destroy(
        vault::new<VAULT_FIXTURE, QUOTE, _>(
            &mut registry,
            &NewVenue(),
            f.version(),
            terms,
            vault_fixture::pool_id(),
            scenario.ctx(),
        ),
    );

    abort
}

#[test]
/// The live registry of the first release: the venue list answers both checks.
fun the_venue_list_answers_the_terms_check_while_no_terms_witness_list_exists() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let registry = single_list_registry(&f, scenario.ctx());

    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());
    registry.assert_terms_witness(type_name::with_original_ids<OtherProduct>());
    registry.assert_terms_witness(type_name::with_original_ids<TestVenue>());
    registry.assert_venue<TestVenue>();

    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
/// The live registry of the first release still creates a vault after the upgrade: the product that
/// sealed the terms is only on the venue list, and no terms-witness list exists.
fun a_single_list_registry_creates_a_vault_for_a_product_on_the_venue_list() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    let terms = f.terms_for(owner_split(), 0, 0, false, false);

    let vault = vault::new<VAULT_FIXTURE, QUOTE, _>(
        &mut registry,
        &vault_fixture::venue(),
        f.version(),
        terms,
        vault_fixture::pool_id(),
        scenario.ctx(),
    );

    destroy(vault);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedPackageWitness,
    location = blast_vault::blast_vault_package,
)]
fun the_venue_list_refuses_a_witness_it_does_not_hold_while_it_answers_the_terms_check() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let registry = single_list_registry(&f, scenario.ctx());

    registry.assert_terms_witness(type_name::with_original_ids<NewVenue>());

    abort
}

#[test]
/// Neither a pending, a ready, nor an applied admission changes which list answers.
fun an_admitted_terms_witness_leaves_the_terms_check_with_the_venue_list() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());

    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);
    registry.assert_terms_witness(type_name::with_original_ids<OtherProduct>());
    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());

    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());
    registry.assert_terms_witness(type_name::with_original_ids<OtherProduct>());
    registry.assert_terms_witness(type_name::with_original_ids<TestVenue>());
    assert_eq!(event::events_by_type<TermsCheckChanged>().length(), 0);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
/// The first admission call creates the list with the venue list's applied delay, never a pending
/// one, and the admission then applies once that delay has passed.
fun the_terms_witness_list_is_created_with_the_venue_lists_applied_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    registry.schedule_witness_delay(&venue_admin(), f.version(), 1, f.clock());

    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());

    let created = event::events_by_type<SetCreated<TermsWitnessesKey, TypeName>>();
    let (parent, _, delay_ms) = created[created.length() - 1].set_created_fields();
    assert_eq!(parent, object::id(&registry));
    assert_eq!(delay_ms, ADMISSION_DELAY_MS);
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);
    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());
    registry.use_terms_witness_list(&venue_admin(), f.version());
    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed_set)]
fun a_terms_witness_cannot_be_admitted_before_the_venue_lists_applied_delay() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    registry.schedule_witness_delay(&venue_admin(), f.version(), 1, f.clock());
    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS - 1);

    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
/// Applying needs no role, so it must not admit anything to a list no one has scheduled into.
fun a_terms_witness_never_scheduled_cannot_be_applied() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());

    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedPackageWitness,
    location = blast_vault::blast_vault_package,
)]
/// The refusal is the only call here that can abort with this code: the admitted witness's own
/// pass is `the_terms_witness_list_in_use_seals_a_vaults_terms`.
fun the_terms_witness_list_in_use_stops_venues_sealing_terms() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());

    registry.assert_terms_witness(type_name::with_original_ids<TestVenue>());

    abort
}

#[test]
/// Once the terms-witness list answers, the witness it admitted still seals a real vault's terms.
fun the_terms_witness_list_in_use_seals_a_vaults_terms() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());
    let terms = f.terms_for(owner_split(), 0, 0, false, false);

    let vault = vault::new<VAULT_FIXTURE, QUOTE, _>(
        &mut registry,
        &vault_fixture::venue(),
        f.version(),
        terms,
        vault_fixture::pool_id(),
        scenario.ctx(),
    );

    destroy(vault);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedPackageWitness,
    location = blast_vault::blast_vault_package,
)]
/// Why every product is admitted before the switch: the terms-witness list then answers alone.
fun the_terms_witness_list_in_use_refuses_a_product_only_on_the_venue_list() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());

    registry.assert_terms_witness(type_name::with_original_ids<OtherProduct>());

    abort
}

#[test]
/// Admission moves nothing: the product stays on the venue list until it is removed from it.
fun a_witness_admitted_to_both_lists_passes_both_checks() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());

    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());

    registry.assert_venue<SaleWitness>();
    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
/// The procedure for the live registry: schedule and apply both products, switch the terms check,
/// then remove both from the venue list.
fun admitting_both_products_then_removing_them_as_venues_keeps_each_role_apart() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<OtherProduct>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);

    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());
    registry.apply_terms_witness<OtherProduct>(f.version(), f.clock());
    registry.use_terms_witness_list(&venue_admin(), f.version());
    registry.remove_witness<SaleWitness>(&venue_admin(), f.version());
    registry.remove_witness<OtherProduct>(&venue_admin(), f.version());

    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());
    registry.assert_terms_witness(type_name::with_original_ids<OtherProduct>());
    registry.assert_venue<TestVenue>();
    let terms = f.terms_for(owner_split(), 0, 0, false, false);
    let vault = vault::new<VAULT_FIXTURE, QUOTE, _>(
        &mut registry,
        &vault_fixture::venue(),
        f.version(),
        terms,
        vault_fixture::pool_id(),
        scenario.ctx(),
    );
    destroy(vault);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedVenue,
    location = blast_vault::blast_vault_package,
)]
fun a_product_removed_from_the_venue_list_cannot_act_as_a_venue() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.remove_witness<SaleWitness>(&venue_admin(), f.version());

    registry.assert_venue<SaleWitness>();

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedPackageWitness,
    location = blast_vault::blast_vault_package,
)]
/// Removing the last terms witness stops its product, even one still on the venue list.
fun removing_the_last_terms_witness_never_returns_the_terms_check_to_the_venue_list() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());
    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());

    registry.remove_terms_witness<SaleWitness>(&venue_admin(), f.version());
    registry.assert_venue<SaleWitness>();
    registry.assert_terms_witness(type_name::with_original_ids<SaleWitness>());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnadmittedPackageWitness,
    location = blast_vault::blast_vault_package,
)]
/// A new registry starts on the terms-witness list, so its venues never seal terms, even before the
/// first product is admitted.
fun a_new_registrys_venue_list_never_answers_the_terms_check() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    registry.schedule_witness<TestVenue>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<TestVenue>(f.version(), f.clock());

    registry.assert_terms_witness(type_name::with_original_ids<TestVenue>());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::ENoTermsWitness,
    location = blast_vault::blast_vault_package,
)]
fun the_terms_check_cannot_move_before_the_terms_witness_list_exists() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());

    registry.use_terms_witness_list(&venue_admin(), f.version());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::ENoTermsWitness,
    location = blast_vault::blast_vault_package,
)]
fun the_terms_check_cannot_move_to_a_list_with_only_a_pending_witness() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);

    registry.use_terms_witness_list(&venue_admin(), f.version());

    abort
}

#[test]
/// The way back from the switch restores the first release's answer. Each call that changes the
/// choice records it once, and repeating either changes nothing.
fun the_venue_list_answers_again_only_after_an_explicit_call() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());
    registry.use_terms_witness_list(&venue_admin(), f.version());

    registry.use_venue_list_for_terms(&venue_admin(), f.version());
    registry.use_venue_list_for_terms(&venue_admin(), f.version());

    registry.assert_terms_witness(type_name::with_original_ids<OtherProduct>());
    registry.assert_terms_witness(type_name::with_original_ids<TestVenue>());
    let registry_id = object::id(&registry);
    assert_eq!(
        event::events_by_type<TermsCheckChanged>(),
        vector[
            blast_vault_events::terms_check_changed_for_testing(registry_id, true),
            blast_vault_events::terms_check_changed_for_testing(registry_id, false),
        ],
    );
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun the_terms_check_moves_only_on_the_live_version() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    f.version_mut().set_version_for_testing(constants::version!() + 1);

    registry.use_terms_witness_list(&venue_admin(), f.version());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun the_terms_check_returns_only_on_the_live_version() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    admit_terms_witness<SaleWitness>(&mut registry, &mut f);
    registry.use_terms_witness_list(&venue_admin(), f.version());
    f.version_mut().set_version_for_testing(constants::version!() + 1);

    registry.use_venue_list_for_terms(&venue_admin(), f.version());

    abort
}

#[test]
/// A registry with no terms-witness list has only the venue delay to guard.
fun unpause_clears_the_bits_while_no_terms_witness_list_exists() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let registry = single_list_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    assert_eq!(f.version().paused_for_testing(), 0);
    destroy(treasury);
    destroy(package_admin);
    destroy(registry);
    f.end();
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
fun unpause_waits_while_a_terms_witness_admission_is_pending() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = single_list_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
fun a_cancelled_terms_witness_admission_cannot_apply() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());
    registry.schedule_terms_witness<NewVenue>(&venue_admin(), f.version(), f.clock());
    registry.cancel_terms_witness<NewVenue>(&cancel_admin(), f.version());

    registry.apply_terms_witness<NewVenue>(f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EInvalidWitness,
    location = blast_vault::blast_vault_package,
)]
fun a_framework_type_cannot_become_a_terms_witness() {
    let mut scenario = vault_fixture::begin();
    let f = vault_fixture::start(&mut scenario);
    let mut registry = blast_vault_package::empty_registry_for_testing(scenario.ctx());

    registry.schedule_terms_witness<String>(&venue_admin(), f.version(), f.clock());

    abort
}

#[test]
#[expected_failure(
    abort_code = blast_vault::errors::EUnguardedDelay,
    location = blast_vault::blast_vault_package,
)]
fun unpause_waits_while_a_zero_terms_witness_delay_is_pending() {
    let mut scenario = vault_fixture::begin();
    let mut f = vault_fixture::start(&mut scenario);
    let mut registry = guarded_registry(&f, scenario.ctx());
    let package_admin = new_package_admin(scenario.ctx());
    let treasury = guarded_treasury(scenario.ctx());
    registry.schedule_terms_witness_delay(&venue_admin(), f.version(), 1, f.clock());
    registry.cancel_terms_witness_delay(&cancel_admin(), f.version());
    registry.schedule_terms_witness_delay(&venue_admin(), f.version(), 0, f.clock());
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    registry.unpause(
        &unpause_admin(),
        &package_admin,
        f.version_mut(),
        &treasury,
        constants::admin_pause_bit!(),
    );

    abort
}

// === Test Helpers ===

/// The live registry of the first release: a venue and both products on the one venue list,
/// behind the 48-hour delay, with no terms-witness list.
fun single_list_registry(f: &VaultFixture, ctx: &mut TxContext): VaultRegistry {
    let mut registry = blast_vault_package::single_list_registry_for_testing(ctx);
    registry.schedule_witness<TestVenue>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<TestVenue>(f.version(), f.clock());
    registry.schedule_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<SaleWitness>(f.version(), f.clock());
    registry.schedule_witness<OtherProduct>(&venue_admin(), f.version(), f.clock());
    registry.apply_witness<OtherProduct>(f.version(), f.clock());
    registry.schedule_witness_delay(&venue_admin(), f.version(), ADMISSION_DELAY_MS, f.clock());
    registry.apply_witness_delay(f.version(), f.clock());

    registry
}

/// Schedules 32 distinct venues, the most the list holds.
fun fill_venues(registry: &mut VaultRegistry, f: &VaultFixture) {
    schedule_eight_venues<u8>(registry, f);
    schedule_eight_venues<u16>(registry, f);
    schedule_eight_venues<u32>(registry, f);
    schedule_eight_venues<u64>(registry, f);
}

fun schedule_eight_venues<Group>(registry: &mut VaultRegistry, f: &VaultFixture) {
    registry.schedule_witness<Filler<Group, u8>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, u16>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, u32>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, u64>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, u128>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, u256>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, bool>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_witness<Filler<Group, address>>(&venue_admin(), f.version(), f.clock());
}

/// Schedules 32 distinct terms witnesses, the most the list holds.
fun fill_terms_witnesses(registry: &mut VaultRegistry, f: &VaultFixture) {
    schedule_eight_terms_witnesses<u8>(registry, f);
    schedule_eight_terms_witnesses<u16>(registry, f);
    schedule_eight_terms_witnesses<u32>(registry, f);
    schedule_eight_terms_witnesses<u64>(registry, f);
}

fun schedule_eight_terms_witnesses<Group>(registry: &mut VaultRegistry, f: &VaultFixture) {
    registry.schedule_terms_witness<Filler<Group, u8>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, u16>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, u32>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, u64>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, u128>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, u256>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, bool>>(&venue_admin(), f.version(), f.clock());
    registry.schedule_terms_witness<Filler<Group, address>>(&venue_admin(), f.version(), f.clock());
}

/// Admits `Witness` to the terms-witness list after the 48-hour delay.
fun admit_terms_witness<Witness: drop>(registry: &mut VaultRegistry, f: &mut VaultFixture) {
    registry.schedule_terms_witness<Witness>(&venue_admin(), f.version(), f.clock());
    f.clock_mut().increment_for_testing(ADMISSION_DELAY_MS);
    registry.apply_terms_witness<Witness>(f.version(), f.clock());
}

/// A registry after launch: only the test sale's terms witness admitted, with the 48-hour
/// admission delay applied.
fun guarded_registry(f: &VaultFixture, ctx: &mut TxContext): VaultRegistry {
    let mut registry = blast_vault_package::empty_registry_for_testing(ctx);
    registry.schedule_terms_witness<SaleWitness>(&venue_admin(), f.version(), f.clock());
    registry.apply_terms_witness<SaleWitness>(f.version(), f.clock());
    registry.schedule_witness_delay(&venue_admin(), f.version(), ADMISSION_DELAY_MS, f.clock());
    registry.apply_witness_delay(f.version(), f.clock());
    registry.schedule_terms_witness_delay(&venue_admin(), f.version(), ADMISSION_DELAY_MS, f.clock());
    registry.apply_terms_witness_delay(f.version(), f.clock());

    registry
}

/// The core treasury at its 48-hour publication delay, as a released stack has it.
fun guarded_treasury(ctx: &mut TxContext): Treasury {
    blast_treasury::new_for_testing(vault_fixture::treasury_address(), ctx)
}

/// Package administration for the vault package with its production upgrade delay.
fun new_package_admin(ctx: &mut TxContext): PackageAdmin<BLAST_VAULT_PACKAGE> {
    package_admin::new_for_testing(
        package::test_claim(test_utils::create_one_time_witness<BLAST_VAULT_PACKAGE>(), ctx),
        package::test_publish(@blast_vault.to_id(), ctx),
        ctx,
    )
}

fun immutable_vault_with_zero_upgrade_delay(
    f: &mut VaultFixture,
    ctx: &mut TxContext,
): PackageAdmin<BLAST_VAULT_PACKAGE> {
    let mut admin = new_package_admin(ctx);
    admin.schedule_upgrade_delay(&upgrade_admin(), 0, f.clock());
    f.clock_mut().increment_for_testing(admin.upgrade_delay_ms());
    admin.apply_upgrade_delay(f.clock());
    admin.schedule_make_immutable(&upgrade_admin(), f.clock());
    blast_vault_package::make_immutable(&mut admin, &upgrade_admin(), f.version(), f.clock());
    assert!(!admin.has_upgrade_cap());
    assert_eq!(admin.upgrade_delay_ms(), 0);
    admin
}

fun venue_admin(): AdminWitness<VenueAdmin> { blast_acl::witness_for_testing() }

fun cancel_admin(): AdminWitness<CancelAdmin> { blast_acl::witness_for_testing() }

fun upgrade_admin(): AdminWitness<UpgradeAdmin<BLAST_VAULT_PACKAGE>> {
    blast_acl::witness_for_testing()
}

fun pause_admin(): AdminWitness<PauseAdmin<BLAST_VAULT_PACKAGE>> {
    blast_acl::witness_for_testing()
}

fun unpause_admin(): AdminWitness<UnpauseAdmin<BLAST_VAULT_PACKAGE>> {
    blast_acl::witness_for_testing()
}

// === Imports ===

use blast_admin::{
    blast_acl::{Self, AdminWitness},
    delayed_set::SetCreated,
    package_admin::{Self, PackageAdmin, PauseAdmin, UnpauseAdmin, UpgradeAdmin}
};

use blast_core::{
    blast_domain::{VenueAdmin, CancelAdmin, TreasuryAdmin},
    blast_treasury::{Self, Treasury}
};

use blast_vault::{
    blast_vault_events::{Self, TermsCheckChanged},
    blast_vault_package::{Self, BLAST_VAULT_PACKAGE, TermsWitnessesKey, VaultRegistry},
    constants,
    vault,
    vault_fixture::{
        Self,
        QUOTE,
        SaleWitness,
        TestVenue,
        VAULT_FIXTURE,
        VaultFixture,
        owner_split
    }
};

use std::{string::String, type_name::{Self, TypeName}, unit_test::{assert_eq, destroy}};

use sui::{event, package, test_utils};
