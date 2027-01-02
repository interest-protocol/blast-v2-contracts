// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Replay-complete typed facts for shared administration transitions.
module blast_admin::blast_admin_events;

// === Public Types ===

public struct AdminGranted has copy, drop {
    admin_cap_id: ID,
    recipient: address,
}

public struct AdminRevoked has copy, drop {
    admin_cap_id: ID,
    roles: vector<TypeName>,
}

public struct AdminRoleGranted has copy, drop {
    admin_cap_id: ID,
    role: TypeName,
}

public struct AdminRoleRevoked has copy, drop {
    admin_cap_id: ID,
    role: TypeName,
}

public struct AdminDestroyed has copy, drop {
    admin_cap_id: ID,
    roles: vector<TypeName>,
    was_active: bool,
}

public struct RestrictedAdminNominated has copy, drop {
    admin_cap_id: ID,
    sender: address,
    recipient: address,
}

public struct RestrictedAdminTransferCancelled has copy, drop {
    admin_cap_id: ID,
}

public struct RestrictedAdminTransferred has copy, drop {
    admin_cap_id: ID,
    recipient: address,
}

public struct SuperAdminTransferred has copy, drop {
    previous_super_admin_cap_id: ID,
    new_super_admin_cap_id: ID,
    recipient: address,
}

public struct SuperAdminCapDestroyed has copy, drop {
    super_admin_cap_id: ID,
}

/// `nominee` may confirm the nomination on `Path` before `expires_at_ms`. The root that was active
/// when it was made is `super_admin_cap_id`.
public struct SignerNominated<phantom Path> has copy, drop {
    super_admin_cap_id: ID,
    nominee: address,
    expires_at_ms: u64,
}

/// The nomination on `Path` ended: confirmed, replaced, withdrawn or dropped with a root change.
public struct SignerNominationRemoved<phantom Path> has copy, drop {
    super_admin_cap_id: ID,
    nominee: address,
}

/// A package activated a higher compiled version. `container_id` is that `PackageVersion`.
public struct VersionAdvanced<phantom OTW: drop> has copy, drop {
    container_id: ID,
    original_package_id: address,
    previous_version: u64,
    new_version: u64,
}

/// A package version was created at wrap, beside the administration `package_admin_id`, with its
/// defined and paused bits, pinned package witness and first version.
public struct PackageVersionCreated<phantom OTW: drop> has copy, drop {
    package_version_id: ID,
    package_admin_id: ID,
    valid_pause_bits: u8,
    paused: u8,
    package_witness: TypeName,
    version: u64,
}

public struct PackageAdminCreated<phantom OTW: drop> has copy, drop {
    package_admin_id: ID,
    publisher_id: ID,
    upgrade_cap_id: ID,
    original_package_id: ID,
    upgrade_cap_version: u64,
    policy: u8,
}

public struct UpgradeAuthorized<phantom OTW: drop> has copy, drop {
    package_admin_id: ID,
    upgrade_cap_id: ID,
    current_package_id: ID,
    upgrade_cap_version: u64,
    policy: u8,
    digest: vector<u8>,
}

public struct UpgradeCommitted<phantom OTW: drop> has copy, drop {
    package_admin_id: ID,
    upgrade_cap_id: ID,
    original_package_id: address,
    new_package_id: ID,
    previous_upgrade_cap_version: u64,
    new_upgrade_cap_version: u64,
}

public struct UpgradeCapDestroyed<phantom OTW: drop> has copy, drop {
    package_admin_id: ID,
    upgrade_cap_id: ID,
    original_package_id: address,
    final_upgrade_cap_version: u64,
    final_policy: u8,
}

/// The upgrade administrator gave up activation of the release committed at `upgrade_cap_version`.
public struct ActivationWaived<phantom OTW: drop> has copy, drop {
    package_admin_id: ID,
    upgrade_cap_id: ID,
    original_package_id: address,
    upgrade_cap_version: u64,
}

