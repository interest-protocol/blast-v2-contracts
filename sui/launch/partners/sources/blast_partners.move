// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the partner's abort location.
#[allow(lint(abort_without_constant))]
/// Blast partner codes, shared by every Blast product.
///
/// A partner is one deal: it is paid a share of the fees Blast charges on the flow
/// that names it, when the product settles them. Boosts settles in each trade's
/// transaction. Launches, presales and vaults hold their fees until anyone calls their
/// payout. A company holds one `PartnerCap` for all its deals, each a separate partner
/// with its own share.
/// Blast's partner administrator registers partners, proposes each one's share, and
/// nominates the cap that manages each one; the cap's holder sets where each of its
/// partners is paid. A nominated cap manages nothing until the holder Blast named
/// confirms it by presenting the cap in a transaction it signs, so a partner is never
/// bound to a cap that does not exist or that another party holds.
///
/// The initial share applies at registration and the first cap once confirmed. A later
/// share or cap applies only when someone applies it, no sooner than
/// `PARTNER_CHANGE_DELAY_MS` after it was proposed or confirmed. That delay is fixed:
/// this module never changes it. An applied share reprices every unsettled fee across
/// products, including fees earned under the previous share.
/// The recipient the cap holder sets applies at once to future settlements.
///
/// Products call `pay` or `credit_partner` with Blast's own fee. Both emit
/// `PartnerPaid` for what the partner received; the product records the settlement
/// and the amount in its own event. Share and cap lifecycle events come from
/// `blast_admin::delayed`, keyed by `ShareKey` and `CapKey` and owned by the partner.
///
/// Compatible upgrades keep this package replaceable and no call checks a version or a
/// pause, so every published version of a function stays callable. Version 1 of `register`
/// and `schedule_cap` still bind a cap without confirmation, under `PartnerAdmin` only.
module blast_partners::blast_partners;

// === Public Types ===

/// The one administrator role in the shared Blast ACL: register partners, propose or
/// cancel shares, and nominate or cancel managing caps.
public struct PartnerAdmin()

/// One Blast partner. Shared, and read by immutable reference on every trade that names it. It has
/// no destroy: launches, presales, and vaults bind its ID for good and pay Blast's held fees only
/// with it, so deleting it would strand those fees. A zero share switches it off instead.
public struct Partner has key {
    id: UID,
    /// Where the partner's share is sent; set by the live cap's holder.
    recipient: address,
    /// The partner's share of Blast's fee on each trade, in basis points.
    share_bps: Delayed<ShareKey, u64>,
    /// The only cap that may set `recipient`; one cap may manage many partners. It holds the
    /// zero ID, which no cap can have, under a zero delay until the first cap is confirmed.
    cap_id: Delayed<CapKey, ID>,
}

/// Keys a partner share's delayed lifecycle.
public struct ShareKey() has copy, drop, store;

/// Keys a partner managing cap's delayed lifecycle.
public struct CapKey() has copy, drop, store;

/// The cap Blast expects to manage a partner and the only address that may confirm it, stored
/// under the partner until confirmed, replaced or cancelled.
public struct CapNomination has copy, drop, store {
    cap_id: ID,
    holder: address,
}

/// Keys a partner's one open `CapNomination`, a dynamic field of the partner.
public struct CapNominationKey() has copy, drop, store;

/// A company's authority over the recipient of every partner bound to it.
public struct PartnerCap has key, store {
    id: UID,
}

/// A non-transferable, single-use balance delivered to the payee. Only its owner can redeem it: an
/// account by signing, an object through its own module. Failure to receive the regulated coin
/// leaves the credit intact.
public struct PayoutCredit<phantom Asset> has key {
    id: UID,
    balance: Balance<Asset>,
}

// === Public Functions ===

