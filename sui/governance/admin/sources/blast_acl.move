// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `blast_admin::errors` centralizes the package's shared abort codes through
// zero-cost macros. W04005 observes expanded literals, so suppress it at the raising module.
#[allow(lint(abort_without_constant))]
/// The one access-control list for every Blast package: one cold root and role-typed admins.
///
/// A role is a type that its consumer package declares. `AdminWitness<Role>` in a function
/// signature is that function's role check, and a role from one package can never satisfy
/// another package's signature.
module blast_admin::blast_acl;

// === Constants ===

const MAX_ROLES_PER_ADMIN: u64 = 32;

/// The wait before a nominated super admin may accept the root.
const SUPER_ADMIN_TRANSFER_DELAY_MS: u64 = 7 * 24 * 60 * 60 * 1_000;

/// Recovery has its own fixed delay, independent of the seven-day ordinary handover.
const RECOVERY_DELAY_MS: u64 = 30 * 24 * 60 * 60 * 1_000;

// === Public Types ===

/// The shared singleton that lists the active root and every live administrator's roles. It has
/// no destructor: every consumer's sign-in reads it for the life of the protocol.
public struct ACL has key {
    id: UID,
    super_admin_cap_id: ID,
    admins: Table<ID, VecSet<TypeName>>,
    /// The nominated next super admin, acceptable once the fixed transfer delay passes.
    super_admin_transfer: DelayedAction<SuperAdminTransfer, address>,
}

/// Cold root authority for membership, roles, and delayed root replacement only.
public struct SuperAdminCap has key {
    id: UID,
}

/// Transferable, live-registry-checked administrator capability holding any granted roles.
public struct AdminCap has key, store {
    id: UID,
}

/// Held by one operator or by the ACL while a handover is pending.
public struct RestrictedAdminCap has key {
    id: UID,
    pending_transfer: Option<RestrictedAdminTransfer>,
}

/// Only the sender can cancel and only the recipient can accept.
public struct RestrictedAdminTransfer has drop, store {
    sender: address,
    recipient: address,
    /// The roles registered at deposit, the most that cancellation can return.
    deposited_roles: VecSet<TypeName>,
}

/// Keys the wallet that holds one restricted cap, or none while the ACL holds it.
public struct RestrictedHolderKey(ID) has copy, drop, store;

/// Keys the root transfer's delayed lifecycle events.
public struct SuperAdminTransfer() has copy, drop, store;

/// Transaction-local proof that a live administrator holding `Role` signed in.
public struct AdminWitness<phantom Role>() has drop;

/// Names the single optional recovery field on the published ACL.
public struct RecoverySlot() has copy, drop, store;

/// Names the nominated recovery signer, a `SuperAdminRecovery`, until that signer accepts.
public struct RecoveryNominationSlot() has copy, drop, store;

/// The delayed action key binds the independent signer to the root that nominated it.
public struct SuperAdminRecovery has copy, drop, store {
    root_id: ID,
    authority: address,
}

// === Private Initialization ===

/// Delivers the root to `blast_acl_root` from `Move.toml`, not the publisher; an unset
/// (`0x0`) recipient aborts the publish rather than burn the root.
fun init(ctx: &mut TxContext) {
    assert!(@blast_acl_root != @0x0, blast_admin::errors::invalid_super_admin_recipient!());

    let (root, acl) = new(ctx);

    transfer::share_object(acl);
    transfer::transfer(root, @blast_acl_root);
}

// === Public Functions ===

/// Creates and delivers one live administrator that holds no role yet.
public fun grant_admin(
    self: &mut ACL,
    root: &SuperAdminCap,
    recipient: address,
    ctx: &mut TxContext,
) {
    self.assert_super_admin(root);
    assert!(recipient != @0x0, blast_admin::errors::invalid_admin_recipient!());

    let admin_cap = AdminCap { id: object::new(ctx) };
    let admin_cap_id = admin_cap.id.to_inner();

    self.admins.add(admin_cap_id, vec_set::empty());
    transfer::public_transfer(admin_cap, recipient);

    blast_admin_events::admin_granted(admin_cap_id, recipient);
}

