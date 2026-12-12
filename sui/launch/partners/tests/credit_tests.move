// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_partners::credit_tests;

// === Constants ===

const PAYEE: address = @0xCAFE;
const OTHER: address = @0xBEEF;

// === Test-Only Types ===

public struct CREDIT_TESTS() has drop;

// === Tests ===

#[test]
fun one_restricted_owner_does_not_block_another_owners_coin_result() {
    let (mut scenario, mut cap) = setup();

    let mut list = scenario.take_shared<DenyList>();
    coin::deny_list_v2_add(&mut list, &mut cap, PAYEE, scenario.ctx());
    test_scenario::return_shared(list);

    scenario.next_epoch(OTHER);
    let list = scenario.take_shared<DenyList>();
    let credit = scenario.take_from_sender<PayoutCredit<CREDIT_TESTS>>();
    let coin = credit.withdraw_credit(&list, scenario.ctx());

    assert_eq!(coin.value(), 7);
    destroy(coin);
    test_scenario::return_shared(list);

    scenario.next_tx(OTHER);
    assert!(!test_scenario::has_most_recent_for_address<Coin<CREDIT_TESTS>>(OTHER));
    assert!(!test_scenario::has_most_recent_for_address<PayoutCredit<CREDIT_TESTS>>(OTHER));
    assert!(test_scenario::has_most_recent_for_address<PayoutCredit<CREDIT_TESTS>>(PAYEE));

    destroy(cap);
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_partners::errors::EWithdrawalRestricted,
    location = blast_partners::blast_partners,
)]
fun an_immediate_restriction_blocks_withdrawal() {
    restricted_withdrawal(false, false);
}

#[test]
#[expected_failure(
    abort_code = blast_partners::errors::EWithdrawalRestricted,
    location = blast_partners::blast_partners,
)]
fun a_removed_restriction_still_blocks_until_the_epoch_changes() {
    restricted_withdrawal(false, true);
}

#[test]
#[expected_failure(
    abort_code = blast_partners::errors::EWithdrawalRestricted,
    location = blast_partners::blast_partners,
)]
fun a_pause_blocks_immediately() {
    restricted_withdrawal(true, false);
}

#[test]
#[expected_failure(
    abort_code = blast_partners::errors::EWithdrawalRestricted,
    location = blast_partners::blast_partners,
)]
fun a_lifted_pause_still_blocks_until_the_epoch_changes() {
    restricted_withdrawal(true, true);
}

// === Test Helpers ===

fun setup(): (Scenario, DenyCapV2<CREDIT_TESTS>) {
    let mut scenario = test_scenario::begin(@0x0);
    deny_list::create_for_testing(scenario.ctx());

    scenario.next_tx(@0xA);
    let (mut initializer, mut treasury) = coin_registry::new_currency_with_otw(
        CREDIT_TESTS(),
        6,
        b"TEST".to_string(),
        b"Test".to_string(),
        b"".to_string(),
        b"".to_string(),
        scenario.ctx(),
    );
    let cap = initializer.make_regulated(true, scenario.ctx());
    let currency = coin_registry::unwrap_for_testing(initializer);

    partners::credit(treasury.mint_balance(3), PAYEE, scenario.ctx());
    partners::credit(treasury.mint_balance(7), OTHER, scenario.ctx());

    destroy(treasury);
    destroy(currency);
    scenario.next_tx(@0xA);

    (scenario, cap)
}

fun restricted_withdrawal(global: bool, remove: bool) {
    let (mut scenario, mut cap) = setup();
    let mut list = scenario.take_shared<DenyList>();

    if (global) coin::deny_list_v2_enable_global_pause(&mut list, &mut cap, scenario.ctx())
    else coin::deny_list_v2_add(&mut list, &mut cap, PAYEE, scenario.ctx());

    test_scenario::return_shared(list);

    if (remove) {
        scenario.next_epoch(@0xA);
        let mut list = scenario.take_shared<DenyList>();

        if (global) coin::deny_list_v2_disable_global_pause(&mut list, &mut cap, scenario.ctx())
        else coin::deny_list_v2_remove(&mut list, &mut cap, PAYEE, scenario.ctx());

        test_scenario::return_shared(list);
    };

    scenario.next_tx(PAYEE);
    let list = scenario.take_shared<DenyList>();
    let credit = scenario.take_from_sender<PayoutCredit<CREDIT_TESTS>>();

    destroy(credit.withdraw_credit(&list, scenario.ctx()));
    abort
}

// === Imports ===

use blast_partners::blast_partners::{Self as partners, PayoutCredit};

use std::unit_test::{assert_eq, destroy};

use sui::{coin::{Self, Coin, DenyCapV2}, coin_registry, deny_list::{Self, DenyList}, test_scenario::{Self, Scenario}};