/// Delivers a positive balance without creating a Coin in a multi-payee transaction. `recipient`
/// must be an account that can sign, which redeems with `withdraw_credit`, or an object whose own
/// module calls `receive_credit`. The chain cannot tell the two apart, so any other address
/// strands the credit.
public fun credit<Asset>(balance: Balance<Asset>, recipient: address, ctx: &mut TxContext) {
    if (balance.value() == 0) return balance.destroy_zero();

    assert!(recipient != @0x0, blast_partners::errors::invalid_recipient!());

    transfer::transfer(PayoutCredit { id: object::new(ctx), balance }, recipient);
}

/// Redeems a credit its owner signs for and returns the coin to the transaction. Aborts while the
/// owner is denied the asset or its issuer has paused it, leaving the credit with the owner.
public fun withdraw_credit<Asset>(
    self: PayoutCredit<Asset>,
    deny_list: &DenyList,
    ctx: &mut TxContext,
): Coin<Asset> {
    assert_can_receive<Asset>(ctx.sender(), deny_list, ctx);

    self.into_balance().into_coin(ctx)
}

/// Redeems every credit in `receiving`, all sent to the object that owns `parent`, and returns their
/// sum as one coin to that object's module; an empty vector returns a zero coin. Only a module that
/// lends its object's UID can call this, so that module decides who may redeem and where the coin
/// goes. Applies the checks of `withdraw_credit` once, to the parent's address.
public fun receive_credit<Asset>(
    parent: &mut UID,
    receiving: vector<Receiving<PayoutCredit<Asset>>>,
    deny_list: &DenyList,
    ctx: &mut TxContext,
): Coin<Asset> {
    assert_can_receive<Asset>(parent.to_address(), deny_list, ctx);

    receiving
        .fold!(balance::zero<Asset>(), |mut total, credit| {
            total.join(transfer::receive(parent, credit).into_balance());
            total
        })
        .into_coin(ctx)
}

/// `pay` for an asset whose issuer may deny the recipient: sends the share as a `PayoutCredit`
/// instead of a coin, under the same rounding and the same applied share.
public fun credit_partner<Asset>(self: &Partner, fee: &mut Balance<Asset>, ctx: &mut TxContext): u64 {
    let amount = fee.value().mul_div(self.share_bps.value(), BASIS_POINTS);

    if (amount > 0) {
        credit(fee.split(amount), self.recipient, ctx);

        event::emit(PartnerPaid<Asset> { partner_id: self.id.to_inner(), amount });
    };

    amount
}

/// Mints a cap. It controls nothing until Blast nominates it for a partner and its holder
/// confirms, so anyone may mint one, a company included.
public fun new_cap(ctx: &mut TxContext): PartnerCap {
    PartnerCap { id: object::new(ctx) }
}

/// Deprecated: always aborts. Version 1 bound the cap here without its holder's confirmation, so
/// a transaction written for it must name the holder instead of silently changing meaning.
#[deprecated(note = b"Use `register_with_holder`, which names the address that confirms the cap.")]
public fun register(
    _: &AdminWitness<PartnerAdmin>,
    _: ID,
    _: address,
    _: u64,
    _: &mut TxContext,
) {
    abort blast_partners::errors::deprecated_function!()
}

/// Registers and shares a partner with its share and recipient in force immediately, so it
/// earns at once, and nominates the cap `cap_id`. No cap manages the partner until `holder`
/// confirms with `confirm_cap`; a wrong nomination is replaced with `nominate_cap`, without a delay.
/// Both `cap_id` and `holder` must be nonzero.
/// `recipient` must be an account that can sign, or an object whose own module calls
/// `receive_credit` for Quote payouts and receives the other coins.
public fun register_with_holder(
    _: &AdminWitness<PartnerAdmin>,
    cap_id: ID,
    holder: address,
    recipient: address,
    share_bps: u64,
    ctx: &mut TxContext,
) {
    assert!(recipient != @0x0, blast_partners::errors::invalid_recipient!());
    assert!(share_bps <= MAX_SHARE_BPS, blast_partners::errors::share_above_max!());
    assert_valid_nomination(cap_id, holder);

    let mut partner = new(recipient, share_bps, ctx);

    partner.open_nomination(cap_id, holder);
    partner.emit_updated();

    transfer::share_object(partner);
}