/// Revokes one live administrator and all its roles without requiring possession of its cap.
public fun revoke_admin(self: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    self.assert_super_admin(root);
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

    let roles = self.admins.remove(admin_cap_id);

    blast_admin_events::admin_revoked(admin_cap_id, roles.into_keys());
}

/// Adds `Role` to the live administrator of an `AdminCap`. A restricted cap takes its roles from
/// `grant_restricted_role`, which names the holder.
public fun grant_role<Role>(self: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    self.assert_super_admin(root);
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());
    assert!(
        !self.id.has_dynamic_field(RestrictedHolderKey(admin_cap_id)),
        blast_admin::errors::restricted_admin_cap!(),
    );

    self.add_role<Role>(admin_cap_id);
}

/// Adds `Role` to a live restricted administrator only while `holder`'s wallet holds its cap, so a
/// cancelled handover cannot redirect the role. Aborts while the ACL holds the cap.
public fun grant_restricted_role<Role>(
    self: &mut ACL,
    root: &SuperAdminCap,
    admin_cap_id: ID,
    holder: address,
) {
    self.assert_super_admin(root);
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());
    assert!(
        self.restricted_holder(admin_cap_id) == option::some(holder),
        blast_admin::errors::not_restricted_admin_holder!(),
    );

    self.add_role<Role>(admin_cap_id);
}

/// Removes `Role` from a live administrator; an administrator with no role signs in to nothing.
public fun revoke_role<Role>(self: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    self.assert_super_admin(root);
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

    let roles = &mut self.admins[admin_cap_id];
    let role = type_name::with_defining_ids<Role>();
    assert!(roles.contains(&role), blast_admin::errors::admin_role_not_granted!());

    roles.remove(&role);

    blast_admin_events::admin_role_revoked(admin_cap_id, role);
}

/// Deletes an active or already-revoked administrator cap and reports what it still held.
public fun destroy_admin_cap(self: &mut ACL, admin_cap: AdminCap) {
    let AdminCap { id } = admin_cap;
    self.destroy_cap(id);
}

/// Nominates `recipient` as the next super admin; it may accept once the transfer delay
/// passes. A new nomination cancels a pending one and restarts the delay.
public fun begin_super_admin_transfer(
    self: &mut ACL,
    root: &SuperAdminCap,
    recipient: address,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    self.assert_super_admin(root);
    assert!(
        recipient != @0x0 && recipient != ctx.sender(),
        blast_admin::errors::invalid_super_admin_recipient!(),
    );

    self.super_admin_transfer.schedule(recipient, clock);
}

/// Cancels the pending root transfer at once, even after its delay has passed.
public fun cancel_super_admin_transfer(self: &mut ACL, root: &SuperAdminCap) {
    self.assert_super_admin(root);

    self.super_admin_transfer.cancel();
}

/// Accepts a ready root transfer as its nominated recipient and invalidates the old cap.
public fun accept_super_admin_transfer(self: &mut ACL, clock: &Clock, ctx: &mut TxContext) {
    let recipient = ctx.sender();
    assert!(
        self.super_admin_transfer.pending().is_some_and!(|proposal| {
            proposal.value().action() == option::some(recipient)
        }),
        blast_admin::errors::not_pending_super_admin_recipient!(),
    );

    self.super_admin_transfer.take_action(clock);
    self.replace_super_admin(ctx);
}

