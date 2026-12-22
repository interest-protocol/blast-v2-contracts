// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

module blast_boosts_aftermath::blast_boosts_aftermath;

// === Public Types ===

public struct BLAST_BOOSTS_AFTERMATH() has drop;

public struct PackageWitness() has drop;

/// Shared singleton holding the Blast partners Boosts accepts.
public struct Protocol has key {
    id: UID,
    partners: PartnerList,
}

// === Private Initialization ===

fun init(otw: BLAST_BOOSTS_AFTERMATH, ctx: &mut TxContext) {
    transfer::share_object(new(ctx));
    package_version::new_publication<_, PackageWitness>(otw, deposits!(), ctx).keep(ctx);
}

// === Package Functions ===

/// Pauses issuance and minting without interrupting existing holders' exits.
macro public(package) fun deposits(): u8 { 1 }

public(package) fun package_witness(): PackageWitness { PackageWitness() }

public(package) fun partners(self: &Protocol): &PartnerList { &self.partners }

public(package) fun partners_mut(self: &mut Protocol): &mut PartnerList { &mut self.partners }

// === Private Functions ===

fun new(ctx: &mut TxContext): Protocol {
    let id = object::new(ctx);
    let partners = partner_list::new(&id, ctx);
    Protocol { id, partners }
}

// === Test-Only Functions ===

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) { init(BLAST_BOOSTS_AFTERMATH(), ctx) }

#[test_only]
public fun new_for_testing(ctx: &mut TxContext): Protocol { new(ctx) }

#[test_only]
public fun assert_partner_for_testing(self: &Protocol, id: ID, clock: &sui::clock::Clock) {
    self.partners.assert_accepted(id, clock);
}

#[test_only]
public fun active_version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_BOOSTS_AFTERMATH> {
    package_version::new_for_testing<_, PackageWitness>(deposits!(), ctx)
}

// === Imports ===

use blast_admin::package_version;

#[test_only]
use blast_admin::package_version::PackageVersion;

use blast_partners::partner_list::{Self, PartnerList};
