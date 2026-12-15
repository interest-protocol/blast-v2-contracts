#[test_only]
module ntt::currency_tests;

// === Constants ===

const SUI: u16 = 21;
const ROBINHOOD: u16 = 72;
const USER: address = @0x123;
const RECIPIENT: address = @0x456;
const PEER: address = @0x789;
const DECIMALS: u8 = 9;
const LOCKED: u64 = 100_000_000_000;
const DUST: u64 = 7;

// === Test-Only Types ===

public struct Meme has key { id: UID }

public struct Route {
    scenario: Scenario,
    clock: Clock,
    message: NttManagerMessage<NativeTokenTransfer>,
}

// === Tests ===

#[test]
#[expected_failure(abort_code = 0x10000, location = std::ascii)]
fun legacy_borrow_breaks_after_icon_edit() {
    let mut route = start_route();
    route.lock();
    route.edit_icon(b"https://example.org/\xc3\xa9.png");
    route.borrow_legacy();
    route.end();
}

#[test]
fun edit_before_lock_and_after_each_leg_preserves_redemption() {
    let mut route = start_route();
    route.edit_icon(b"https://example.org/\xe2\x98\x83.png");
    route.lock();
    route.edit_icon(b"https://example.org/\xc3\xa9.png");
    route.redeem();
    route.edit_icon(b"https://example.org/\xf0\x9f\x8c\x99.png");
    route.release();
    route.assert_paid();
    route.end();
}

#[test]
#[expected_failure(abort_code = ::ntt::inbox::ETransferAlreadyRedeemed, location = ::ntt::inbox)]
fun editing_metadata_cannot_release_twice() {
    let mut route = start_route();
    route.lock();
    route.edit_icon(b"https://example.org/\xc3\xa9.png");
    route.redeem();
    route.release();
    route.assert_paid();
    route.edit_icon(b"https://example.org/new.png");
    route.release();
    route.end();
}

// === Test Helpers ===

fun start_route(): Route {
    let mut scenario = test_scenario::begin(@0x0);
    let ctx = scenario.ctx();
    let mut registry = coin_registry::create_coin_data_registry_for_testing(ctx);
    let (init, mut treasury) = coin_registry::new_currency<Meme>(
        &mut registry, DECIMALS, b"BLT".to_string(), b"Blast".to_string(),
        b"Test".to_string(), b"https://example.org/a.png".to_string(), ctx,
    );
    let cap = init.finalize(ctx);
    transfer::public_transfer(cap, USER);
    transfer::public_transfer(treasury.mint(LOCKED + DUST, ctx), USER);
    destroy(treasury);
    destroy(registry);

    let clock = clock::create_for_testing(ctx);
    let (mut manager, admin) = state::new<Meme>(
        SUI, mode::locking(), option::none(), object::id_from_address(@0x10), ctx,
    );
    manager.register_transceiver<TransceiverAuth, _>(
        object::id_from_address(@0x100), &admin,
    );
    state::set_peer(
        &admin, &mut manager, ROBINHOOD, external_address::from_address(PEER),
        DECIMALS, LOCKED, &clock,
    );
    transfer::public_share_object(manager);
    destroy(admin);

    // Independent return message, expressed in the peer's eight wire decimals.
    let message = ntt_manager_message::new(
        wormhole::bytes32::from_u256_be(42),
        external_address::from_address(USER),
        native_token_transfer::new(
            ntt_common::trimmed_amount::new(10_000_000_000, 8),
            external_address::from_address(@0x99),
            external_address::from_address(RECIPIENT),
            SUI,
            option::none(),
        ),
    );
    Route { scenario, clock, message }
}