/// Nominates an independent recovery signer, who takes over once it accepts. Until then the
/// enrolled signer and its pending recovery stay live. A new nomination replaces the last one.
/// Pass none to disable recovery at once: it drops the nomination, the enrolled signer and its
/// pending recovery, including any that an earlier package version left behind after a root change.
public fun set_recovery_authority(
    self: &mut ACL,
    root: &SuperAdminCap,
    authority: Option<address>,
    ctx: &mut TxContext,
) {
    self.assert_super_admin(root);
    if (authority.is_none()) {
        assert!(
            self.id.has_dynamic_field(RecoverySlot())
                || self.id.has_dynamic_field(RecoveryNominationSlot()),
            blast_admin::errors::unchanged!(),
        );
        self.clear_recovery();
        return
    };

    let signer = authority.destroy_some();
    assert!(
        signer != @0x0 && signer != ctx.sender(),
        blast_admin::errors::invalid_recovery_authority!(),
    );
    assert!(authority != self.recovery_authority(), blast_admin::errors::unchanged!());

    self.clear_recovery_nomination();
    self.id.add_dynamic_field(
        RecoveryNominationSlot(),
        SuperAdminRecovery { root_id: self.super_admin_cap_id, authority: signer },
    );
}

/// Only the signer the current root nominated may accept, which proves the address can sign. It
/// replaces the enrolled signer and cancels that signer's pending recovery.
public fun accept_recovery_authority(self: &mut ACL, ctx: &mut TxContext) {
    let key = SuperAdminRecovery {
        root_id: self.super_admin_cap_id,
        authority: ctx.sender(),
    };
    assert!(
        self.id.has_dynamic_field(RecoveryNominationSlot())
            && *self.id.dynamic_field(RecoveryNominationSlot()) == key,
        blast_admin::errors::invalid_recovery_authority!(),
    );

    self.clear_recovery();
    let recovery = delayed_action::new<SuperAdminRecovery, address>(key, &self.id, RECOVERY_DELAY_MS);
    self.id.add_dynamic_field(RecoverySlot(), recovery);
}

/// The enrolled signer may nominate a successor. Every nomination starts a full 30 days.
public fun begin_super_admin_recovery(
    self: &mut ACL,
    recipient: address,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    let recovery = self.recovery_mut();
    assert!(
        recovery.key().authority == ctx.sender(),
        blast_admin::errors::invalid_recovery_authority!(),
    );
    assert!(
        recipient != @0x0 && recipient != ctx.sender(),
        blast_admin::errors::invalid_super_admin_recipient!(),
    );
    recovery.schedule(recipient, clock);
}

/// The active root can veto a recovery until the nominee accepts, even after 30 days.
public fun cancel_super_admin_recovery(self: &mut ACL, root: &SuperAdminCap) {
    self.assert_super_admin(root);
    self.recovery_mut().cancel();
}

/// The enrolled signer can withdraw its own nomination until acceptance.
public fun withdraw_super_admin_recovery(self: &mut ACL, ctx: &mut TxContext) {
    let recovery = self.recovery_mut();
    assert!(
        recovery.key().authority == ctx.sender(),
        blast_admin::errors::invalid_recovery_authority!(),
    );
    recovery.cancel();
}

/// Only the nominee may accept a ready recovery. Supersedes any ordinary nomination.
/// The new root starts with recovery disabled and the previous cap becomes inert.
public fun accept_super_admin_recovery(self: &mut ACL, clock: &Clock, ctx: &mut TxContext) {
    let recovery = self.recovery_mut();
    assert!(
        recovery.pending_action() == option::some(ctx.sender()),
        blast_admin::errors::not_pending_super_admin_recipient!(),
    );
    recovery.take_action(clock);
    if (self.super_admin_transfer.pending().is_some()) self.super_admin_transfer.cancel();
    self.replace_super_admin(ctx);
}

/// Deletes a root capability only after an accepted replacement made it inert.
public fun destroy_retired_super_admin_cap(self: &ACL, root: SuperAdminCap) {
    let super_admin_cap_id = root.id.to_inner();
    assert!(
        super_admin_cap_id != self.super_admin_cap_id,
        blast_admin::errors::super_admin_cap_still_active!(),
    );

    let SuperAdminCap { id } = root;
    id.delete();

    blast_admin_events::super_admin_cap_destroyed(super_admin_cap_id);
}

