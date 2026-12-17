// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the abort location.
#[allow(lint(abort_without_constant))]
/// The fee new orders are created with. Each order snapshots the rate its owner approved, so a
/// change never reaches outstanding orders. Fees are paid to the core `Treasury`, half on the input
/// a fill takes and half on the output it returns.
module blast_orders::fee_rate;

// === Public Types ===

/// Shared singleton created at publication.
public struct FeeRate has key {
    id: UID,
    fee: Bps,
}

// === Private Initialization ===

fun init(ctx: &mut TxContext) {
    transfer::share_object(new(ctx));
}

// === Public Functions ===

/// Changes the fee for future orders, up to 100 basis points. Requires the shared Blast ACL's fee
/// role.
public fun set_fee_bps(
    self: &mut FeeRate,
    package_version: &PackageVersion<BLAST_ORDERS>,
    _: &AdminWitness<FeeAdmin>,
    fee_bps: u64,
) {
    package_version.assert_current(constants::version!());
    assert!(fee_bps <= constants::max_fee_bps!(), blast_orders::errors::fee_too_high!());

    let previous_bps = self.fee.value();
    assert!(previous_bps != fee_bps, blast_orders::errors::fee_unchanged!());

    self.fee = bps::new(fee_bps);

    events::fee_changed(previous_bps, fee_bps);
}

/// The fee new orders are created with.
public fun fee(self: &FeeRate): Bps {
    self.fee
}

// === Package Functions ===

/// Half of `fee` on `amount`, rounded down so a dust fill never pays more than the nominal rate.
public(package) fun half_fee_down(fee: Bps, amount: u64): u64 {
    amount.mul_div(fee.value(), 2 * constants::basis_points_denominator!())
}

// === Private Functions ===

fun new(ctx: &mut TxContext): FeeRate {
    FeeRate { id: object::new(ctx), fee: bps::new(constants::initial_fee_bps!()) }
}

// === Test-Only Functions ===

#[test_only]
/// Runs the module's publication initializer under `test_scenario`.
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}

#[test_only]
/// An unshared rate at the publication fee.
public fun new_for_testing(ctx: &mut TxContext): FeeRate {
    new(ctx)
}

// === Imports ===

use blast_admin::{blast_acl::AdminWitness, package_version::PackageVersion};

use blast_core::{blast_domain::FeeAdmin, bps::{Self, Bps}};

use blast_orders::{blast_orders::BLAST_ORDERS, constants, events};
