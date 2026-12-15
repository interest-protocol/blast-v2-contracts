// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros expand to numeric literals.
#[allow(lint(abort_without_constant))]
/// Irreversible community funding for a second market. The original LP never moves.
/// The worker takes custody of the operating budget and performs the bridge off chain.
module blast_expansion::blast_expansion;

// === Public Types ===

/// One deployment-wide authority to set terms for future campaigns.
public struct AdminCap has key { id: UID }

/// Single-use authority delivered to the campaign's worker at opening.
public struct WorkerCap has key { id: UID, campaign: ID }

/// Independent single-use authority to certify completion and pay the service fee.
public struct VerifierCap has key { id: UID, campaign: ID }

/// The singleton owns active routes and permanent campaign and destination claims.
public struct Registry has key { id: UID }

public struct RouteKey(u16) has copy, drop, store;

public struct Route has copy, drop, store {
    payment: TypeName,
    terms: Terms,
}

/// One campaign per original coin and destination, even when payment terms change.
public struct CampaignKey<phantom Meme>(u16) has copy, drop, store;

public struct TokenKey(u16, address) has copy, drop, store;

/// The payment type is fixed at opening. Only the unpaid fee remains after dispatch.
public struct Campaign<phantom Meme, phantom Payment> has key {
    id: UID,
    vault: ID,
    terms: Terms,
    funds: Balance<Payment>,
    state: State,
}

public enum State has store, drop {
    Funding,
    Dispatched,
    Settled { token: address, pool: address, evidence: vector<u8> },
}

// === Private Initialization ===

fun init(ctx: &mut TxContext) {
    transfer::transfer(AdminCap { id: object::new(ctx) }, ctx.sender());
    transfer::share_object(Registry { id: object::new(ctx) });
}

// === Public Functions ===

/// Create or replace one destination's terms. Payment is the exact Sui coin type.
/// Trading capital and the service fee can each be zero. All amounts use payment atoms.
public fun set_route<Payment>(
    self: &mut Registry,
    _: &AdminCap,
    chain: u16,
    quote_token: address,
    minimum: u64,
    liquidity: u64,
    trading: u64,
    service_fee: u64,
    worker: address,
    verifier: address,
    treasury: address,
) {
    let payment = type_name::with_original_ids<Payment>();
    assert!(!payment.is_primitive(), blast_expansion::errors::wrong_payment!());
    let terms = blast_routes::new(
        chain, quote_token, minimum, liquidity, trading, service_fee, worker, verifier, treasury,
    );
    let route = Route { payment, terms };
    let key = RouteKey(chain);
    if (df::exists(&self.id, key)) {
        let active = df::borrow_mut<_, Route>(&mut self.id, key);
        assert!(*active != route, blast_expansion::errors::unchanged_route!());
        *active = route;
    } else {
        df::add(&mut self.id, key, route);
    };

    events::route_configured<Payment>(terms);
}

/// The admin admits each migrated coin separately after verifying destination support.
/// Sharing and delivery are mandatory so the opener cannot keep the campaign or its caps.
public fun open<Meme, Quote, Payment>(
    self: &mut Registry,
    _: &AdminCap,
    vault: &Vault<Meme, Quote>,
    chain: u16,
    ctx: &mut TxContext,
) {
    let key = RouteKey(chain);
    assert!(df::exists(&self.id, key), blast_expansion::errors::missing_route!());
    let route = df::borrow<_, Route>(&self.id, key);
    assert!(route.payment == type_name::with_original_ids<Payment>(), blast_expansion::errors::wrong_payment!());
    let terms = route.terms;
    let claim = CampaignKey<Meme>(chain);
    assert!(!derived_object::exists(&self.id, claim), blast_expansion::errors::already_opened!());

    let id = derived_object::claim(&mut self.id, claim);
    let campaign = id.to_inner();
    transfer::share_object(Campaign<Meme, Payment> {
        id,
        vault: object::id(vault),
        terms,
        funds: sui::balance::zero(),
        state: State::Funding,
    });
    transfer::transfer(WorkerCap { id: object::new(ctx), campaign }, terms.worker());
    transfer::transfer(VerifierCap { id: object::new(ctx), campaign }, terms.verifier());

    events::opened<Meme, Payment>(campaign, object::id(vault), vault.pool_id(), chain);
}

/// Donate exactly this coin. Only a final contribution may be below the minimum.
public fun donate<Meme, Payment>(self: &mut Campaign<Meme, Payment>, payment: Coin<Payment>) {
    assert!(&self.state == &State::Funding, blast_expansion::errors::closed!());
    let previous = self.funds.value();
    let remaining = self.terms.target() - previous;
    assert!(remaining > 0, blast_expansion::errors::closed!());
    let amount = payment.value();
    assert!(
        amount <= remaining && (amount >= self.terms.minimum() || amount == remaining),
        blast_expansion::errors::bad_amount!(),
    );

    coin::put(&mut self.funds, payment);
    events::donated(self.id.to_inner(), amount, previous + amount);
}

/// Pay the fixed worker once. The worker must arrange swaps, NTT delivery and liquidity.
/// Neither the caller nor the admin can supply a replacement recipient here.
public fun dispatch<Meme, Payment>(self: &mut Campaign<Meme, Payment>, cap: WorkerCap, ctx: &mut TxContext) {
    assert!(&self.state == &State::Funding, blast_expansion::errors::closed!());
    assert!(self.id.to_inner() == cap.campaign, blast_expansion::errors::wrong_campaign!());
    assert!(self.funds.value() == self.terms.target(), blast_expansion::errors::not_funded!());

    let WorkerCap { id, campaign } = cap;
    id.delete();
    self.state = State::Dispatched;
    let budget = self.terms.worker_budget();
    transfer::public_transfer(coin::take(&mut self.funds, budget, ctx), self.terms.worker());

    events::dispatched(campaign, budget);
}

/// Record a trusted attestation of the destination token, pool and evidence digest.
/// This pays only the retained fee. Move does not authenticate the foreign position.
public fun settle<Meme, Payment>(
    self: &mut Campaign<Meme, Payment>,
    cap: VerifierCap,
    registry: &mut Registry,
    token: address,
    pool: address,
    evidence: vector<u8>,
    ctx: &mut TxContext,
) {
    assert!(&self.state == &State::Dispatched, blast_expansion::errors::not_dispatched!());
    assert!(self.id.to_inner() == cap.campaign, blast_expansion::errors::wrong_campaign!());
    assert!(
        token != @0x0 && pool != @0x0 && token != pool
        && token != self.terms.quote_token() && pool != self.terms.quote_token()
        && evidence.length() == 32
        && evidence != x"0000000000000000000000000000000000000000000000000000000000000000",
        blast_expansion::errors::bad_settlement!(),
    );
    let key = TokenKey(self.terms.chain(), token);
    assert!(!df::exists(&registry.id, key), blast_expansion::errors::token_used!());

    let VerifierCap { id, campaign } = cap;
    id.delete();
    df::add(&mut registry.id, key, campaign);
    self.state = State::Settled { token, pool, evidence };
    let fee = self.funds.value();
    if (fee > 0) {
        transfer::public_transfer(coin::take(&mut self.funds, fee, ctx), self.terms.treasury());
    };

    events::settled(campaign, token, pool, evidence, fee);
}

// === Test-Only Functions ===

#[test_only]
public(package) fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}

// === Imports ===

use std::type_name::{Self, TypeName};
use sui::{balance::Balance, coin::{Self, Coin}, derived_object, dynamic_field as df};
use blast_vault::vault::Vault;
use blast_expansion::{blast_expansion_events as events, blast_routes::{Self, Terms}};