/// Deposits a roleless cap with the ACL. The recipient must accept even the first grant, and root
/// adds roles only after that.
public fun grant_restricted_admin(
    self: &mut ACL,
    root: &SuperAdminCap,
    recipient: address,
    ctx: &mut TxContext,
) {
    self.assert_super_admin(root);
    self.assert_restricted_recipient(ctx.sender(), recipient);

    let cap = RestrictedAdminCap { id: object::new(ctx), pending_transfer: option::none() };
    let admin_cap_id = cap.id.to_inner();
    self.admins.add(admin_cap_id, vec_set::empty());
    self.id.add_dynamic_field(RestrictedHolderKey(admin_cap_id), option::none<address>());

    blast_admin_events::admin_granted(admin_cap_id, self.id.to_address());
    self.deposit_restricted_admin(cap, ctx.sender(), recipient);
}

/// Issues the same transaction-local role proof as sign_in, using a restricted cap.
public fun sign_in_restricted<Role>(self: &ACL, cap: &RestrictedAdminCap): AdminWitness<Role> {
    self.witness_for_role<Role>(cap.id.to_inner())
}

/// Surrenders the cap to the ACL immediately. Neither wallet can sign in while it is held there.
public fun begin_restricted_admin_transfer(
    self: &mut ACL,
    cap: RestrictedAdminCap,
    recipient: address,
    ctx: &mut TxContext,
) {
    assert!(self.is_admin(cap.id.to_inner()), blast_admin::errors::invalid_admin_cap!());
    self.assert_restricted_recipient(ctx.sender(), recipient);

    self.deposit_restricted_admin(cap, ctx.sender(), recipient);
}

/// Returns the same cap to the depositor, including the root signer on initial cancellation, with no
/// role it did not hold at deposit. Roles revoked during custody stay revoked. The check sits here
/// because earlier versions of `grant_role` stay callable and know nothing of custody.
public fun cancel_restricted_admin_transfer(
    self: &mut ACL,
    ticket: Receiving<RestrictedAdminCap>,
    ctx: &mut TxContext,
) {
    let (cap, pending) = self.receive_restricted_admin(ticket);
    assert!(ctx.sender() == pending.sender, blast_admin::errors::not_pending_restricted_admin_sender!());

    let admin_cap_id = cap.id.to_inner();
    self.remove_roles_added_since(admin_cap_id, &pending.deposited_roles);
    self.set_restricted_holder(admin_cap_id, option::some(pending.sender));

    blast_admin_events::restricted_admin_transfer_cancelled(admin_cap_id);
    transfer::transfer(cap, pending.sender);
}

/// Delivers the deposited cap without changing its ID or touching its registered roles.
public fun accept_restricted_admin_transfer(
    self: &mut ACL,
    ticket: Receiving<RestrictedAdminCap>,
    ctx: &mut TxContext,
) {
    let (cap, pending) = self.receive_restricted_admin(ticket);
    assert!(
        ctx.sender() == pending.recipient,
        blast_admin::errors::not_pending_restricted_admin_recipient!(),
    );

    let admin_cap_id = cap.id.to_inner();
    self.set_restricted_holder(admin_cap_id, option::some(pending.recipient));

    blast_admin_events::restricted_admin_transferred(admin_cap_id, pending.recipient);
    transfer::transfer(cap, pending.recipient);
}

/// Deletes a wallet-held restricted cap and retires any remaining roles.
public fun destroy_restricted_admin_cap(self: &mut ACL, cap: RestrictedAdminCap) {
    let RestrictedAdminCap { id, pending_transfer: _ } = cap;
    let _: Option<address> = self.id.remove_dynamic_field(RestrictedHolderKey(id.to_inner()));
    self.destroy_cap(id);
}

