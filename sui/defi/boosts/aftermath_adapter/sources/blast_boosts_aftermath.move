// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

module blast_boosts_aftermath::blast_boosts_aftermath;

// === Constants ===

const PACKAGE_VERSION: u64 = 1;

// === Public Types ===

public struct BLAST_BOOSTS_AFTERMATH() has drop;

public struct PackageWitness() has drop;

/// Each upgrade adds a new marker type and points `build_id` at it. Its
/// defining ID identifies the installed package even when two candidates
/// target the same generation; activation refuses an identity already stored.
public struct Build1() has drop;

public struct ActiveBuildKey() has copy, drop, store;

/// The serving generation advances only when the successor activates (ADR 0123).
public struct Protocol has key {
    id: UID,
    generation: u64,
    partners: PartnerList,
}

public struct GenerationActivated has copy, drop {
    protocol: ID,
    previous: u64,
    current: u64,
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

public(package) fun assert_current(self: &Protocol) {
    assert!(self.generation == PACKAGE_VERSION, EGenerationMismatch);
    let active: &address = sui::dynamic_field::borrow(&self.id, ActiveBuildKey());
    assert!(*active == build_id(), EGenerationMismatch);
}

/// Serves this build next. The compiled generation must be the stored one plus
/// one, and the build identity must differ from the one it replaces: two
/// candidates that kept an old marker would otherwise both stay current.
public(package) fun activate(self: &mut Protocol) {
    assert!(self.generation < std::u64::max_value!(), EGenerationOverflow);
    let previous = self.generation;
    assert!(previous + 1 == PACKAGE_VERSION, EGenerationMismatch);
    let build = build_id();
    let active_build: &mut address = sui::dynamic_field::borrow_mut(&mut self.id, ActiveBuildKey());
    assert!(*active_build != build, EBuildUnchanged);
    *active_build = build;
    self.generation = PACKAGE_VERSION;
    blast_boosts_aftermath::blast_events::emit_event(GenerationActivated { protocol: self.id.to_inner(), previous, current: PACKAGE_VERSION });
}

public(package) fun partners(self: &Protocol): &PartnerList { &self.partners }

public(package) fun partners_mut(self: &mut Protocol): &mut PartnerList { &mut self.partners }

// === Private Functions ===

fun build_id(): address {
    std::type_name::defining_id<Build1>()
}

fun new(ctx: &mut TxContext): Protocol {
    let mut id = object::new(ctx);
    sui::dynamic_field::add(&mut id, ActiveBuildKey(), build_id());
    let partners = partner_list::new(&id, ctx);
    Protocol { id, generation: PACKAGE_VERSION, partners }
}

// === Test-Only Functions ===

#[test_only]
public fun set_build_for_testing(self: &mut Protocol, build: address) {
    *sui::dynamic_field::borrow_mut(&mut self.id, ActiveBuildKey()) = build;
}

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) { init(BLAST_BOOSTS_AFTERMATH(), ctx) }

#[test_only]
public fun new_for_testing(ctx: &mut TxContext): Protocol { new(ctx) }

#[test_only]
public fun version_for_testing(self: &Protocol): u64 { self.generation }

#[test_only]
public fun set_version_for_testing(self: &mut Protocol, version: u64) { self.generation = version }

#[test_only]
public fun assert_current_for_testing(self: &Protocol) { self.assert_current() }

#[test_only]
public fun assert_partner_for_testing(self: &Protocol, id: ID, clock: &sui::clock::Clock) {
    self.partners.assert_accepted(id, clock);
}

#[test_only]
public fun active_version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_BOOSTS_AFTERMATH> {
    package_version::new_for_testing<_, PackageWitness>(deposits!(), ctx)
}

#[test_only]
public fun fields_for_testing(self: &GenerationActivated): (ID, u64, u64) {
    (self.protocol, self.previous, self.current)
}

// === Errors ===

const EGenerationMismatch: u64 = 0;
const EGenerationOverflow: u64 = 1;
const EBuildUnchanged: u64 = 2;

// === Imports ===

use blast_admin::package_version;

#[test_only]
use blast_admin::package_version::PackageVersion;

use blast_partners::partner_list::{Self, PartnerList};
