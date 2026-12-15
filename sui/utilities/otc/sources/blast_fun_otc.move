// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Fixed-rate escrow with a seller fee in the payment coin.
module blast_fun_otc::blast_fun_otc;

// === Public Types ===

/// Singleton shared at publication. The generation gates risk-taking across upgrades.
public struct Policy has key {
    id: UID,
    version: u64,
    fee_bps: u64,
    allowed_quotes: VecSet<String>,
}

/// Maker and taker terms are fixed for the lifetime of the escrow.
public struct Offer<phantom Offered, phantom Wanted> has key {
    id: UID,
    balance: Balance<Offered>,
    maker: address,
    taker: Option<address>,
    offered_amount: u64,
    wanted_amount: u64,
    min_fill: u64,
    expires_at_ms: u64,
    fee_bps: u64,
    fee_remainder: u64,
}

// === Private Initialization ===

fun init(ctx: &mut TxContext) {
    let mut allowed_quotes = vec_set::empty();
    allowed_quotes.insert(type_name::with_original_ids<SUI>().into_string());
    allowed_quotes.insert(ascii::string(NATIVE_USDC));

    transfer::share_object(Policy {
        id: object::new(ctx),
        version: VERSION,
        fee_bps: INITIAL_FEE_BPS,
        allowed_quotes,
    });
}

// === Public Functions ===

// Offers

/// Escrows the sender's coin for an allowed quote coin. Specify the full offered size
/// as the minimum for all-or-nothing execution. Expiry is exclusive, in Unix milliseconds.
public fun new<Offered, Wanted>(
    policy: &Policy,
    offered: Coin<Offered>,
    wanted_amount: u64,
    taker: Option<address>,
    min_fill: u64,
    expires_at_ms: u64,
    expected_fee_bps: u64,
    clock: &Clock,
    ctx: &mut TxContext,
): Offer<Offered, Wanted> {
    policy.assert_current();
    policy.assert_terms(expected_fee_bps, taker, expires_at_ms, clock);

    let offered_amount = offered.value();
    assert_amounts(offered_amount, wanted_amount, min_fill);

    let offered_type = type_name::with_original_ids<Offered>();
    let wanted_type = type_name::with_original_ids<Wanted>();
    assert!(offered_type != wanted_type, ESameCoin);
    policy.assert_quote_allowed(wanted_type);

    // Even when a carried fraction rounds up, every fill must pay the seller.
    assert!(min_fill.mul_div_ceil(wanted_amount, offered_amount) >= 2, EDust);

    let offer = Offer {
        id: object::new(ctx),
        balance: offered.into_balance(),
        maker: ctx.sender(),
        taker,
        offered_amount,
        wanted_amount,
        min_fill,
        expires_at_ms,
        fee_bps: expected_fee_bps,
        fee_remainder: 0,
    };

    event::emit(OfferCreated {
        offer_id: offer.id.to_inner(),
        offered_type,
        wanted_type,
        taker,
        offered_amount,
        wanted_amount,
        min_fill,
        expires_at_ms,
        fee_bps: expected_fee_bps,
    });

    offer
}


/// Publishes a new offer as top-level shared state.
public fun share<Offered, Wanted>(self: Offer<Offered, Wanted>) {
    transfer::share_object(self);
}


/// Pays the maker and Blast, returning the purchased coin. The payment coin caps the
/// buyer's spend. Each gross cost rounds up. Fees round down across the entire offer.
public fun take<Offered, Wanted>(
    self: &mut Offer<Offered, Wanted>,
    policy: &Policy,
    treasury: &Treasury,
    amount: u64,
    payment: &mut Coin<Wanted>,
    clock: &Clock,
    ctx: &mut TxContext,
): Coin<Offered> {
    policy.assert_current();
    policy.assert_quote_allowed(type_name::with_original_ids<Wanted>());
    self.assert_buyer(ctx.sender(), clock);

    let paid = self.fill_cost(amount);
    assert!(payment.value() >= paid, EInsufficientPayment);

    let fee = self.accrue_fee(paid);
    transfer::public_transfer(payment.split(paid - fee, ctx), self.maker);
    if (fee > 0) transfer::public_transfer(payment.split(fee, ctx), treasury.destination());

    let bought = self.balance.split(amount).into_coin(ctx);

    event::emit(OfferTaken { offer_id: self.id.to_inner(), amount, paid, fee });

    bought
}


/// Only the maker can delete the offer and recover its balance, including after
/// expiry or a policy cutover. A completed offer returns a zero coin.
public fun cancel<Offered, Wanted>(
    self: Offer<Offered, Wanted>,
    ctx: &mut TxContext,
): Coin<Offered> {
    assert!(self.maker == ctx.sender(), ENotMaker);

    let Offer { id, balance, .. } = self;
    let offer_id = id.to_inner();
    id.delete();
    let refund = balance.into_coin(ctx);

    event::emit(OfferCanceled { offer_id, refund: refund.value() });

    refund
}


