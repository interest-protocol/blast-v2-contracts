// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the package module's abort location.
#[allow(lint(abort_without_constant))]
/// The vault package's publication, its witness admission, and its unpause.
///
/// Two lists of admitted witness types decide who may create a vault: the venue whose witness
/// calls `vault::new` must be on the venue list, and the issuer whose witness sealed the vault's
/// terms on the issuer list. Each witness is the one its module alone can construct. The launchpad
/// and presale witnesses are issuers and the venue modules' witnesses are venues; an admission to
/// one list never counts for the other. Gating venues binds every position key to venue code Blast
/// reviewed; gating issuers keeps a stranger's terms, with a Blast share and partner of its
/// choosing, out of Blast vaults.
///
/// The registry of the first release holds one list for both roles. `separate_issuers` moves its
/// issuers to the issuer list once; until then that one list answers both checks, so migrations
/// keep completing between the upgrade and the call.
///
/// An admitted venue obtains `VaultTerms` only from `migration::redeem`; it never accepts
/// `VaultTerms` from its caller. Terms
/// are `copy`, so a venue that took them as an argument would let anyone who obtained a sale's
/// terms create a second vault claiming that sale.
///
/// For each list, a `VenueAdmin` schedules an admission, anyone applies it once its delay has
/// passed, a `CancelAdmin` cancels it, and a `VenueAdmin` removes a witness at once. Removing a venue
/// stops it creating vaults; removing an issuer stops every vault for its sales, so a migration
/// sealed by it can no longer complete. Existing vaults keep working either way.
///
/// Both admission delays start at zero and admissions ignore the pause, so Blast lists the
/// launchpad, presale, and venue witnesses and raises the delays while publication keeps the
/// package paused; `unpause` refuses until both delays are guarded. The product and venue packages
/// must therefore be published before the vault is unpaused.
module blast_vault::blast_vault_package;

// === Public Types ===

/// The package's one-time witness (OTW), typing its version, publication, and roles.
public struct BLAST_VAULT_PACKAGE() has drop;

/// The package witness `blast_admin` pins at publication: `unpause` passes it to clear pause bits.
/// Only this module constructs it, and it is never stored or returned.
public struct PackageWitness() has drop;

/// Keys the admitted venues' delayed lifecycle.
public struct WitnessesKey() has copy, drop, store;

/// Keys the admitted issuers' delayed lifecycle, and the registry field that holds them.
public struct IssuersKey() has copy, drop, store;

/// Shared singleton holding the venue and issuer witness types that may create vaults. The issuers
/// are a `DelayedSet` under `IssuersKey` on its UID.
public struct VaultRegistry has key {
    id: UID,
    /// The admitted venues, and the issuers too until `separate_issuers` moves them.
    witnesses: DelayedSet<WitnessesKey, TypeName>,
}

// === Private Initialization ===

fun init(otw: BLAST_VAULT_PACKAGE, ctx: &mut TxContext) {
    package_version::new_publication<_, PackageWitness>(otw, constants::valid_pause_bits!(), ctx)
        .keep(ctx);
    transfer::share_object(new_registry(ctx));
}

// === Public Functions ===

/// Moves the two products' witnesses from the one list of the first release to a new issuer list
/// with the same applied admission delay, so no remaining venue can seal a vault's terms and no
/// product can act as a venue. Both must already be admitted, which is why they wait no new notice.
/// It runs once; a registry published with both lists never needs it.
public fun separate_issuers<LaunchpadIssuer: drop, PresaleIssuer: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    assert!(!self.has_issuers(), blast_vault::errors::issuers_separated!());
    let issuers = vector[
        type_name::with_original_ids<LaunchpadIssuer>(),
        type_name::with_original_ids<PresaleIssuer>(),
    ];

    let mut issuer_set = delayed_set::new(IssuersKey(), &self.id, 0);
    issuers.do!(|issuer| {
        assert!(
            self.witnesses.contains(&issuer),
            blast_vault::errors::unadmitted_package_witness!(),
        );
        self.witnesses.remove(issuer);
        issuer_set.schedule_add(issuer, clock);
        issuer_set.apply_add(issuer, clock);
    });
    let delay_ms = self.witnesses.delay_ms();
    if (delay_ms > 0) {
        issuer_set.schedule_delay(delay_ms, clock);
        issuer_set.apply_delay(clock);
    };

    dynamic_field::add(&mut self.id, IssuersKey(), issuer_set);
}

/// Schedules the admission of `Issuer`, whose package seals vault terms, after the issuer list's
/// applied delay. Framework and primitive types are rejected because anyone can construct them.
public fun schedule_issuer<Issuer: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    let issuer = reviewed_witness<Issuer>();

    self.issuers_mut().schedule_add(issuer, clock);
}