/// Anyone may clean up a revoked cap stranded in ACL custody. No delivery is possible.
public fun destroy_revoked_restricted_admin_cap(self: &mut ACL, ticket: Receiving<RestrictedAdminCap>) {
    assert!(!self.is_admin(transfer::receiving_object_id(&ticket)), blast_admin::errors::admin_cap_still_active!());

    let cap = transfer::receive(&mut self.id, ticket);
    self.destroy_restricted_admin_cap(cap);
}

/// Proves that `admin_cap` is live and holds `Role`; the witness type is what consumers require.
public fun sign_in<Role>(self: &ACL, admin_cap: &AdminCap): AdminWitness<Role> {
    self.witness_for_role<Role>(admin_cap.id.to_inner())
}

// Readers

/// The ID of the one root cap that works; any other `SuperAdminCap` is inert.
public fun super_admin_cap_id(self: &ACL): ID {
    self.super_admin_cap_id
}

/// Whether `admin_cap_id` names a live administrator.
public fun is_admin(self: &ACL, admin_cap_id: ID): bool {
    self.admins.contains(admin_cap_id)
}

/// Whether the live administrator `admin_cap_id` holds `Role`; false for an unknown cap.
public fun has_role<Role>(self: &ACL, admin_cap_id: ID): bool {
    self.admins.contains(admin_cap_id)
        && self.admins[admin_cap_id].contains(&type_name::with_defining_ids<Role>())
}

/// The role type names, with defining IDs, a live administrator holds.
public fun admin_roles(self: &ACL, admin_cap_id: ID): vector<TypeName> {
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

    self.admins[admin_cap_id].into_keys()
}

/// How many live administrators exist.
public fun admin_count(self: &ACL): u64 {
    self.admins.length()
}

/// The root transfer's delayed slot: its fixed delay and any pending nominee.
public fun super_admin_transfer(self: &ACL): &DelayedAction<SuperAdminTransfer, address> {
    &self.super_admin_transfer
}

/// The most roles one administrator can hold.
public fun max_roles_per_admin(): u64 {
    MAX_ROLES_PER_ADMIN
}

/// The fixed wait before a nominated super admin may accept the root, in milliseconds.
public fun super_admin_transfer_delay_ms(): u64 {
    SUPER_ADMIN_TRANSFER_DELAY_MS
}

// === Private Functions ===

/// The recovery signer enrolled by this root, or none when recovery is disabled.
fun recovery_authority(self: &ACL): Option<address> {
    if (!self.id.has_dynamic_field(RecoverySlot())) return option::none();

    let recovery: &DelayedAction<SuperAdminRecovery, address> =
        self.id.dynamic_field(RecoverySlot());
    let key = recovery.key();
    if (key.root_id == self.super_admin_cap_id) option::some(key.authority)
    else option::none()
}

// Earlier package versions can rotate the root without removing this field.
// Always check the granting cap ID, even when the new root has the same owner.
fun recovery_mut(self: &mut ACL): &mut DelayedAction<SuperAdminRecovery, address> {
    assert!(self.recovery_authority().is_some(), blast_admin::errors::recovery_disabled!());
    self.id.dynamic_field_mut(RecoverySlot())
}

fun clear_recovery_nomination(self: &mut ACL) {
    let _: Option<SuperAdminRecovery> = self.id.remove_dynamic_field_opt(RecoveryNominationSlot());
}

fun clear_recovery(self: &mut ACL) {
    self.clear_recovery_nomination();
    let slot: Option<DelayedAction<SuperAdminRecovery, address>> =
        self.id.remove_dynamic_field_opt(RecoverySlot());
    slot.do!(|value| {
        let mut recovery = value;
        if (recovery.pending().is_some()) recovery.cancel();
        recovery.destroy();
    });
}

