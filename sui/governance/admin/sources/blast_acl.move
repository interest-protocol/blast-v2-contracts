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

/// How long a nominee may take to prove that its address can sign.
const NOMINATION_WINDOW_MS: u64 = 7 * 24 * 60 * 60 * 1_000;

// === Public Types ===

/// The shared singleton that lists the active root and every live administrator's roles. It has
/// no destructor: every consumer's sign-in reads it for the life of the protocol. Restricted
/// administrators sit in a dynamic field, under `RestrictedAdminsSlot`.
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
}

/// One live restricted administrator.
public struct RestrictedAdmin has store {
    /// The wallet that holds the cap, or none while the ACL holds it.
    holder: Option<address>,
    roles: VecSet<TypeName>,
}

/// Names the `Table<ID, RestrictedAdmin>` on the published ACL. Restricted caps stay out of
/// `ACL.admins` so that earlier package versions, which cannot check the holder, abort for them.
public struct RestrictedAdminsSlot() has copy, drop, store;

/// Keys the root transfer's delayed lifecycle events.
public struct SuperAdminTransfer() has copy, drop, store;

/// Transaction-local proof that a live administrator holding `Role` signed in.
public struct AdminWitness<phantom Role>() has drop;

/// Names the single optional recovery field on the published ACL.
public struct RecoverySlot() has copy, drop, store;

/// Names the path that enrolls a recovery signer.
public struct RecoveryAuthority()

/// Names the one unconfirmed nomination on `Path`: `SuperAdminTransfer`, `SuperAdminRecovery` or
/// `RecoveryAuthority`.
public struct NominationSlot<phantom Path>() has copy, drop, store;

/// An address that has not yet proved it can sign. Void once its window ends or the root changes.
public struct Nomination has drop, store {
    root_id: ID,
    nominee: address,
    expires_at_ms: u64,
}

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

