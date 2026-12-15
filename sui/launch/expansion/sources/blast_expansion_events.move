// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Replay route changes and campaign payments in native transaction order.
module blast_expansion::blast_expansion_events;

// === Public Types ===

public struct RouteConfigured<phantom Payment> has copy, drop {
    terms: Terms,
}

public struct Opened<phantom Meme, phantom Payment> has copy, drop {
    campaign: ID,
    vault: ID,
    pool: ID,
    chain: u16,
}

public struct Donated has copy, drop {
    campaign: ID,
    amount: u64,
    raised: u64,
}

public struct Dispatched has copy, drop {
    campaign: ID,
    amount: u64,
}

public struct Settled has copy, drop {
    campaign: ID,
    token: address,
    pool: address,
    evidence: vector<u8>,
    service_fee: u64,
}

// === Package Functions ===

public(package) fun route_configured<Payment>(terms: Terms) {
    event::emit(RouteConfigured<Payment> { terms });
}

public(package) fun opened<Meme, Payment>(campaign: ID, vault: ID, pool: ID, chain: u16) {
    event::emit(Opened<Meme, Payment> { campaign, vault, pool, chain });
}

public(package) fun donated(campaign: ID, amount: u64, raised: u64) {
    event::emit(Donated { campaign, amount, raised });
}

public(package) fun dispatched(campaign: ID, amount: u64) {
    event::emit(Dispatched { campaign, amount });
}

public(package) fun settled(campaign: ID, token: address, pool: address, evidence: vector<u8>, service_fee: u64) {
    event::emit(Settled { campaign, token, pool, evidence, service_fee });
}

// === Test-Only Functions ===

#[test_only]
public(package) fun route_for_testing<Payment>(terms: Terms): RouteConfigured<Payment> {
    RouteConfigured { terms }
}

#[test_only]
public(package) fun opened_campaign<Meme, Payment>(self: &Opened<Meme, Payment>): ID {
    self.campaign
}

#[test_only]
public(package) fun opened_for_testing<Meme, Payment>(campaign: ID, vault: ID, pool: ID, chain: u16): Opened<Meme, Payment> {
    Opened { campaign, vault, pool, chain }
}

#[test_only]
public(package) fun donation_for_testing(campaign: ID, amount: u64, raised: u64): Donated {
    Donated { campaign, amount, raised }
}

#[test_only]
public(package) fun dispatch_for_testing(campaign: ID, amount: u64): Dispatched {
    Dispatched { campaign, amount }
}

#[test_only]
public(package) fun settlement_for_testing(
    campaign: ID, token: address, pool: address, evidence: vector<u8>, service_fee: u64,
): Settled {
    Settled { campaign, token, pool, evidence, service_fee }
}

// === Imports ===

use blast_expansion::blast_routes::Terms;
use sui::event;
