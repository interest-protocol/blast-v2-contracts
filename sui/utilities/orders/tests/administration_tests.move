// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// The fee role's changes to the fee for new orders, and the package's unpause, which waits for
/// the core treasury's delay to be guarded.
module blast_orders::administration_tests;

// === Constants ===

const TREASURY: address = @0x7EA5;

// === Tests ===

#[test]
fun the_fee_role_changes_the_fee_for_new_orders() {
    let mut ctx = tx_context::dummy();
    let version = blast_orders::blast_orders::version_for_testing(&mut ctx);
    let mut fee_rate = fee_rate::new_for_testing(&mut ctx);
    assert_eq!(fee_rate.fee_bps(), 5);

    fee_rate.set_fee_bps(&version, &blast_acl::witness_for_testing<FeeAdmin>(), 100);

    assert_eq!(fee_rate.fee_bps(), 100);
    let changed = event::events_by_type<FeeChanged>();
    let (previous_bps, fee_bps) = changed[0].fee_changed_fields();
    assert_eq!(previous_bps, 5);
    assert_eq!(fee_bps, 100);
    destroy(version);
    destroy(fee_rate);
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EFeeTooHigh, location = blast_orders::fee_rate)]
fun the_fee_is_at_most_one_percent() {
    let mut ctx = tx_context::dummy();
    let version = blast_orders::blast_orders::version_for_testing(&mut ctx);
    let mut fee_rate = fee_rate::new_for_testing(&mut ctx);
    fee_rate.set_fee_bps(&version, &blast_acl::witness_for_testing<FeeAdmin>(), 101);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EFeeUnchanged, location = blast_orders::fee_rate)]
fun a_fee_change_must_change_the_fee() {
    let mut ctx = tx_context::dummy();
    let version = blast_orders::blast_orders::version_for_testing(&mut ctx);
    let mut fee_rate = fee_rate::new_for_testing(&mut ctx);
    fee_rate.set_fee_bps(&version, &blast_acl::witness_for_testing<FeeAdmin>(), 5);
    abort
}

#[test]
fun unpause_releases_the_requested_bits_once_the_treasury_is_guarded() {
    let mut ctx = tx_context::dummy();
    let mut version = blast_orders::blast_orders::version_for_testing(&mut ctx);
    let package_admin = blast_orders::blast_orders::package_admin_for_testing(&mut ctx);
    let treasury = blast_treasury::new_for_testing(TREASURY, &mut ctx);
    package_admin::pause(
        &mut version,
        &blast_acl::witness_for_testing<PauseAdmin<BLAST_ORDERS>>(),
        constants::valid_pause_bits!(),
    );

    blast_orders::blast_orders::unpause(
        &mut version,
        &blast_acl::witness_for_testing<UnpauseAdmin<BLAST_ORDERS>>(),
        &package_admin,
        &treasury,
        constants::create_pause_bit!(),
    );

    assert_eq!(version.paused_for_testing(), constants::fill_pause_bit!());
    destroy(version);
    destroy(package_admin);
    destroy(treasury);
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EUnguardedDelay, location = blast_orders::blast_orders)]
fun unpause_waits_while_the_treasury_could_change_without_notice() {
    let mut ctx = tx_context::dummy();
    let mut version = blast_orders::blast_orders::version_for_testing(&mut ctx);
    let package_admin = blast_orders::blast_orders::package_admin_for_testing(&mut ctx);
    let mut treasury = blast_treasury::new_for_testing(TREASURY, &mut ctx);
    let clock = clock::create_for_testing(&mut ctx);
    // A pending change to a zero delay leaves the treasury unguarded.
    treasury.schedule_destination(
        &blast_acl::witness_for_testing<TreasuryAdmin>(),
        @0x7EA6,
        0,
        &clock,
    );

    blast_orders::blast_orders::unpause(
        &mut version,
        &blast_acl::witness_for_testing<UnpauseAdmin<BLAST_ORDERS>>(),
        &package_admin,
        &treasury,
        constants::create_pause_bit!(),
    );
    abort
}

// === Imports ===

use blast_admin::{blast_acl, package_admin::{Self, PauseAdmin, UnpauseAdmin}};

use blast_core::{blast_domain::{FeeAdmin, TreasuryAdmin}, blast_treasury};

use blast_orders::{
    blast_orders::{BLAST_ORDERS},
    constants,
    fee_rate::{Self, FeeChanged},
};

use std::unit_test::{assert_eq, destroy};

use sui::{clock, event};