// Administration

/// Changes eligibility for both new and outstanding offers. Makers can always cancel.
public fun set_quote_allowed<Quote>(
    self: &mut Policy,
    _: &AdminWitness<ListingAdmin>,
    allowed: bool,
) {
    self.assert_current();

    let quote = type_name::with_original_ids<Quote>();
    let name = quote.into_string();
    assert!(self.allowed_quotes.contains(&name) != allowed, EQuoteUnchanged);

    if (allowed) {
        assert!(self.allowed_quotes.length() < MAX_QUOTES, EQuoteLimit);
        assert!(name.length() <= MAX_QUOTE_BYTES, EQuoteTooLong);
        self.allowed_quotes.insert(name);
    } else {
        self.allowed_quotes.remove(&name);
    };

    event::emit(QuoteAllowed { quote, allowed });
}


/// Changes only future offers. Requires the shared Blast ACL's fee role.
public fun set_fee_bps(self: &mut Policy, _: &AdminWitness<FeeAdmin>, fee_bps: u64) {
    self.assert_current();
    assert!(fee_bps <= MAX_FEE_BPS, EFeeTooHigh);

    let previous_bps = self.fee_bps;
    assert!(previous_bps != fee_bps, EFeeUnchanged);

    self.fee_bps = fee_bps;

    event::emit(FeeChanged { previous_bps, fee_bps });
}


// === Private Functions ===

fun assert_current(self: &Policy) {
    assert!(self.version == VERSION, EWrongVersion);
}


fun assert_quote_allowed(self: &Policy, quote: TypeName) {
    assert!(self.allowed_quotes.contains(&quote.into_string()), EUnsupportedPayment);
}


fun assert_terms(
    self: &Policy,
    expected_fee_bps: u64,
    taker: Option<address>,
    expires_at_ms: u64,
    clock: &Clock,
) {
    assert!(taker.is_none_or!(|buyer| *buyer != @0x0), EInvalidTaker);
    assert!(clock.timestamp_ms() < expires_at_ms, EExpired);
    assert!(expected_fee_bps == self.fee_bps, EFeeChanged);
}


fun assert_amounts(offered: u64, wanted: u64, minimum: u64) {
    assert!(offered > 0, EZeroOffered);
    assert!(wanted > 0, EZeroWanted);
    assert!(minimum > 0 && minimum <= offered, EInvalidMinimum);
}


fun assert_buyer<Offered, Wanted>(
    self: &Offer<Offered, Wanted>,
    buyer: address,
    clock: &Clock,
) {
    assert!(self.taker.is_none_or!(|taker| *taker == buyer), ENotTaker);
    assert!(clock.timestamp_ms() < self.expires_at_ms, EExpired);
}


fun fill_cost<Offered, Wanted>(self: &Offer<Offered, Wanted>, amount: u64): u64 {
    let available = self.balance.value();
    assert!(amount > 0, EZeroAmount);
    assert!(amount <= available, EAmountExceedsBalance);

    let remaining = available - amount;
    assert!(amount >= self.min_fill, EBelowMinimum);
    assert!(remaining == 0 || remaining >= self.min_fill, ERemainderTooSmall);

    amount.mul_div_ceil(self.wanted_amount, self.offered_amount)
}


// Carry only the fraction. Gross across many rounded fills may exceed u64.
fun accrue_fee<Offered, Wanted>(self: &mut Offer<Offered, Wanted>, paid: u64): u64 {
    let numerator = (paid as u128) * (self.fee_bps as u128) + (self.fee_remainder as u128);
    self.fee_remainder = (numerator % BPS) as u64;

    (numerator / BPS) as u64
}


// === Test-Only Functions ===

#[test_only]
public fun fill_allowlist_for_testing(self: &mut Policy) {
    while (self.allowed_quotes.length() < MAX_QUOTES) {
        let index = self.allowed_quotes.length() as u8;
        self.allowed_quotes.insert(ascii::string(vector[index]));
    }
}


#[test_only]
public fun quote_allowed_fields(self: &QuoteAllowed): (TypeName, bool) {
    (self.quote, self.allowed)
}


#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}


#[test_only]
public fun advance_for_testing(self: &mut Policy) {
    self.version = self.version + 1;
}


#[test_only]
public fun offer_created_fields(
    self: &OfferCreated,
): (ID, TypeName, TypeName, Option<address>, u64, u64, u64, u64, u64) {
    (
        self.offer_id,
        self.offered_type,
        self.wanted_type,
        self.taker,
        self.offered_amount,
        self.wanted_amount,
        self.min_fill,
        self.expires_at_ms,
        self.fee_bps,
    )
}