/// Revokes one live administrator and all its roles without requiring possession of its cap. Earlier
/// package versions abort for a restricted cap, so revoke through the latest one.
public fun revoke_admin(self: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    self.assert_super_admin(root);
    assert!(self.is_admin(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

    let roles = self.remove_admin(admin_cap_id);

    blast_admin_events::admin_revoked(admin_cap_id, roles.into_keys());
}

/// Adds `Role` to the live administrator of an `AdminCap`. A restricted cap takes its roles from
/// `grant_restricted_role`, which names the holder.
public fun grant_role<Role>(self: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    self.assert_super_admin(root);
    assert!(
        !self.is_restricted_admin(admin_cap_id),
        blast_admin::errors::restricted_admin_cap!(),
    );
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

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
    assert!(self.is_admin(admin_cap_id), blast_admin::errors::invalid_admin_cap!());
    assert!(
        self.is_restricted_admin(admin_cap_id)
            && self.restricted_admins()[admin_cap_id].holder == option::some(holder),
        blast_admin::errors::not_restricted_admin_holder!(),
    );

    self.add_role<Role>(admin_cap_id);
}

/// Removes `Role` from a live administrator; an administrator with no role signs in to nothing.
public fun revoke_role<Role>(self: &mut ACL, root: &SuperAdminCap, admin_cap_id: ID) {
    self.assert_super_admin(root);
    assert!(self.is_admin(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

    let roles = self.roles_mut(admin_cap_id);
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

/// Nominates `recipient` as the next super admin. The transfer delay starts only once `recipient`
/// confirms, so a mistyped address costs no wait. A new nomination cancels a pending one.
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

    if (self.super_admin_transfer.pending().is_some()) self.super_admin_transfer.cancel();
    self.nominate<SuperAdminTransfer>(recipient, clock);
}

/// The nominee proves that its address can sign, which starts the full transfer delay. Aborts when
/// an earlier package version has scheduled a transfer since this nomination.
public fun confirm_super_admin_transfer(self: &mut ACL, clock: &Clock, ctx: &mut TxContext) {
    let recipient = ctx.sender();
    assert!(
        self.is_nominee<SuperAdminTransfer>(recipient),
        blast_admin::errors::not_pending_super_admin_recipient!(),
    );
    assert!(
        self.super_admin_transfer.pending().is_none(),
        blast_admin::errors::proposal_pending!(),
    );

    self.confirm_nomination<SuperAdminTransfer>(clock);
    self.super_admin_transfer.schedule(recipient, clock);
}

/// Cancels the root transfer at once, whether unconfirmed, waiting or ready.
public fun cancel_super_admin_transfer(self: &mut ACL, root: &SuperAdminCap) {
    self.assert_super_admin(root);

    let nomination = self.clear_nomination<SuperAdminTransfer>();
    if (nomination.is_none() || self.super_admin_transfer.pending().is_some()) {
        self.super_admin_transfer.cancel();
    };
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
/// Naming the enrolled signer withdraws the outstanding nomination and changes nothing else.
/// Pass none to disable recovery at once: it drops the nomination, the enrolled signer and its
/// pending recovery, including any that an earlier package version left behind after a root change.
public fun set_recovery_authority(
    self: &mut ACL,
    root: &SuperAdminCap,
    authority: Option<address>,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    self.assert_super_admin(root);
    if (authority.is_none()) {
        assert!(
            self.id.has_dynamic_field(RecoverySlot())
                || self.id.has_dynamic_field(NominationSlot<RecoveryAuthority>()),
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
    if (authority == self.recovery_authority()) {
        let withdrawn = self.clear_nomination<RecoveryAuthority>();
        assert!(withdrawn.is_some(), blast_admin::errors::unchanged!());
        return
    };

    self.nominate<RecoveryAuthority>(signer, clock);
}

/// Only the signer the current root nominated may accept, which proves the address can sign. It
/// replaces the enrolled signer. Aborts while that signer has a recovery in progress, which only it
/// or the live root may cancel: after a root loss a late acceptance must not stop the recovery.
public fun accept_recovery_authority(self: &mut ACL, clock: &Clock, ctx: &mut TxContext) {
    let authority = ctx.sender();
    assert!(
        self.is_nominee<RecoveryAuthority>(authority),
        blast_admin::errors::invalid_recovery_authority!(),
    );
    assert!(!self.is_recovery_pending(clock), blast_admin::errors::proposal_pending!());

    self.confirm_nomination<RecoveryAuthority>(clock);
    self.clear_recovery();
    let key = SuperAdminRecovery { root_id: self.super_admin_cap_id, authority };
    let recovery = delayed_action::new<SuperAdminRecovery, address>(key, &self.id, RECOVERY_DELAY_MS);
    self.id.add_dynamic_field(RecoverySlot(), recovery);
}

/// The enrolled signer may nominate a successor, whose confirmation starts a full 30 days. A new
/// nomination cancels a pending one.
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
    if (recovery.pending().is_some()) recovery.cancel();
    self.nominate<SuperAdminRecovery>(recipient, clock);
}

/// The nominated successor proves that its address can sign, which starts the full 30 days.
public fun confirm_super_admin_recovery(self: &mut ACL, clock: &Clock, ctx: &mut TxContext) {
    let recipient = ctx.sender();
    assert!(
        self.is_nominee<SuperAdminRecovery>(recipient),
        blast_admin::errors::not_pending_super_admin_recipient!(),
    );

    self.confirm_nomination<SuperAdminRecovery>(clock);
    self.recovery_mut().schedule(recipient, clock);
}

/// The active root can veto a recovery until the nominee accepts, even after 30 days.
public fun cancel_super_admin_recovery(self: &mut ACL, root: &SuperAdminCap) {
    self.assert_super_admin(root);
    self.cancel_recovery();
}

/// The enrolled signer can withdraw its own nomination until acceptance.
public fun withdraw_super_admin_recovery(self: &mut ACL, ctx: &mut TxContext) {
    assert!(
        self.recovery_mut().key().authority == ctx.sender(),
        blast_admin::errors::invalid_recovery_authority!(),
    );
    self.cancel_recovery();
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
    if (!self.id.has_dynamic_field(RestrictedAdminsSlot())) {
        self.id.add_dynamic_field(RestrictedAdminsSlot(), table::new<ID, RestrictedAdmin>(ctx));
    };
    self
        .restricted_admins_mut()
        .add(admin_cap_id, RestrictedAdmin { holder: option::none(), roles: vec_set::empty() });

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

/// Returns the same cap to the depositor, including the root signer on initial cancellation. No
/// version can add a role during custody, and roles revoked during custody stay revoked.
public fun cancel_restricted_admin_transfer(
    self: &mut ACL,
    ticket: Receiving<RestrictedAdminCap>,
    ctx: &mut TxContext,
) {
    let (cap, pending) = self.receive_restricted_admin(ticket);
    assert!(ctx.sender() == pending.sender, blast_admin::errors::not_pending_restricted_admin_sender!());

    let admin_cap_id = cap.id.to_inner();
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
    self.admins.contains(admin_cap_id) || self.is_restricted_admin(admin_cap_id)
}

/// Whether the live administrator `admin_cap_id` holds `Role`; false for an unknown cap.
public fun has_role<Role>(self: &ACL, admin_cap_id: ID): bool {
    self.is_admin(admin_cap_id)
        && self.roles(admin_cap_id).contains(&type_name::with_defining_ids<Role>())
}

/// The role type names, with defining IDs, a live administrator holds.
public fun admin_roles(self: &ACL, admin_cap_id: ID): vector<TypeName> {
    assert!(self.is_admin(admin_cap_id), blast_admin::errors::invalid_admin_cap!());

    (*self.roles(admin_cap_id)).into_keys()
}

/// How many live administrators exist, restricted ones included.
public fun admin_count(self: &ACL): u64 {
    if (!self.id.has_dynamic_field(RestrictedAdminsSlot())) return self.admins.length();

    self.admins.length() + self.restricted_admins().length()
}

/// The root transfer's delayed slot: its fixed delay and any confirmed nominee.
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

    let key = self.recovery().key();
    if (key.root_id == self.super_admin_cap_id) option::some(key.authority)
    else option::none()
}

// Earlier package versions can rotate the root without removing this field.
// Always check the granting cap ID, even when the new root has the same owner.
fun recovery_mut(self: &mut ACL): &mut DelayedAction<SuperAdminRecovery, address> {
    assert!(self.recovery_authority().is_some(), blast_admin::errors::recovery_disabled!());
    self.id.dynamic_field_mut(RecoverySlot())
}

fun recovery(self: &ACL): &DelayedAction<SuperAdminRecovery, address> {
    self.id.dynamic_field(RecoverySlot())
}

/// Whether the enrolled signer's successor has confirmed, or still can. An expired nomination does
/// not count: nobody could clear it once the root and the enrolled signer are both lost.
fun is_recovery_pending(self: &ACL, clock: &Clock): bool {
    if (self.recovery_authority().is_none()) return false;
    if (self.recovery().pending().is_some()) return true;
    if (!self.id.has_dynamic_field(NominationSlot<SuperAdminRecovery>())) return false;

    let nomination: &Nomination = self.id.dynamic_field(NominationSlot<SuperAdminRecovery>());
    clock.timestamp_ms() < nomination.expires_at_ms
}

/// Drops the recovery in progress, confirmed or not; aborts when there is none.
fun cancel_recovery(self: &mut ACL) {
    assert!(self.recovery_authority().is_some(), blast_admin::errors::recovery_disabled!());
    if (self.clear_nomination<SuperAdminRecovery>().is_none()) self.recovery_mut().cancel();
}

/// Replaces the nomination on `Path` with one from the current root's term.
fun nominate<Path>(self: &mut ACL, nominee: address, clock: &Clock) {
    self.clear_nomination<Path>();
    let root_id = self.super_admin_cap_id;
    let expires_at_ms = clock.timestamp_ms() + NOMINATION_WINDOW_MS;

    self.id.add_dynamic_field(NominationSlot<Path>(), Nomination { root_id, nominee, expires_at_ms });

    blast_admin_events::signer_nominated<Path>(root_id, nominee, expires_at_ms);
}

// Earlier package versions can rotate the root without removing a nomination, so check its root.
fun is_nominee<Path>(self: &ACL, signer: address): bool {
    if (!self.id.has_dynamic_field(NominationSlot<Path>())) return false;

    let nomination: &Nomination = self.id.dynamic_field(NominationSlot<Path>());
    nomination.root_id == self.super_admin_cap_id && nomination.nominee == signer
}

/// Consumes the nomination that `is_nominee` matched, within its window.
fun confirm_nomination<Path>(self: &mut ACL, clock: &Clock) {
    let nomination = self.clear_nomination<Path>().destroy_some();
    assert!(
        clock.timestamp_ms() < nomination.expires_at_ms,
        blast_admin::errors::nomination_expired!(),
    );
}

fun clear_nomination<Path>(self: &mut ACL): Option<Nomination> {
    let nomination: Option<Nomination> =
        self.id.remove_dynamic_field_opt(NominationSlot<Path>());
    nomination.do_ref!(|value| {
        blast_admin_events::signer_nomination_removed<Path>(value.root_id, value.nominee);
    });

    nomination
}

fun clear_recovery(self: &mut ACL) {
    self.clear_nomination<RecoveryAuthority>();
    self.clear_nomination<SuperAdminRecovery>();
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
    self.clear_nomination<SuperAdminTransfer>();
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

fun is_restricted_admin(self: &ACL, admin_cap_id: ID): bool {
    self.id.has_dynamic_field(RestrictedAdminsSlot())
        && self.restricted_admins().contains(admin_cap_id)
}

fun restricted_admins(self: &ACL): &Table<ID, RestrictedAdmin> {
    self.id.dynamic_field(RestrictedAdminsSlot())
}

fun restricted_admins_mut(self: &mut ACL): &mut Table<ID, RestrictedAdmin> {
    self.id.dynamic_field_mut(RestrictedAdminsSlot())
}

fun set_restricted_holder(self: &mut ACL, admin_cap_id: ID, holder: Option<address>) {
    self.restricted_admins_mut()[admin_cap_id].holder = holder;
}

/// The roles of a live administrator of either kind.
fun roles(self: &ACL, admin_cap_id: ID): &VecSet<TypeName> {
    if (self.is_restricted_admin(admin_cap_id)) &self.restricted_admins()[admin_cap_id].roles
    else &self.admins[admin_cap_id]
}

fun roles_mut(self: &mut ACL, admin_cap_id: ID): &mut VecSet<TypeName> {
    if (self.is_restricted_admin(admin_cap_id)) {
        &mut self.restricted_admins_mut()[admin_cap_id].roles
    } else {
        &mut self.admins[admin_cap_id]
    }
}

/// Unregisters a live administrator of either kind and returns its roles.
fun remove_admin(self: &mut ACL, admin_cap_id: ID): VecSet<TypeName> {
    if (!self.is_restricted_admin(admin_cap_id)) return self.admins.remove(admin_cap_id);

    let RestrictedAdmin { holder: _, roles } = self.restricted_admins_mut().remove(admin_cap_id);
    roles
}

fun deposit_restricted_admin(
    self: &mut ACL,
    mut cap: RestrictedAdminCap,
    sender: address,
    recipient: address,
) {
    let admin_cap_id = cap.id.to_inner();
    cap.pending_transfer.fill(RestrictedAdminTransfer { sender, recipient });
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
    let roles = self.roles_mut(admin_cap_id);
    let role = type_name::with_defining_ids<Role>();
    assert!(!roles.contains(&role), blast_admin::errors::admin_role_already_granted!());
    assert!(
        roles.length() < MAX_ROLES_PER_ADMIN,
        blast_admin::errors::admin_role_capacity_reached!(),
    );

    roles.insert(role);

    blast_admin_events::admin_role_granted(admin_cap_id, role);
}

fun witness_for_role<Role>(self: &ACL, admin_cap_id: ID): AdminWitness<Role> {
    assert!(self.is_admin(admin_cap_id), blast_admin::errors::invalid_admin_cap!());
    assert!(
        self.roles(admin_cap_id).contains(&type_name::with_defining_ids<Role>()),
        blast_admin::errors::admin_role_not_granted!(),
    );

    AdminWitness()
}

fun destroy_cap(self: &mut ACL, id: UID) {
    let admin_cap_id = id.to_inner();
    let was_active = self.is_admin(admin_cap_id);
    let roles = if (was_active) self.remove_admin(admin_cap_id).into_keys() else vector[];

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

    self.recovery().pending()
}

#[test_only]
public fun has_recovery_fields_for_testing(self: &ACL): bool {
    self.id.has_dynamic_field(RecoverySlot())
        || self.id.has_dynamic_field(NominationSlot<RecoveryAuthority>())
        || self.id.has_dynamic_field(NominationSlot<SuperAdminRecovery>())
}

#[test_only]
/// The unconfirmed nominee on `Path`, even one left by an earlier root.
public fun nominee_for_testing<Path>(self: &ACL): Option<address> {
    if (!self.id.has_dynamic_field(NominationSlot<Path>())) return option::none();

    let nomination: &Nomination = self.id.dynamic_field(NominationSlot<Path>());
    option::some(nomination.nominee)
}

#[test_only]
public fun nomination_window_ms_for_testing(): u64 {
    NOMINATION_WINDOW_MS
}

#[test_only]
/// Models the original package starting the delay at nomination, without a confirmation.
public fun legacy_begin_super_admin_transfer_for_testing(
    self: &mut ACL,
    recipient: address,
    clock: &Clock,
) {
    self.super_admin_transfer.schedule(recipient, clock);
}

#[test_only]
/// Models the original package, which cancels only the delayed slot.
public fun legacy_cancel_super_admin_transfer_for_testing(self: &mut ACL) {
    self.super_admin_transfer.cancel();
}

#[test_only]
/// Models the original package changing the live root ID without knowing about recovery.
public fun legacy_rotation_for_testing(self: &mut ACL, ctx: &mut TxContext): SuperAdminCap {
    let root = SuperAdminCap { id: object::new(ctx) };
    self.super_admin_cap_id = object::id(&root);
    root
}

#[test_only]
/// Models the original package, which finds administrators only in `ACL.admins`.
public fun legacy_grant_role_for_testing<Role>(self: &mut ACL, admin_cap_id: ID) {
    assert!(self.admins.contains(admin_cap_id), blast_admin::errors::invalid_admin_cap!());
    self.add_role<Role>(admin_cap_id);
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

use fun dynamic_field::remove_opt as UID.remove_dynamic_field_opt;