/// A package declared new pause bits, which start clear; `valid_pause_bits` is the resulting mask.
public struct PauseBitsDeclared<phantom OTW: drop> has copy, drop {
    package_version_id: ID,
    bits: u8,
    valid_pause_bits: u8,
}

/// Pause bits were set on a package version; `paused` is the resulting mask.
public struct Paused<phantom OTW: drop> has copy, drop {
    package_version_id: ID,
    bits: u8,
    paused: u8,
}

/// Pause bits were cleared on a package version; `paused` is the resulting mask.
public struct Unpaused<phantom OTW: drop> has copy, drop {
    package_version_id: ID,
    bits: u8,
    paused: u8,
}

// === Package Functions ===

public(package) fun signer_nominated<Path>(
    super_admin_cap_id: ID,
    nominee: address,
    expires_at_ms: u64,
) {
    sui::event::emit(SignerNominated<Path> { super_admin_cap_id, nominee, expires_at_ms });
}

public(package) fun signer_nomination_removed<Path>(super_admin_cap_id: ID, nominee: address) {
    sui::event::emit(SignerNominationRemoved<Path> { super_admin_cap_id, nominee });
}

public(package) fun pause_bits_declared<OTW: drop>(
    package_version_id: ID,
    bits: u8,
    valid_pause_bits: u8,
) {
    sui::event::emit(PauseBitsDeclared<OTW> { package_version_id, bits, valid_pause_bits });
}

public(package) fun paused<OTW: drop>(package_version_id: ID, bits: u8, paused: u8) {
    sui::event::emit(Paused<OTW> { package_version_id, bits, paused });
}

public(package) fun unpaused<OTW: drop>(package_version_id: ID, bits: u8, paused: u8) {
    sui::event::emit(Unpaused<OTW> { package_version_id, bits, paused });
}

public(package) fun admin_granted(admin_cap_id: ID, recipient: address) {
    sui::event::emit(AdminGranted { admin_cap_id, recipient });
}

public(package) fun admin_revoked(admin_cap_id: ID, roles: vector<TypeName>) {
    sui::event::emit(AdminRevoked { admin_cap_id, roles });
}

public(package) fun admin_role_granted(admin_cap_id: ID, role: TypeName) {
    sui::event::emit(AdminRoleGranted { admin_cap_id, role });
}

public(package) fun admin_role_revoked(admin_cap_id: ID, role: TypeName) {
    sui::event::emit(AdminRoleRevoked { admin_cap_id, role });
}

public(package) fun admin_destroyed(admin_cap_id: ID, roles: vector<TypeName>, was_active: bool) {
    sui::event::emit(AdminDestroyed { admin_cap_id, roles, was_active });
}

public(package) fun restricted_admin_nominated(admin_cap_id: ID, sender: address, recipient: address) {
    sui::event::emit(RestrictedAdminNominated { admin_cap_id, sender, recipient });
}

public(package) fun restricted_admin_transfer_cancelled(admin_cap_id: ID) {
    sui::event::emit(RestrictedAdminTransferCancelled { admin_cap_id });
}

public(package) fun restricted_admin_transferred(admin_cap_id: ID, recipient: address) {
    sui::event::emit(RestrictedAdminTransferred { admin_cap_id, recipient });
}

public(package) fun super_admin_transferred(
    previous_super_admin_cap_id: ID,
    new_super_admin_cap_id: ID,
    recipient: address,
) {
    sui::event::emit(SuperAdminTransferred {
        previous_super_admin_cap_id,
        new_super_admin_cap_id,
        recipient,
    });
}

public(package) fun super_admin_cap_destroyed(super_admin_cap_id: ID) {
    sui::event::emit(SuperAdminCapDestroyed { super_admin_cap_id });
}

public(package) fun version_advanced<OTW: drop>(
    container_id: ID,
    original_package_id: address,
    previous_version: u64,
    new_version: u64,
) {
    sui::event::emit(VersionAdvanced<OTW> {
        container_id,
        original_package_id,
        previous_version,
        new_version,
    });
}