/// Proposes `share_bps` as the partner's share, applicable by anyone after the fixed
/// delay. A different proposal replaces a pending one and restarts the full delay;
/// `cancel_share` discards one, even after its delay has elapsed. Proposing the
/// applied or the pending share aborts.
public fun schedule_share(
    self: &mut Partner,
    _: &AdminWitness<PartnerAdmin>,
    share_bps: u64,
    clock: &Clock,
) {
    assert!(share_bps <= MAX_SHARE_BPS, blast_partners::errors::share_above_max!());
    assert!(
        !self.share_bps.pending().is_some_and!(|proposal| proposal.value() == share_bps),
        blast_partners::errors::unchanged!(),
    );

    self.share_bps.schedule_value(share_bps, clock);
}

/// Reprices every unclaimed balance, including fees earned before this change.
/// Applies the proposed share once its delay has elapsed. Anyone may call, the partner included.
public fun apply_share(self: &mut Partner, clock: &Clock) {
    self.share_bps.apply(clock);
}

/// Discards the proposed share, even a ready one, keeping the applied share.
public fun cancel_share(self: &mut Partner, _: &AdminWitness<PartnerAdmin>) {
    self.share_bps.cancel();
}

/// Deprecated: always aborts. Version 1 proposed the cap here without its holder's confirmation.
#[deprecated(note = b"Use `nominate_cap`, which names the address that confirms the cap.")]
public fun schedule_cap(
    _: &mut Partner,
    _: &AdminWitness<PartnerAdmin>,
    _: ID,
    _: &Clock,
) {
    abort blast_partners::errors::deprecated_function!()
}

/// Nominates the cap `cap_id`, which `holder` must confirm, to manage the partner: to correct
/// a first nomination or to replace a lost or stolen cap. The applied cap keeps working until the
/// new one is confirmed and applied. It replaces an open nomination and cancels a confirmed cap
/// that waits to be applied, even a ready one. Nominating the applied or the confirmed cap, or
/// repeating the open nomination, aborts. Both `cap_id` and `holder` must be nonzero.
public fun nominate_cap(
    self: &mut Partner,
    _: &AdminWitness<PartnerAdmin>,
    cap_id: ID,
    holder: address,
) {
    assert_valid_nomination(cap_id, holder);

    let pending_cap = self.cap_id.pending();
    assert!(
        cap_id != self.cap_id.value()
            && !pending_cap.is_some_and!(|proposal| proposal.value() == cap_id)
            && !self.cap_nomination().contains(&CapNomination { cap_id, holder }),
        blast_partners::errors::unchanged!(),
    );

    self.close_nomination();
    if (pending_cap.is_some()) self.cap_id.cancel();

    self.open_nomination(cap_id, holder);
}

/// Confirms the nominated cap: the nominated holder signs the transaction and presents the cap,
/// which proves that it exists and that the holder controls it. A partner's first cap manages it
/// at once. A replacement is proposed here, and anyone may apply it with `apply_cap` after the
/// fixed delay.
public fun confirm_cap(
    self: &mut Partner,
    cap: &PartnerCap,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    let nomination = self.cap_nomination();
    assert!(nomination.is_some(), blast_partners::errors::no_cap_nomination!());

    let CapNomination { cap_id, holder } = nomination.destroy_some();
    assert!(cap.id.to_inner() == cap_id, blast_partners::errors::not_nominated_cap!());
    assert!(ctx.sender() == holder, blast_partners::errors::not_nominated_holder!());

    let _: CapNomination = dynamic_field::remove(&mut self.id, CapNominationKey());

    if (self.awaits_first_cap()) {
        self.cap_id.schedule(cap_id, PARTNER_CHANGE_DELAY_MS, clock);
        self.cap_id.apply(clock);
    } else {
        self.cap_id.schedule_value(cap_id, clock);
    };

    event::emit(CapConfirmed { partner_id: self.id.to_inner(), cap_id, holder });
}

