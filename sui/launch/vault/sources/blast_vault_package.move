// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the package module's abort location.
#[allow(lint(abort_without_constant))]
/// The vault package's publication, its witness admission, and its unpause.
///
/// Two independent lists of admitted witness types decide who may create a vault. A venue, whose
/// witness calls `vault::new`, must be on the venue list. A terms witness, the product witness that
/// sealed the vault's terms, must be on the terms-witness list. Each witness is the one its module
/// alone can construct. The launchpad and presale witnesses are terms witnesses and the venue
/// modules' witnesses are venues. Each list has its own admissions and its own check; a type
/// admitted to both passes both. Gating venues binds every position key to venue code Blast
/// reviewed; gating terms witnesses keeps a stranger's terms, with a Blast share and partner of
/// its choosing, out of Blast vaults.
///
/// A registry stores which list answers the terms check, and only a `VenueAdmin` call changes it:
/// admissions and removals never do. A new registry starts on the terms-witness list. The registry
/// of the first release holds only the venue list, with the products on it, and that list answers
/// both checks until `use_terms_witness_list`, so migrations keep completing after the upgrade and
/// while the first admissions wait. The first admission call creates the terms-witness list with
/// the venue list's applied delay.
///
/// An admitted venue obtains `VaultTerms` only from `migration::redeem`; it never accepts
/// `VaultTerms` from its caller. Terms
/// are `copy`, so a venue that took them as an argument would let anyone who obtained a sale's
/// terms create a second vault claiming that sale.
///
/// For each list, a `VenueAdmin` schedules an admission, anyone applies it once its delay has
/// passed, a `CancelAdmin` cancels it, and a `VenueAdmin` removes a witness at once. Removing a venue
/// stops it creating vaults; removing a terms witness stops every vault for its sales, so a
/// migration sealed by it can no longer complete. While the venue list answers the terms check,
/// removing a product from the venue list is what stops its vaults. Existing vaults keep working
/// either way.
///
/// Both admission delays start at zero and admissions ignore the pause, so Blast lists the
/// launchpad, presale, and venue witnesses and raises the delays while publication keeps the
/// package paused; `unpause` refuses until both delays are guarded. A terms-witness list not yet
/// created has no delay to guard. The product and venue packages must therefore be published
/// before the vault is unpaused.
module blast_vault::blast_vault_package;

// === Public Types ===

/// The package's one-time witness (OTW), typing its version, publication, and roles.
public struct BLAST_VAULT_PACKAGE() has drop;

/// The package witness `blast_admin` pins at publication: `unpause` passes it to clear pause bits.
/// Only this module constructs it, and it is never stored or returned.
public struct PackageWitness() has drop;

/// Keys the admitted venues' delayed lifecycle.
public struct WitnessesKey() has copy, drop, store;

/// Keys the admitted terms witnesses' delayed lifecycle, and the registry field that holds them.
public struct TermsWitnessesKey() has copy, drop, store;

/// Marks on the registry that the terms-witness list answers the terms check. Without the mark, as
/// on the registry of the first release, the venue list answers it.
public struct TermsWitnessListInUseKey() has copy, drop, store;

/// Shared singleton holding the venue and terms witness types that may create vaults. The terms
/// witnesses are a `DelayedSet` under `TermsWitnessesKey` on its UID.
public struct VaultRegistry has key {
    id: UID,
    /// The admitted venues. They also answer the terms check until `use_terms_witness_list`.
    witnesses: DelayedSet<WitnessesKey, TypeName>,
}

// === Private Initialization ===

fun init(otw: BLAST_VAULT_PACKAGE, ctx: &mut TxContext) {
    package_version::new_publication_with_witness(otw, PackageWitness(), constants::valid_pause_bits!(), ctx)
        .keep(ctx);
    transfer::share_object(new_registry(ctx));
}

// === Public Functions ===

/// Schedules the admission of `Witness`, whose package seals vault terms, to the terms-witness
/// list after that list's applied delay. Framework and primitive types are rejected because anyone
/// can construct them, and so is a new witness on a full list. Admission does not change which list
/// answers the terms check.
public fun schedule_terms_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    let witness = reviewed_witness<Witness>();

    schedule_admission(self.terms_witnesses_mut(), witness, clock);
}

/// Applies `Witness`'s ready terms-witness admission; anyone may call it.
public fun apply_terms_witness<Witness: drop>(
    self: &mut VaultRegistry,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.terms_witnesses_mut().apply_add(type_name::with_original_ids<Witness>(), clock);
}

/// Cancels `Witness`'s pending terms-witness admission, even a ready one.
public fun cancel_terms_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.terms_witnesses_mut().cancel_add(type_name::with_original_ids<Witness>());
}

/// Removes an admitted terms witness at once and discards its pending admission; aborts when it is
/// neither. While this list answers the terms check, migrations of its sales stop until it is
/// admitted again, even when it was the last one. While the venue list answers, `remove_witness`
/// stops them instead. Existing vaults keep working.
public fun remove_terms_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.terms_witnesses_mut().remove(type_name::with_original_ids<Witness>());
}

/// Schedules a new terms-witness admission delay after the applied one.
public fun schedule_terms_witness_delay(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    delay_ms: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.terms_witnesses_mut().schedule_delay(delay_ms, clock);
}

/// Applies a ready terms-witness admission-delay change; anyone may call it.
public fun apply_terms_witness_delay(
    self: &mut VaultRegistry,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.terms_witnesses_mut().apply_delay(clock);
}

/// Cancels the pending terms-witness admission-delay change, even a ready one.
public fun cancel_terms_witness_delay(
    self: &mut VaultRegistry,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    self.terms_witnesses_mut().cancel_delay();
}