public(package) fun package_version_created<OTW: drop>(
    package_version_id: ID,
    package_admin_id: ID,
    valid_pause_bits: u8,
    paused: u8,
    package_witness: TypeName,
    version: u64,
) {
    sui::event::emit(PackageVersionCreated<OTW> {
        package_version_id,
        package_admin_id,
        valid_pause_bits,
        paused,
        package_witness,
        version,
    });
}

public(package) fun package_admin_created<OTW: drop>(
    package_admin_id: ID,
    publisher_id: ID,
    upgrade_cap_id: ID,
    original_package_id: ID,
    upgrade_cap_version: u64,
    policy: u8,
) {
    sui::event::emit(PackageAdminCreated<OTW> {
        package_admin_id,
        publisher_id,
        upgrade_cap_id,
        original_package_id,
        upgrade_cap_version,
        policy,
    });
}

public(package) fun upgrade_authorized<OTW: drop>(
    package_admin_id: ID,
    upgrade_cap_id: ID,
    current_package_id: ID,
    upgrade_cap_version: u64,
    policy: u8,
    digest: vector<u8>,
) {
    sui::event::emit(UpgradeAuthorized<OTW> {
        package_admin_id,
        upgrade_cap_id,
        current_package_id,
        upgrade_cap_version,
        policy,
        digest,
    });
}

public(package) fun upgrade_committed<OTW: drop>(
    package_admin_id: ID,
    upgrade_cap_id: ID,
    original_package_id: address,
    new_package_id: ID,
    previous_upgrade_cap_version: u64,
    new_upgrade_cap_version: u64,
) {
    sui::event::emit(UpgradeCommitted<OTW> {
        package_admin_id,
        upgrade_cap_id,
        original_package_id,
        new_package_id,
        previous_upgrade_cap_version,
        new_upgrade_cap_version,
    });
}

public(package) fun upgrade_cap_destroyed<OTW: drop>(
    package_admin_id: ID,
    upgrade_cap_id: ID,
    original_package_id: address,
    final_upgrade_cap_version: u64,
    final_policy: u8,
) {
    sui::event::emit(UpgradeCapDestroyed<OTW> {
        package_admin_id,
        upgrade_cap_id,
        original_package_id,
        final_upgrade_cap_version,
        final_policy,
    });
}

public(package) fun activation_waived<OTW: drop>(
    package_admin_id: ID,
    upgrade_cap_id: ID,
    original_package_id: address,
    upgrade_cap_version: u64,
) {
    sui::event::emit(ActivationWaived<OTW> {
        package_admin_id,
        upgrade_cap_id,
        original_package_id,
        upgrade_cap_version,
    });
}

// === Test-Only Functions ===

#[test_only]
public fun collect_one<Event: copy + drop>(abort_code: u64): Event {
    let mut events = sui::event::events_by_type<Event>();
    assert!(events.length() == 1, abort_code);
    events.pop_back()
}

#[test_only]
public fun signer_nominated_fields<Path>(self: &SignerNominated<Path>): (ID, address, u64) {
    (self.super_admin_cap_id, self.nominee, self.expires_at_ms)
}

#[test_only]
public fun signer_nomination_removed_fields<Path>(
    self: &SignerNominationRemoved<Path>,
): (ID, address) {
    (self.super_admin_cap_id, self.nominee)
}

#[test_only]
public fun pause_bits_declared_fields<OTW: drop>(self: &PauseBitsDeclared<OTW>): (ID, u8, u8) {
    (self.package_version_id, self.bits, self.valid_pause_bits)
}

#[test_only]
public fun admin_granted_fields(self: &AdminGranted): (ID, address) {
    (self.admin_cap_id, self.recipient)
}

#[test_only]
public fun admin_revoked_fields(self: &AdminRevoked): (ID, vector<TypeName>) {
    (self.admin_cap_id, self.roles)
}

#[test_only]
public fun admin_role_granted_fields(self: &AdminRoleGranted): (ID, TypeName) {
    (self.admin_cap_id, self.role)
}