/// Applies the confirmed managing cap once its delay has elapsed. Anyone may call.
public fun apply_cap(self: &mut Partner, clock: &Clock) {
    self.cap_id.apply(clock);
}

/// Discards the open nomination and the confirmed cap that waits to be applied, even a ready
/// one, keeping the applied cap. Aborts when there is neither.
public fun cancel_cap(self: &mut Partner, _: &AdminWitness<PartnerAdmin>) {
    let had_nomination = self.close_nomination();
    if (had_nomination && self.cap_id.pending().is_none()) return;

    self.cap_id.cancel();
}

/// Sets where the partner is paid, at once. Only the applied cap may. `recipient` must be an
/// account that can sign, or an object whose own module calls `receive_credit` for Quote payouts
/// and receives the other coins; at any other address the payouts are lost.
public fun set_recipient(self: &mut Partner, cap: &PartnerCap, recipient: address) {
    assert!(cap.id.to_inner() == self.cap_id.value(), blast_partners::errors::not_live_cap!());
    assert!(recipient != @0x0, blast_partners::errors::invalid_recipient!());
    assert!(recipient != self.recipient, blast_partners::errors::unchanged!());

    self.recipient = recipient;

    self.emit_updated();
}

/// Destroys a cap, live or not.
public fun destroy_cap(cap: PartnerCap) {
    let PartnerCap { id } = cap;
    id.delete();
}

/// Transfers the partner its applied share of `fee` (the Blast fee being settled) as a
/// coin, emits `PartnerPaid`, and returns the amount sent. Nothing is sent or emitted while
/// the share is zero. `fee` keeps the rest. Anyone calling it pays the partner from their
/// own balance.
///
/// Each call rounds down on the balance it is given, and the remainder stays with Blast. A
/// fee settled in several calls can therefore pay less than the same fee settled in one, by
/// under one atomic unit per extra call and asset. This is the intended rule: a partner is owed
/// the sum of the rounded payouts, not the rounded share of the total.
public fun pay<T>(self: &Partner, fee: &mut Balance<T>, ctx: &mut TxContext): u64 {
    let amount = fee.value().mul_div(self.share_bps.value(), BASIS_POINTS);

    if (amount > 0) {
        transfer::public_transfer(fee.split(amount).into_coin(ctx), self.recipient);
        event::emit(PartnerPaid<T> { partner_id: self.id.to_inner(), amount });
    };

    amount
}

/// The fixed delay every change Blast makes to a partner waits. Products use it
/// for their own delay, such as how long a partner they remove stays accepted.
public fun delay_ms(): u64 {
    PARTNER_CHANGE_DELAY_MS
}

/// The largest share of Blast's fee one partner may earn, in basis points: 8,000.
public fun max_share_bps(): u64 {
    MAX_SHARE_BPS
}

/// Where the partner's share is sent now.
public fun recipient(self: &Partner): address {
    self.recipient
}

/// The applied share of Blast's fee, in basis points; `pay` uses it.
public fun share_bps(self: &Partner): u64 {
    self.share_bps.value()
}

/// The proposed share with its ready time, if any. It changes nothing until applied.
public fun pending_share_bps(self: &Partner): Option<Proposal<u64>> {
    self.share_bps.pending()
}

/// Whether `apply_share` would succeed now: a share is proposed, its ready time has passed, and
/// the fixed delay still fits in a Unix millisecond timestamp.
public fun is_share_ready(self: &Partner, clock: &Clock): bool {
    self.share_bps.is_ready(clock)
}

/// The ID of the applied cap, the only one that may set the recipient; the zero ID while the
/// partner awaits its first confirmation.
public fun cap_id(self: &Partner): ID {
    self.cap_id.value()
}