fun replace_super_admin(self: &mut ACL, ctx: &mut TxContext) {
    self.clear_recovery();
    let recipient = ctx.sender();
    let previous_super_admin_cap_id = self.super_admin_cap_id;
    let new_root = SuperAdminCap { id: object::new(ctx) };
    let new_super_admin_cap_id = new_root.id.to_inner();

    self.super_admin_cap_id = new_super_admin_cap_id;
    transfer::transfer(new_root, recipient);

    blast_admin_events::super_admin_transferred(
        previous_super_admin_cap_id,
        new_super_admin_cap_id,
        recipient,
    );
}

fun assert_restricted_recipient(self: &ACL, sender: address, recipient: address) {
    assert!(
        recipient != @0x0 && recipient != sender && recipient != self.id.to_address(),
        blast_admin::errors::invalid_admin_recipient!(),
    );
}

/// The wallet that holds a restricted cap; none for any other cap or while the ACL holds it.
fun restricted_holder(self: &ACL, admin_cap_id: ID): Option<address> {
    let key = RestrictedHolderKey(admin_cap_id);
    if (!self.id.has_dynamic_field(key)) return option::none();

    *self.id.dynamic_field(key)
}

fun set_restricted_holder(self: &mut ACL, admin_cap_id: ID, holder: Option<address>) {
    *self.id.dynamic_field_mut(RestrictedHolderKey(admin_cap_id)) = holder;
}

fun deposit_restricted_admin(
    self: &mut ACL,
    mut cap: RestrictedAdminCap,
    sender: address,
    recipient: address,
) {
    let admin_cap_id = cap.id.to_inner();
    let deposited_roles = self.admins[admin_cap_id];
    cap.pending_transfer.fill(RestrictedAdminTransfer { sender, recipient, deposited_roles });
    self.set_restricted_holder(admin_cap_id, option::none());

    blast_admin_events::restricted_admin_nominated(admin_cap_id, sender, recipient);
    transfer::transfer(cap, self.id.to_address());
}

fun receive_restricted_admin(
    self: &mut ACL,
    ticket: Receiving<RestrictedAdminCap>,
): (RestrictedAdminCap, RestrictedAdminTransfer) {
    assert!(self.is_admin(transfer::receiving_object_id(&ticket)), blast_admin::errors::invalid_admin_cap!());

    let mut cap = transfer::receive(&mut self.id, ticket);
    let pending = cap.pending_transfer.extract();

    (cap, pending)
}

fun add_role<Role>(self: &mut ACL, admin_cap_id: ID) {
    let roles = &mut self.admins[admin_cap_id];
    let role = type_name::with_defining_ids<Role>();
    assert!(!roles.contains(&role), blast_admin::errors::admin_role_already_granted!());
    assert!(
        roles.length() < MAX_ROLES_PER_ADMIN,
        blast_admin::errors::admin_role_capacity_reached!(),
    );

    roles.insert(role);

    blast_admin_events::admin_role_granted(admin_cap_id, role);
}

fun remove_roles_added_since(
    self: &mut ACL,
    admin_cap_id: ID,
    deposited_roles: &VecSet<TypeName>,
) {
    let roles = &mut self.admins[admin_cap_id];
    (*roles.keys()).do!(|role| {
        if (!deposited_roles.contains(&role)) {
            roles.remove(&role);
            blast_admin_events::admin_role_revoked(admin_cap_id, role);
        };
    });
}

fun witness_for_role<Role>(self: &ACL, admin_cap_id: ID): AdminWitness<Role> {
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());
    assert!(
        self.admins[admin_cap_id].contains(&type_name::with_defining_ids<Role>()),
        blast_admin::errors::admin_role_not_granted!(),
    );

    AdminWitness()
}

fun destroy_cap(self: &mut ACL, id: UID) {
    let admin_cap_id = id.to_inner();
    let was_active = self.admins.contains(admin_cap_id);
    let roles = if (was_active) {
        let roles = self.admins.remove(admin_cap_id);
        roles.into_keys()
    } else {
        vector[]
    };

    id.delete();

    blast_admin_events::admin_destroyed(admin_cap_id, roles, was_active);
}