#[test_only]
public fun admin_role_revoked_fields(self: &AdminRoleRevoked): (ID, TypeName) {
    (self.admin_cap_id, self.role)
}

#[test_only]
public fun admin_destroyed_fields(self: &AdminDestroyed): (ID, vector<TypeName>, bool) {
    (self.admin_cap_id, self.roles, self.was_active)
}

#[test_only]
public fun restricted_admin_nominated_fields(self: &RestrictedAdminNominated): (ID, address, address) {
    (self.admin_cap_id, self.sender, self.recipient)
}

#[test_only]
public fun restricted_admin_transfer_cancelled_fields(self: &RestrictedAdminTransferCancelled): ID {
    self.admin_cap_id
}

#[test_only]
public fun restricted_admin_transferred_fields(self: &RestrictedAdminTransferred): (ID, address) {
    (self.admin_cap_id, self.recipient)
}

#[test_only]
public fun super_admin_transferred_fields(self: &SuperAdminTransferred): (ID, ID, address) {
    (self.previous_super_admin_cap_id, self.new_super_admin_cap_id, self.recipient)
}

#[test_only]
public fun super_admin_cap_destroyed_fields(self: &SuperAdminCapDestroyed): ID {
    self.super_admin_cap_id
}

#[test_only]
public fun version_advanced_fields<OTW: drop>(
    self: &VersionAdvanced<OTW>,
): (ID, address, u64, u64) {
    (
        self.container_id,
        self.original_package_id,
        self.previous_version,
        self.new_version,
    )
}

#[test_only]
public fun package_version_created_fields<OTW: drop>(
    self: &PackageVersionCreated<OTW>,
): (ID, ID, u8, u8, TypeName, u64) {
    (
        self.package_version_id,
        self.package_admin_id,
        self.valid_pause_bits,
        self.paused,
        self.package_witness,
        self.version,
    )
}

#[test_only]
public fun package_admin_created_fields<OTW: drop>(
    self: &PackageAdminCreated<OTW>,
): (ID, ID, ID, ID, u64, u8) {
    (
        self.package_admin_id,
        self.publisher_id,
        self.upgrade_cap_id,
        self.original_package_id,
        self.upgrade_cap_version,
        self.policy,
    )
}

#[test_only]
public fun upgrade_authorized_fields<OTW: drop>(
    self: &UpgradeAuthorized<OTW>,
): (ID, ID, ID, u64, u8, vector<u8>) {
    (
        self.package_admin_id,
        self.upgrade_cap_id,
        self.current_package_id,
        self.upgrade_cap_version,
        self.policy,
        self.digest,
    )
}

#[test_only]
public fun upgrade_committed_fields<OTW: drop>(
    self: &UpgradeCommitted<OTW>,
): (ID, ID, address, ID, u64, u64) {
    (
        self.package_admin_id,
        self.upgrade_cap_id,
        self.original_package_id,
        self.new_package_id,
        self.previous_upgrade_cap_version,
        self.new_upgrade_cap_version,
    )
}

#[test_only]
public fun upgrade_cap_destroyed_fields<OTW: drop>(
    self: &UpgradeCapDestroyed<OTW>,
): (ID, ID, address, u64, u8) {
    (
        self.package_admin_id,
        self.upgrade_cap_id,
        self.original_package_id,
        self.final_upgrade_cap_version,
        self.final_policy,
    )
}

#[test_only]
public fun activation_waived_fields<OTW: drop>(
    self: &ActivationWaived<OTW>,
): (ID, ID, address, u64) {
    (self.package_admin_id, self.upgrade_cap_id, self.original_package_id, self.upgrade_cap_version)
}

#[test_only]
public fun paused_fields<OTW: drop>(self: &Paused<OTW>): (ID, u8, u8) {
    (self.package_version_id, self.bits, self.paused)
}

#[test_only]
public fun unpaused_fields<OTW: drop>(self: &Unpaused<OTW>): (ID, u8, u8) {
    (self.package_version_id, self.bits, self.paused)
}

// === Imports ===

use std::type_name::TypeName;