/// The cap awaiting its holder's confirmation, if any. It changes nothing until confirmed.
public fun cap_nomination(self: &Partner): Option<CapNomination> {
    if (!dynamic_field::exists(&self.id, CapNominationKey())) return option::none();

    option::some(*dynamic_field::borrow(&self.id, CapNominationKey()))
}

/// The nominated cap's ID.
public fun nominated_cap_id(self: &CapNomination): ID {
    self.cap_id
}

/// The only address that may confirm the nominated cap.
public fun nominated_holder(self: &CapNomination): address {
    self.holder
}

/// The confirmed managing cap's ID with its ready time, if any. It changes nothing until applied.
public fun pending_cap_id(self: &Partner): Option<Proposal<ID>> {
    self.cap_id.pending()
}

/// Whether `apply_cap` would succeed now: a cap is confirmed, its ready time has passed, and the
/// fixed delay still fits in a Unix millisecond timestamp.
public fun is_cap_ready(self: &Partner, clock: &Clock): bool {
    self.cap_id.is_ready(clock)
}

// === Private Functions ===

/// Aborts unless `owner` may receive the asset. Runs before a credit is released because a later
/// command may spend the coin without sending it to the owner. The deprecated
/// `coin::deny_list_contains` stays: it alone reads the legacy list, which still holds the
/// restrictions of coins whose issuers have yet to migrate their deny cap.
#[allow(deprecated_usage)]
fun assert_can_receive<Asset>(owner: address, deny_list: &DenyList, ctx: &TxContext) {
    assert!(
        !coin::deny_list_contains<Asset>(deny_list, owner)
            && !coin::deny_list_v2_contains_next_epoch<Asset>(deny_list, owner)
            && !coin::deny_list_v2_is_global_pause_enabled_next_epoch<Asset>(deny_list)
            && !coin::deny_list_v2_contains_current_epoch<Asset>(deny_list, owner, ctx)
            && !coin::deny_list_v2_is_global_pause_enabled_current_epoch<Asset>(deny_list, ctx),
        blast_partners::errors::withdrawal_restricted!(),
    );
}

fun into_balance<Asset>(self: PayoutCredit<Asset>): Balance<Asset> {
    let PayoutCredit { id, balance } = self;
    id.delete();

    balance
}

/// A partner with `share_bps` applied at once under the fixed delay and no managing cap yet.
fun new(recipient: address, share_bps: u64, ctx: &mut TxContext): Partner {
    let id = object::new(ctx);

    Partner {
        recipient,
        share_bps: delayed::new(ShareKey(), &id, share_bps, PARTNER_CHANGE_DELAY_MS),
        cap_id: delayed::new(CapKey(), &id, object::id_from_address(@0x0), 0),
        id,
    }
}

/// Whether no cap was ever applied. Only the first confirmation raises the cap delay from zero,
/// and nothing lowers it again.
fun awaits_first_cap(self: &Partner): bool {
    self.cap_id.delay_ms() == 0
}

fun assert_valid_nomination(cap_id: ID, holder: address) {
    assert!(cap_id != object::id_from_address(@0x0), blast_partners::errors::invalid_cap_id!());
    assert!(holder != @0x0, blast_partners::errors::invalid_holder!());
}

fun open_nomination(self: &mut Partner, cap_id: ID, holder: address) {
    dynamic_field::add(&mut self.id, CapNominationKey(), CapNomination { cap_id, holder });

    event::emit(CapNominated { partner_id: self.id.to_inner(), cap_id, holder });
}

/// Discards the open nomination, if any, and returns whether there was one.
fun close_nomination(self: &mut Partner): bool {
    let nomination = self.cap_nomination();
    if (nomination.is_none()) return false;

    let CapNomination { cap_id, holder } = dynamic_field::remove(&mut self.id, CapNominationKey());

    event::emit(CapNominationCancelled { partner_id: self.id.to_inner(), cap_id, holder });

    true
}