fun lock(self: &mut Route) {
    let scenario = &mut self.scenario;
    scenario.next_tx(USER);
    let mut manager = scenario.take_shared<State<Meme>>();
    let currency = scenario.take_shared<Currency<Meme>>();
    let coins = scenario.take_from_sender<Coin<Meme>>();
    let (ticket, dust) = ntt::prepare_transfer(
        &manager, coins, &currency, ROBINHOOD,
        external_address::from_address(USER).to_bytes(), option::none(), false,
    );
    assert!(dust.value() == DUST);
    transfer::public_transfer(dust.into_coin(scenario.ctx()), USER);
    let key = ntt::transfer_tx_sender(
        &mut manager, upgrades::new_version_gated(), &currency, ticket, &self.clock, scenario.ctx(),
    );
    assert!(manager.borrow_balance().value() == LOCKED);
    let (id, _, payload) = (*manager.borrow_outbox().borrow(key).borrow_data()).destruct();
    let (amount, token, _, chain, _) = payload.destruct();
    assert!(token == external_address::from_id(object::id(&currency)));
    assert!(chain == ROBINHOOD && amount.untrim(DECIMALS) == LOCKED);
    let outbound = manager.create_transceiver_message<TransceiverAuth, _>(
        id, &self.clock,
    );
    let (_, source, peer) = outbound.unwrap_outbound_message(&test_transceiver_a::auth());
    assert!(source == external_address::from_id(object::id(&manager)));
    assert!(peer == external_address::from_address(PEER));
    test_scenario::return_shared(manager);
    test_scenario::return_shared(currency);
}

fun edit_icon(self: &mut Route, url: vector<u8>) {
    let scenario = &mut self.scenario;
    scenario.next_tx(USER);
    let mut currency = scenario.take_shared<Currency<Meme>>();
    let cap = scenario.take_from_sender<MetadataCap<Meme>>();
    currency.set_icon_url(&cap, url.to_string());
    assert!(currency.icon_url().into_bytes() == url);
    test_scenario::return_shared(currency);
    scenario.return_to_sender(cap);
}

fun borrow_legacy(self: &mut Route) {
    let scenario = &mut self.scenario;
    scenario.next_tx(USER);
    let mut currency = scenario.take_shared<Currency<Meme>>();
    let (legacy, receipt) = currency.borrow_legacy_metadata(scenario.ctx());
    currency.return_borrowed_legacy_metadata(legacy, receipt, scenario.ctx());
    test_scenario::return_shared(currency);
}

fun redeem(self: &mut Route) {
    let scenario = &mut self.scenario;
    scenario.next_tx(USER);
    let mut manager = scenario.take_shared<State<Meme>>();
    let currency = scenario.take_shared<Currency<Meme>>();
    let validated = ntt_common::validated_transceiver_message::new(
        &test_transceiver_a::auth(),
        ROBINHOOD,
        ntt_common::transceiver_message_data::new(
            external_address::from_address(PEER),
            external_address::from_id(object::id(&manager)),
            ntt_manager_message::map!(self.message, |payload| payload.to_bytes()),
        ),
    );
    ntt::redeem(&mut manager, upgrades::new_version_gated(), &currency, validated, &self.clock);
    assert!(manager.borrow_balance().value() == LOCKED);
    test_scenario::return_shared(manager);
    test_scenario::return_shared(currency);
}

fun release(self: &mut Route) {
    let scenario = &mut self.scenario;
    scenario.next_tx(USER);
    let mut manager = scenario.take_shared<State<Meme>>();
    let currency = scenario.take_shared<Currency<Meme>>();
    ntt::release(
        &mut manager, upgrades::new_version_gated(), ROBINHOOD, self.message,
        &currency, &self.clock, scenario.ctx(),
    );
    assert!(manager.borrow_balance().value() == 0);
    test_scenario::return_shared(manager);
    test_scenario::return_shared(currency);
}

fun assert_paid(self: &mut Route) {
    let scenario = &mut self.scenario;
    scenario.next_tx(RECIPIENT);
    let payment = scenario.take_from_sender<Coin<Meme>>();
    let dust = scenario.take_from_address<Coin<Meme>>(USER);
    assert!(payment.value() == LOCKED && dust.value() == DUST);
    destroy(payment);
    destroy(dust);
}

fun end(self: Route) {
    let Route { scenario, clock, message: _ } = self;
    clock.destroy_for_testing();
    scenario.end();
}

// === Imports ===

use std::unit_test::destroy;
use sui::{
    clock::{Self, Clock},
    coin::Coin,
    coin_registry::{Self, Currency, MetadataCap},
    test_scenario::{Self, Scenario},
};
use wormhole::external_address;
use ntt::{mode, ntt, state::{Self, State}, test_transceiver_a::{Self, TransceiverAuth}, upgrades};
use ntt_common::{
    native_token_transfer::{Self, NativeTokenTransfer},
    ntt_manager_message::{Self, NttManagerMessage},
};