/// Applies `Issuer`'s ready admission; anyone may call it.
public fun apply_issuer<Issuer: drop>(
    self: &mut VaultRegistry,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.issuers_mut().apply_add(type_name::with_original_ids<Issuer>(), clock);
}

/// Cancels `Issuer`'s pending admission, even a ready one.
public fun cancel_issuer<Issuer: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.issuers_mut().cancel_add(type_name::with_original_ids<Issuer>());
}

/// Removes an admitted issuer at once: migrations of its sales stop until it is admitted again, and
/// existing vaults keep working.
public fun remove_issuer<Issuer: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.issuers_mut().remove(type_name::with_original_ids<Issuer>());
}

/// Schedules a new issuer admission delay after the applied one.
public fun schedule_issuer_delay(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    delay_ms: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.issuers_mut().schedule_delay(delay_ms, clock);
}

/// Applies a ready issuer admission-delay change; anyone may call it.
public fun apply_issuer_delay(
    self: &mut VaultRegistry,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.issuers_mut().apply_delay(clock);
}

/// Cancels the pending issuer admission-delay change, even a ready one.
public fun cancel_issuer_delay(
    self: &mut VaultRegistry,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.issuers_mut().cancel_delay();
}

/// Schedules the admission of `Witness`, a venue, after the applied delay. Framework and primitive
/// types are rejected because anyone can construct them.
public fun schedule_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    let witness = reviewed_witness<Witness>();

    self.witnesses.schedule_add(witness, clock);
}

/// Applies `Witness`'s ready admission; anyone may call it.
public fun apply_witness<Witness: drop>(
    self: &mut VaultRegistry,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.witnesses.apply_add(type_name::with_original_ids<Witness>(), clock);
}

/// Cancels `Witness`'s pending admission, even a ready one.
public fun cancel_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.witnesses.cancel_add(type_name::with_original_ids<Witness>());
}

/// Removes an admitted venue at once; existing vaults keep working.
public fun remove_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.witnesses.remove(type_name::with_original_ids<Witness>());
}

/// Schedules a new venue admission delay after the applied one.
public fun schedule_witness_delay(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    delay_ms: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.witnesses.schedule_delay(delay_ms, clock);
}

/// Applies a ready venue admission-delay change; anyone may call it.
public fun apply_witness_delay(
    self: &mut VaultRegistry,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.witnesses.apply_delay(clock);
}

/// Cancels the pending venue admission-delay change, even a ready one.
public fun cancel_witness_delay(
    self: &mut VaultRegistry,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.witnesses.cancel_delay();
}

/// Clears pause bits once both admission delays and the core treasury's delay are guarded:
/// nonzero, with no pending change that would set one to zero and no pending admission. It runs
/// only on the live version; the generic administration then checks the upgrade delay and the
/// pinned witness.
public fun unpause(
    self: &VaultRegistry,
    unpause_admin: &AdminWitness<UnpauseAdmin<BLAST_VAULT_PACKAGE>>,
    package_admin: &PackageAdmin<BLAST_VAULT_PACKAGE>,
    package_version: &mut PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    bits: u8,
) {
    package_version.assert_current(constants::version!());

    assert!(
        self.witnesses.is_guarded()
            && (!self.has_issuers() || self.issuers().is_guarded())
            && treasury.is_guarded(),
        blast_vault::errors::unguarded_delay!(),
    );

    package_admin.clear_pause_bits(unpause_admin, PackageWitness(), package_version, bits);
}

/// Makes this bytecode the live version after its upgrade is committed. It passes its own compiled
/// version, so it aborts, and the previous bytecode keeps serving, unless that is the next one.
public fun activate_upgrade(
    package_admin: &PackageAdmin<BLAST_VAULT_PACKAGE>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_VAULT_PACKAGE>>,
    package_version: &mut PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_admin.activate_upgrade(
        upgrade_admin,
        PackageWitness(),
        package_version,
        constants::version!(),
    );
}

/// Ends the vault package's upgrades once its scheduled immutability action is ready (#195,
/// after the audit). It runs only on the live version; the generic administration then checks
/// the package witness, consumes the action and destroys the UpgradeCap.
public fun make_immutable(
    package_admin: &mut PackageAdmin<BLAST_VAULT_PACKAGE>,
    upgrade_admin: &AdminWitness<UpgradeAdmin<BLAST_VAULT_PACKAGE>>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    package_admin.make_immutable(upgrade_admin, PackageWitness(), package_version, clock);
}

// === Package Functions ===

/// Aborts unless `Venue` is an admitted venue.
public(package) fun assert_venue<Venue>(self: &VaultRegistry) {
    assert!(
        self.witnesses.contains(&type_name::with_original_ids<Venue>()),
        blast_vault::errors::unadmitted_venue!(),
    );
}