fun new(ctx: &mut TxContext): (SuperAdminCap, ACL) {
    let root = SuperAdminCap { id: object::new(ctx) };
    let id = object::new(ctx);
    let super_admin_transfer = delayed_action::new(
        SuperAdminTransfer(),
        &id,
        SUPER_ADMIN_TRANSFER_DELAY_MS,
    );
    let acl = ACL {
        id,
        super_admin_cap_id: root.id.to_inner(),
        admins: table::new(ctx),
        super_admin_transfer,
    };

    (root, acl)
}

fun assert_super_admin(self: &ACL, root: &SuperAdminCap) {
    assert!(
        root.id.to_inner() == self.super_admin_cap_id,
        blast_admin::errors::invalid_super_admin_cap!(),
    );
}

// === Test-Only Functions ===

#[test_only]
public fun recovery_authority_for_testing(self: &ACL): Option<address> {
    self.recovery_authority()
}

#[test_only]
public fun pending_recovery_for_testing(self: &ACL): Option<Proposal<Change<address>>> {
    if (self.recovery_authority().is_none()) return option::none();

    let recovery: &DelayedAction<SuperAdminRecovery, address> =
        self.id.dynamic_field(RecoverySlot());
    recovery.pending()
}

#[test_only]
public fun has_recovery_fields_for_testing(self: &ACL): bool {
    self.id.has_dynamic_field(RecoverySlot()) || self.id.has_dynamic_field(RecoveryNominationSlot())
}

#[test_only]
/// Models the original package changing the live root ID without knowing about recovery.
public fun legacy_rotation_for_testing(self: &mut ACL, ctx: &mut TxContext): SuperAdminCap {
    let root = SuperAdminCap { id: object::new(ctx) };
    self.super_admin_cap_id = object::id(&root);
    root
}

#[test_only]
/// Models the original package granting a role without knowing about restricted caps.
public fun legacy_grant_role_for_testing<Role>(self: &mut ACL, admin_cap_id: ID) {
    self.add_role<Role>(admin_cap_id);
}

#[test_only]
public fun has_restricted_holder_for_testing(self: &ACL, admin_cap_id: ID): bool {
    self.id.has_dynamic_field(RestrictedHolderKey(admin_cap_id))
}

#[test_only]
public fun recovery_fields(self: &SuperAdminRecovery): (ID, address) {
    (self.root_id, self.authority)
}

#[test_only]
public fun is_pending_for_testing(self: &RestrictedAdminCap): bool {
    self.pending_transfer.is_some()
}

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}

#[test_only]
public fun new_for_testing(ctx: &mut TxContext): (SuperAdminCap, ACL) {
    new(ctx)
}

#[test_only]
/// Stands in for a live sign-in so consumer tests exercise only their own role signatures.
public fun witness_for_testing<Role>(): AdminWitness<Role> {
    AdminWitness()
}

#[test_only]
public fun super_admin_cap_id_for_testing(self: &SuperAdminCap): ID {
    self.id.to_inner()
}

#[test_only]
public fun admin_cap_id_for_testing(self: &AdminCap): ID {
    self.id.to_inner()
}

// === Imports ===

use blast_admin::{
    blast_admin_events,
    delayed_action::{Self, DelayedAction},
};

#[test_only]
use blast_admin::{delayed::Proposal, delayed_action::Change};

use std::type_name::{Self, TypeName};

use sui::{clock::Clock, dynamic_field, table::{Self, Table}, transfer::Receiving, vec_set::{Self, VecSet}};

use fun dynamic_field::add as UID.add_dynamic_field;

use fun dynamic_field::borrow as UID.dynamic_field;

use fun dynamic_field::borrow_mut as UID.dynamic_field_mut;

use fun dynamic_field::exists as UID.has_dynamic_field;

use fun dynamic_field::remove as UID.remove_dynamic_field;

use fun dynamic_field::remove_opt as UID.remove_dynamic_field_opt;
