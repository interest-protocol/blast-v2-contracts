// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros expand to numeric literals.
#[allow(lint(abort_without_constant))]
/// Terms are denominated in atoms of the selected Sui payment coin.
/// The destination uses a Wormhole chain ID and a left-padded universal quote address.
module blast_expansion::blast_routes;

// === Public Types ===

/// Validated commercial terms copied into each newly opened campaign.
public struct Terms has copy, drop, store {
    chain: u16,
    quote_token: address,
    minimum: u64,
    liquidity: u64,
    trading: u64,
    service_fee: u64,
    worker: address,
    verifier: address,
    treasury: address,
}

// === Package Functions ===

public(package) fun new(
    chain: u16,
    quote_token: address,
    minimum: u64,
    liquidity: u64,
    trading: u64,
    service_fee: u64,
    worker: address,
    verifier: address,
    treasury: address,
): Terms {
    // Wormhole domain 21 is the source chain.
    assert!(chain != 0 && chain != 21 && quote_token != @0x0, blast_expansion::errors::invalid_destination!());
    assert!(
        worker != @0x0 && verifier != @0x0 && treasury != @0x0
        && worker != verifier && worker != treasury && verifier != treasury,
        blast_expansion::errors::invalid_recipients!(),
    );
    let total = (liquidity as u128) + (trading as u128) + (service_fee as u128);
    assert!(liquidity > 0 && total <= (std::u64::max_value!() as u128), blast_expansion::errors::invalid_budget!());
    assert!(minimum > 0 && (minimum as u128) <= total, blast_expansion::errors::invalid_minimum!());

    Terms { chain, quote_token, minimum, liquidity, trading, service_fee, worker, verifier, treasury }
}

public(package) fun target(self: &Terms): u64 { self.worker_budget() + self.service_fee }
public(package) fun worker_budget(self: &Terms): u64 { self.liquidity + self.trading }
public(package) fun chain(self: &Terms): u16 { self.chain }
public(package) fun quote_token(self: &Terms): address { self.quote_token }
public(package) fun minimum(self: &Terms): u64 { self.minimum }
public(package) fun worker(self: &Terms): address { self.worker }
public(package) fun verifier(self: &Terms): address { self.verifier }
public(package) fun treasury(self: &Terms): address { self.treasury }