fun emit_updated(self: &Partner) {
    event::emit(PartnerUpdated { partner_id: self.id.to_inner(), recipient: self.recipient });
}

// === Test-Only Functions ===

#[test_only]
public fun credit_value<Asset>(self: &PayoutCredit<Asset>): u64 {
    self.balance.value()
}

#[test_only]
/// A partner whose share is already in force, for products' own tests.
public fun new_for_testing(recipient: address, share_bps: u64, ctx: &mut TxContext): Partner {
    new(recipient, share_bps, ctx)
}

#[test_only]
/// A partner whose applied share is `before`, with `after` proposed at `clock` and
/// ready after the fixed delay, for products' own tests.
public fun new_scheduled_for_testing(
    recipient: address,
    before: u64,
    after: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Partner {
    let mut partner = new_for_testing(recipient, before, ctx);
    partner.share_bps.schedule_value(after, clock);
    partner
}

#[test_only]
/// What version one's `schedule_cap` does; its published bytecode stays callable.
public fun schedule_cap_as_version_one_for_testing(self: &mut Partner, cap_id: ID, clock: &Clock) {
    self.cap_id.schedule_value(cap_id, clock);
}

#[test_only]
public fun partner_paid_fields<T>(self: &PartnerPaid<T>): (ID, u64) {
    (self.partner_id, self.amount)
}

#[test_only]
public fun cap_nominated_fields(self: &CapNominated): (ID, ID, address) {
    (self.partner_id, self.cap_id, self.holder)
}

#[test_only]
public fun cap_nomination_cancelled_fields(self: &CapNominationCancelled): (ID, ID, address) {
    (self.partner_id, self.cap_id, self.holder)
}

#[test_only]
public fun cap_confirmed_fields(self: &CapConfirmed): (ID, ID, address) {
    (self.partner_id, self.cap_id, self.holder)
}

#[test_only]
public fun partner_updated_fields(self: &PartnerUpdated): (ID, address) {
    (self.partner_id, self.recipient)
}

// === Events ===

/// Emitted at registration and on every recipient change: the partner's recipient.
/// Its share and cap events are `blast_admin::delayed`'s, owned by `partner_id`.
public struct PartnerUpdated has copy, drop {
    partner_id: ID,
    recipient: address,
}

/// Emitted at registration and on every later nomination: `holder` may confirm `cap_id`.
public struct CapNominated has copy, drop {
    partner_id: ID,
    cap_id: ID,
    holder: address,
}

/// Emitted when a nomination is replaced or cancelled before its confirmation.
public struct CapNominationCancelled has copy, drop {
    partner_id: ID,
    cap_id: ID,
    holder: address,
}

/// Emitted when `holder` presented the nominated cap. The `blast_admin::delayed` events beside it
/// say whether the cap applied at once or waits the fixed delay.
public struct CapConfirmed has copy, drop {
    partner_id: ID,
    cap_id: ID,
    holder: address,
}

/// Emitted whenever a partner is paid: `amount` of `T` sent to its recipient.
public struct PartnerPaid<phantom T> has copy, drop {
    partner_id: ID,
    amount: u64,
}

// === Constants ===

/// The fixed delay before a share or a cap Blast proposes can apply, and how long a partner a
/// `partner_list::PartnerList` removes stays accepted.
const PARTNER_CHANGE_DELAY_MS: u64 = 7 * 24 * 60 * 60 * 1_000;

/// The largest share of Blast's fee one partner may earn: 80%.
const MAX_SHARE_BPS: u64 = 8_000;

/// Basis points in one whole.
const BASIS_POINTS: u64 = 10_000;

// === Imports ===

use blast_admin::{blast_acl::AdminWitness, delayed::{Self, Delayed, Proposal}};

use sui::{
    balance::{Self, Balance},
    clock::Clock,
    coin::{Self, Coin},
    deny_list::DenyList,
    dynamic_field,
    event,
    transfer::Receiving
};
