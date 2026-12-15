#[test_only]
module wormhole_transceiver::identity_tests;

// === Test-Only Types ===

public struct Meme has key { id: UID }

// === Tests ===

#[test]
fun announcement_uses_the_same_state_and_currency_ids_as_transfers() {
    let (manager, mut scenario) = start_manager();
    let ctx = scenario.ctx();
    let mut registry = coin_registry::create_coin_data_registry_for_testing(ctx);
    let (init, treasury) = coin_registry::new_currency<Meme>(
        &mut registry, 9, b"BLT".to_string(), b"Blast".to_string(),
        b"".to_string(), b"https://example.org/\xc3\xa9.png".to_string(), ctx,
    );
    let (currency, cap) = init.finalize_unwrap_for_testing(ctx);

    // Check the serialized prefix, state ID, locking mode, token ID and precision.
    let mut expected = x"9C23BD3B";
    expected.append(object::id_bytes(&manager));
    expected.push_back(0);
    expected.append(object::id_bytes(&currency));
    expected.push_back(9);
    assert!(wormhole_transceiver::deployment_payload(&currency, &manager) == expected);

    destroy(registry);
    destroy(treasury);
    destroy(cap);
    destroy(currency);
    test_scenario::return_shared(manager);
    scenario.end();
}

// === Test Helpers ===

fun start_manager(): (State<Meme>, Scenario) {
    let mut scenario = test_scenario::begin(@0x0);
    setup::init_test_only(scenario.ctx());
    scenario.next_tx(@0x0);
    let (admin, upgrade) = setup::complete_locking<Meme>(
        scenario.take_from_sender(), scenario.take_from_sender(), 21, scenario.ctx(),
    );
    destroy(admin);
    destroy(upgrade);
    scenario.next_tx(@0x0);
    (scenario.take_shared(), scenario)
}

// === Imports ===

use std::unit_test::destroy;
use sui::{coin_registry, test_scenario::{Self, Scenario}};
use ntt::{setup, state::State};
use wormhole_transceiver::wormhole_transceiver;
