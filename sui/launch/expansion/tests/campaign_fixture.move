// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_expansion::campaign_fixture;

// === Test-Only Types ===

public struct SecondMeme() has drop;
public struct Usdc() has drop;
public struct WrappedEth() has drop;

public struct CampaignFixture {
    scenario: Scenario,
}

// === Test Helpers ===

public fun start_campaign(): CampaignFixture {
    let mut scenario = test_scenario::begin(@1);
    expansion::init_for_testing(scenario.ctx());
    let mut source = vault_fixture::start(&mut scenario);
    let terms = source.terms_for(vault_fixture::owner_split(), 0, 0, false, false);
    source.share_vault(&mut scenario, terms, 0, 0);
    source.end();
    scenario.next_tx(@1);
    CampaignFixture { scenario }
}

public fun end(self: CampaignFixture) {
    let CampaignFixture { scenario } = self;
    scenario.end();
}

public macro fun next_tx($self: &mut CampaignFixture, $sender: address, $run: |&mut CampaignFixture|) {
    let fixture = $self;
    fixture.advance($sender);
    $run(fixture);
}

public fun advance(self: &mut CampaignFixture, sender: address) {
    self.scenario.next_tx(sender);
}

public fun configure<Payment>(
    self: &CampaignFixture, chain: u16, quote: address, minimum: u64, liquidity: u64,
    trading: u64, fee: u64, worker: address, verifier: address, treasury: address,
) {
    let mut registry = self.scenario.take_shared<Registry>();
    let admin = self.scenario.take_from_sender<AdminCap>();
    registry.set_route<Payment>(&admin, chain, quote, minimum, liquidity, trading, fee, worker, verifier, treasury);
    self.scenario.return_to_sender(admin);
    test_scenario::return_shared(registry);
}

public fun open<Payment>(self: &mut CampaignFixture, chain: u16) {
    let mut registry = self.scenario.take_shared<Registry>();
    let vault = self.scenario.take_shared<Vault<VAULT_FIXTURE, QUOTE>>();
    let admin = self.scenario.take_from_sender<AdminCap>();
    registry.open<_, _, Payment>(&admin, &vault, chain, self.scenario.ctx());
    self.scenario.return_to_sender(admin);
    test_scenario::return_shared(vault);
    test_scenario::return_shared(registry);
}

public fun donate<Payment>(self: &mut CampaignFixture, amount: u64) {
    let mut campaign = self.scenario.take_shared<Campaign<VAULT_FIXTURE, Payment>>();
    campaign.donate(coin::mint_for_testing(amount, self.scenario.ctx()));
    test_scenario::return_shared(campaign);
}

public fun dispatch<Payment>(self: &mut CampaignFixture) {
    let mut campaign = self.scenario.take_shared<Campaign<VAULT_FIXTURE, Payment>>();
    let cap = self.scenario.take_from_sender<WorkerCap>();
    campaign.dispatch(cap, self.scenario.ctx());
    test_scenario::return_shared(campaign);
}

public fun settle<Payment>(self: &mut CampaignFixture, token: address, pool: address, evidence: vector<u8>) {
    let mut registry = self.scenario.take_shared<Registry>();
    let mut campaign = self.scenario.take_shared<Campaign<VAULT_FIXTURE, Payment>>();
    let cap = self.scenario.take_from_sender<VerifierCap>();
    campaign.settle(cap, &mut registry, token, pool, evidence, self.scenario.ctx());
    test_scenario::return_shared(campaign);
    test_scenario::return_shared(registry);
}

public fun payout<Payment>(self: &CampaignFixture): u64 {
    coin::burn_for_testing(self.scenario.take_from_sender<Coin<Payment>>())
}

public fun assert_no_payout<Payment>(self: &CampaignFixture) {
    assert!(self.scenario.most_recent_id_for_sender<Coin<Payment>>().is_none());
}

/// Exercise the same destination claim through a second source vault.
public fun open_second_meme(self: &mut CampaignFixture) {
    let source = vault_fixture::start(&mut self.scenario);
    let ctx = self.scenario.ctx();
    let mut origin = blast_vault::blast_vault_package::registry_for_testing<TestVenue, SaleWitness>(ctx);
    let vault = vault::new<SecondMeme, QUOTE, _>(
        &mut origin, &vault_fixture::venue(), source.version(),
        source.terms_for(vault_fixture::owner_split(), 0, 0, false, false), vault_fixture::pool_id(), ctx,
    );
    let mut registry = self.scenario.take_shared<Registry>();
    let admin = self.scenario.take_from_sender<AdminCap>();
    registry.open<_, _, Usdc>(&admin, &vault, 72, self.scenario.ctx());
    self.scenario.return_to_sender(admin);
    test_scenario::return_shared(registry);
    vault.share_for_testing();
    std::unit_test::destroy(origin);
    source.end();
}

public fun dispatch_second(self: &mut CampaignFixture) {
    let mut campaign = self.scenario.take_shared<Campaign<SecondMeme, Usdc>>();
    campaign.donate(coin::mint_for_testing(325, self.scenario.ctx()));
    campaign.dispatch(self.scenario.take_from_sender<WorkerCap>(), self.scenario.ctx());
    test_scenario::return_shared(campaign);
}

public fun settle_second(self: &mut CampaignFixture, digest: vector<u8>) {
    let mut registry = self.scenario.take_shared<Registry>();
    let mut campaign = self.scenario.take_shared<Campaign<SecondMeme, Usdc>>();
    let cap = self.scenario.take_from_sender<VerifierCap>();
    campaign.settle(cap, &mut registry, @21, @23, digest, self.scenario.ctx());
    test_scenario::return_shared(campaign);
    test_scenario::return_shared(registry);
}

// === Imports ===

use sui::{coin::{Self, Coin}, test_scenario::{Self, Scenario}};
use blast_vault::{vault::{Self, Vault}, vault_fixture::{Self, VAULT_FIXTURE, QUOTE, TestVenue, SaleWitness}};
use blast_expansion::blast_expansion::{Self as expansion, AdminCap, Campaign, Registry, VerifierCap, WorkerCap};