/// Makes the terms-witness list answer the terms check from now on. It aborts while that list holds
/// no admitted witness, which would stop every migration, so admit every product first. Repeating
/// it changes nothing.
public fun use_terms_witness_list(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    assert!(
        self.has_terms_witnesses() && self.terms_witnesses().length() > 0,
        blast_vault::errors::no_terms_witness!(),
    );
    if (self.is_terms_witness_list_in_use()) return;

    dynamic_field::add(&mut self.id, TermsWitnessListInUseKey(), true);
    blast_vault_events::terms_check_changed(self.id.to_inner(), true);
}

/// Returns the terms check to the venue list, as in the first release, to undo
/// `use_terms_witness_list`. Every product on the venue list may then seal terms, and a product
/// only on the terms-witness list may not. Repeating it changes nothing.
public fun use_venue_list_for_terms(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());
    if (!self.is_terms_witness_list_in_use()) return;

    dynamic_field::remove<_, bool>(&mut self.id, TermsWitnessListInUseKey());
    blast_vault_events::terms_check_changed(self.id.to_inner(), false);
}

/// Schedules the admission of `Witness`, a venue, after the applied delay. Framework and primitive
/// types are rejected because anyone can construct them, and so is a new venue on a full list.
public fun schedule_witness<Witness: drop>(
    self: &mut VaultRegistry,
    _: &AdminWitness<VenueAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    let witness = reviewed_witness<Witness>();

    schedule_admission(&mut self.witnesses, witness, clock);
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

/// Removes an admitted venue at once and discards its pending admission; aborts when it is neither.
/// While the venue list answers the terms check, removing a product here also stops it sealing
/// terms. Existing vaults keep working.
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
/// nonzero, with no pending change that would set one to zero and no pending admission. A
/// terms-witness list not yet created has nothing to guard: its first admission call creates it
/// with the venue list's applied delay. It runs only on the live version; the generic
/// administration then checks the upgrade delay and the pinned witness.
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
            && (!self.has_terms_witnesses() || self.terms_witnesses().is_guarded())
            && treasury.is_guarded(),
        blast_vault::errors::unguarded_delay!(),
    );

    package_admin.clear_pause_bits(unpause_admin, PackageWitness(), package_version, bits);
}

/// Activates this bytecode after commit. Its compiled version must exceed the shared version.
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

/// Aborts unless `package_witness`, a terms' sealing witness in its original-ID form, may seal
/// vault terms. The list the registry's stored choice names answers alone: the terms-witness list
/// once `use_terms_witness_list` selected it, even when it is empty, and the venue list otherwise.
public(package) fun assert_terms_witness(self: &VaultRegistry, package_witness: TypeName) {
    let is_admitted = if (self.is_terms_witness_list_in_use()) {
        self.terms_witnesses().contains(&package_witness)
    } else {
        self.witnesses.contains(&package_witness)
    };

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

/// Schedules `witness` on one admission list, keeping its admitted and pending witnesses within the
/// limit. A witness already on the list takes no new place.
fun schedule_admission<Key: copy + drop + store>(
    witnesses: &mut DelayedSet<Key, TypeName>,
    witness: TypeName,
    clock: &Clock,
) {
    let is_listed = witnesses.contains(&witness) || witnesses.is_pending(&witness);
    assert!(
        is_listed
            || witnesses.length() + witnesses.pending_count() < constants::max_listed_witnesses!(),
        blast_vault::errors::too_many_witnesses!(),
    );

    witnesses.schedule_add(witness, clock);
}

/// Whether the terms-witness list has been created.
fun has_terms_witnesses(self: &VaultRegistry): bool {
    dynamic_field::exists(&self.id, TermsWitnessesKey())
}

/// Whether the terms-witness list answers the terms check.
fun is_terms_witness_list_in_use(self: &VaultRegistry): bool {
    dynamic_field::exists(&self.id, TermsWitnessListInUseKey())
}

fun terms_witnesses(self: &VaultRegistry): &DelayedSet<TermsWitnessesKey, TypeName> {
    dynamic_field::borrow(&self.id, TermsWitnessesKey())
}

/// The terms-witness list, created on first use with the venue list's applied admission delay, so
/// its first admission waits as long as a venue's would that day.
fun terms_witnesses_mut(self: &mut VaultRegistry): &mut DelayedSet<TermsWitnessesKey, TypeName> {
    if (!self.has_terms_witnesses()) {
        let terms_witnesses = delayed_set::new<_, TypeName>(
            TermsWitnessesKey(),
            &self.id,
            self.witnesses.delay_ms(),
        );
        dynamic_field::add(&mut self.id, TermsWitnessesKey(), terms_witnesses);
    };

    dynamic_field::borrow_mut(&mut self.id, TermsWitnessesKey())
}

/// A registry with an empty terms-witness list, which answers the terms check, beside its empty
/// venue list.
fun new_registry(ctx: &mut TxContext): VaultRegistry {
    let mut registry = new_single_list_registry(ctx);
    let terms_witnesses = delayed_set::new<_, TypeName>(
        TermsWitnessesKey(),
        &registry.id,
        constants::witness_admission_delay_ms!(),
    );
    dynamic_field::add(&mut registry.id, TermsWitnessesKey(), terms_witnesses);
    dynamic_field::add(&mut registry.id, TermsWitnessListInUseKey(), true);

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
    registry.terms_witnesses_mut().schedule_add(package_witness, &clock);
    registry.terms_witnesses_mut().apply_add(package_witness, &clock);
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

use blast_vault::{blast_vault_events, constants};

use std::type_name::{Self, TypeName};

use sui::{clock::Clock, dynamic_field};