/// Aborts unless `package_witness`, a terms' sealing witness in its original-ID form, is an
/// admitted issuer. A registry whose issuers are not separated yet answers from its one list.
public(package) fun assert_package_witness(self: &VaultRegistry, package_witness: TypeName) {
    let is_admitted = if (self.has_issuers()) self.issuers().contains(&package_witness)
    else self.witnesses.contains(&package_witness);

    assert!(is_admitted, blast_vault::errors::unadmitted_package_witness!());
}

/// The registry's UID, from which `vault::new` derives each vault's ID; nothing else in the
/// package writes it.
public(package) fun uid_mut(self: &mut VaultRegistry): &mut UID {
    &mut self.id
}

// === Private Functions ===

/// `Witness` in its original-ID form; aborts for a type anyone can construct.
fun reviewed_witness<Witness>(): TypeName {
    let witness = type_name::with_original_ids<Witness>();
    assert!(!witness.is_primitive(), blast_vault::errors::invalid_witness!());
    let origin = type_name::original_id<Witness>();
    assert!(origin != @0x1 && origin != @0x2, blast_vault::errors::invalid_witness!());

    witness
}

/// Whether the registry keeps issuers on their own list.
fun has_issuers(self: &VaultRegistry): bool {
    dynamic_field::exists(&self.id, IssuersKey())
}

fun issuers(self: &VaultRegistry): &DelayedSet<IssuersKey, TypeName> {
    dynamic_field::borrow(&self.id, IssuersKey())
}

fun issuers_mut(self: &mut VaultRegistry): &mut DelayedSet<IssuersKey, TypeName> {
    assert!(self.has_issuers(), blast_vault::errors::issuers_not_separated!());

    dynamic_field::borrow_mut(&mut self.id, IssuersKey())
}

/// A registry with an empty issuer list beside its empty venue list.
fun new_registry(ctx: &mut TxContext): VaultRegistry {
    let mut registry = new_single_list_registry(ctx);
    let issuers = delayed_set::new<_, TypeName>(
        IssuersKey(),
        &registry.id,
        constants::witness_admission_delay_ms!(),
    );
    dynamic_field::add(&mut registry.id, IssuersKey(), issuers);

    registry
}

/// The registry as the first release published it.
fun new_single_list_registry(ctx: &mut TxContext): VaultRegistry {
    let id = object::new(ctx);
    let witnesses = delayed_set::new(
        WitnessesKey(),
        &id,
        constants::witness_admission_delay_ms!(),
    );

    VaultRegistry { id, witnesses }
}

// === Test-Only Functions ===

#[test_only]
/// An unshared registry with `Venue` and `PackageWitness` already admitted at the launch delay of zero.
public fun registry_for_testing<Venue, PackageWitness>(ctx: &mut TxContext): VaultRegistry {
    let mut registry = new_registry(ctx);
    let clock = sui::clock::create_for_testing(ctx);
    let venue = type_name::with_original_ids<Venue>();
    registry.witnesses.schedule_add(venue, &clock);
    registry.witnesses.apply_add(venue, &clock);
    let package_witness = type_name::with_original_ids<PackageWitness>();
    registry.issuers_mut().schedule_add(package_witness, &clock);
    registry.issuers_mut().apply_add(package_witness, &clock);
    clock.destroy_for_testing();

    registry
}

#[test_only]
/// An unshared registry as publication creates it: nothing admitted, at zero delay.
public fun empty_registry_for_testing(ctx: &mut TxContext): VaultRegistry {
    new_registry(ctx)
}

#[test_only]
/// An unshared registry as the first release published it: one empty list, at zero delay.
public fun single_list_registry_for_testing(ctx: &mut TxContext): VaultRegistry {
    new_single_list_registry(ctx)
}

#[test_only]
/// An unshared, unpaused version for tests.
public fun version_for_testing(ctx: &mut TxContext): PackageVersion<BLAST_VAULT_PACKAGE> {
    let mut version =
        package_version::new_for_testing<_, PackageWitness>(constants::valid_pause_bits!(), ctx);
    version.set_version_for_testing(constants::version!());

    version
}

// === Imports ===

use blast_admin::{
    blast_acl::AdminWitness,
    delayed_set::{Self, DelayedSet},
    package_admin::{PackageAdmin, UnpauseAdmin, UpgradeAdmin},
    package_version::{Self, PackageVersion}
};

use blast_core::{blast_domain::{VenueAdmin, CancelAdmin}, blast_treasury::Treasury};

use blast_vault::constants;

use std::type_name::{Self, TypeName};

use sui::{clock::Clock, dynamic_field};