#[test_only]
public fun offer_taken_fields(self: &OfferTaken): (ID, u64, u64, u64) {
    (self.offer_id, self.amount, self.paid, self.fee)
}


#[test_only]
public fun offer_canceled_fields(self: &OfferCanceled): (ID, u64) {
    (self.offer_id, self.refund)
}


#[test_only]
public fun fee_changed_fields(self: &FeeChanged): (u64, u64) {
    (self.previous_bps, self.fee_bps)
}


// === Events ===

/// Exact quote type and its new eligibility.
public struct QuoteAllowed has copy, drop {
    quote: TypeName,
    allowed: bool,
}

/// Change in the fee applied to new offers.
public struct FeeChanged has copy, drop {
    previous_bps: u64,
    fee_bps: u64,
}

/// The sender escrowed an offer with these terms.
public struct OfferCreated has copy, drop {
    offer_id: ID,
    offered_type: TypeName,
    wanted_type: TypeName,
    taker: Option<address>,
    offered_amount: u64,
    wanted_amount: u64,
    min_fill: u64,
    expires_at_ms: u64,
    fee_bps: u64,
}

/// Buyer paid the gross amount, of which Blast received the fee.
public struct OfferTaken has copy, drop {
    offer_id: ID,
    amount: u64,
    paid: u64,
    fee: u64,
}

/// Maker deleted the offer and recovered the remaining escrow.
public struct OfferCanceled has copy, drop {
    offer_id: ID,
    refund: u64,
}

// === Constants ===

const VERSION: u64 = 1;

const INITIAL_FEE_BPS: u64 = 50;

const MAX_FEE_BPS: u64 = 100;

const BPS: u128 = 10_000;

// Bound the serialized allowlist to roughly 32 KiB.
const MAX_QUOTES: u64 = 64;

const MAX_QUOTE_BYTES: u64 = 512;

const NATIVE_USDC: vector<u8> = b"dba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC";

// === Errors ===

#[error(code = 0)]
const EInvalidTaker: vector<u8> = b"Taker must not be the zero address.";

#[error(code = 1)]
const EExpired: vector<u8> = b"Offer must expire in the future.";

#[error(code = 2)]
const EFeeChanged: vector<u8> = b"Fee differs from the rate approved by the maker.";

#[error(code = 3)]
const EZeroOffered: vector<u8> = b"Offered amount must be positive.";

#[error(code = 4)]
const EZeroWanted: vector<u8> = b"Wanted amount must be positive.";

#[error(code = 5)]
const EInvalidMinimum: vector<u8> = b"Minimum fill must be positive and at most the offered amount.";

#[error(code = 6)]
const ESameCoin: vector<u8> = b"Offered and wanted types must differ.";

#[error(code = 7)]
const EUnsupportedPayment: vector<u8> = b"Payment must be an allowed quote coin.";

#[error(code = 8)]
const EDust: vector<u8> = b"Minimum fill must cost at least two payment units.";

#[error(code = 9)]
const ENotTaker: vector<u8> = b"Only the named taker may fill this offer.";

#[error(code = 10)]
const EZeroAmount: vector<u8> = b"Fill amount must be positive.";

#[error(code = 11)]
const EAmountExceedsBalance: vector<u8> = b"Fill exceeds remaining escrow.";

#[error(code = 12)]
const EBelowMinimum: vector<u8> = b"Fill is below the maker's minimum.";

#[error(code = 13)]
const ERemainderTooSmall: vector<u8> = b"Fill would leave less than the minimum.";

#[error(code = 14)]
const EInsufficientPayment: vector<u8> = b"Payment cannot cover this fill.";

#[error(code = 15)]
const ENotMaker: vector<u8> = b"Only the maker can cancel.";

#[error(code = 16)]
const EFeeTooHigh: vector<u8> = b"Fee cannot exceed 100 basis points.";

#[error(code = 17)]
const EFeeUnchanged: vector<u8> = b"Fee must change.";

#[error(code = 18)]
const EWrongVersion: vector<u8> = b"Policy requires another package version.";

#[error(code = 19)]
const EQuoteUnchanged: vector<u8> = b"Quote eligibility must change.";

#[error(code = 20)]
const EQuoteLimit: vector<u8> = b"Quote allowlist is full.";

#[error(code = 21)]
const EQuoteTooLong: vector<u8> = b"Quote type name exceeds the size limit.";

// === Imports ===

use blast_admin::blast_acl::AdminWitness;

use blast_core::{blast_domain::{FeeAdmin, ListingAdmin}, blast_treasury::Treasury};

use std::ascii::{Self, String};

use std::type_name::{Self, TypeName};

use sui::{balance::Balance, clock::Clock, coin::Coin, event, sui::SUI, vec_set::{Self, VecSet}};
