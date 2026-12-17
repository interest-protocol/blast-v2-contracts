// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_partners::credit_tests;

// === Constants ===

const PAYEE: address = @0xCAFE;
const OTHER: address = @0xBEEF;

// === Test-Only Types ===

public struct CREDIT_TESTS() has drop;

/// A payee that cannot sign and lends its UID to `receive_credit`.
public struct Safe has key {
    id: UID,
}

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

#[test]
/// The finding's stranded payout: Quote sent to an object address, the object being no signer.
fun an_object_redeems_a_credit_sent_to_its_address() {
    let (mut scenario, cap, safe_id) = setup_safe();

    let mut safe = scenario.take_shared<Safe>();
    let list = scenario.take_shared<DenyList>();
    let credit = test_scenario::most_recent_receiving_ticket<PayoutCredit<CREDIT_TESTS>>(&safe_id);
    let coin = safe.id.receive_credit(vector[credit], &list, scenario.ctx());

    assert_eq!(coin.value(), 11);
    destroy(coin);
    test_scenario::return_shared(list);
    test_scenario::return_shared(safe);

    scenario.next_tx(@0xA);
    assert!(!test_scenario::has_most_recent_for_address<PayoutCredit<CREDIT_TESTS>>(safe_id.to_address()));

    destroy(cap);
    scenario.end();
}

#[test]
fun an_object_redeems_many_credits_as_one_coin() {
    let (mut scenario, cap, safe_id) = setup_safe();
    let safe_address = safe_id.to_address();
    partners::credit(balance::create_for_testing<CREDIT_TESTS>(13), safe_address, scenario.ctx());
    partners::credit(balance::create_for_testing<CREDIT_TESTS>(17), safe_address, scenario.ctx());
    partners::credit(balance::create_for_testing<CREDIT_TESTS>(19), safe_address, scenario.ctx());

    scenario.next_tx(@0xA);
    let mut safe = scenario.take_shared<Safe>();
    let list = scenario.take_shared<DenyList>();
    let credit_ids = test_scenario::ids_for_address<PayoutCredit<CREDIT_TESTS>>(safe_address);
    assert_eq!(credit_ids.length(), 4);

    let credits = credit_ids.map!(
        |id| test_scenario::receiving_ticket_by_id<PayoutCredit<CREDIT_TESTS>>(id),
    );
    let coin = safe.id.receive_credit(credits, &list, scenario.ctx());

    assert_eq!(coin.value(), 11 + 13 + 17 + 19);
    destroy(coin);
    test_scenario::return_shared(list);
    test_scenario::return_shared(safe);

    scenario.next_tx(@0xA);
    assert!(!test_scenario::has_most_recent_for_address<PayoutCredit<CREDIT_TESTS>>(safe_address));

    destroy(cap);
    scenario.end();
}

#[test]
fun receiving_no_credits_returns_a_zero_coin() {
    let (mut scenario, cap, safe_id) = setup_safe();

    let mut safe = scenario.take_shared<Safe>();
    let list = scenario.take_shared<DenyList>();
    let coin: Coin<CREDIT_TESTS> = safe.id.receive_credit(vector[], &list, scenario.ctx());

    assert_eq!(coin.value(), 0);
    coin.destroy_zero();
    test_scenario::return_shared(list);
    test_scenario::return_shared(safe);

    scenario.next_tx(@0xA);
    assert!(
        test_scenario::has_most_recent_for_address<PayoutCredit<CREDIT_TESTS>>(safe_id.to_address()),
    );

    destroy(cap);
    scenario.end();
}

#[test]
/// The object owns the credit, so its restriction counts and the transaction sender's does not.
fun a_restricted_sender_does_not_block_the_object_it_acts_for() {
    let (mut scenario, mut cap, safe_id) = setup_safe();
    restrict(&mut scenario, &mut cap, PAYEE);

    scenario.next_tx(PAYEE);
    let mut safe = scenario.take_shared<Safe>();
    let list = scenario.take_shared<DenyList>();
    let credit = test_scenario::most_recent_receiving_ticket<PayoutCredit<CREDIT_TESTS>>(&safe_id);
    let coin = safe.id.receive_credit(vector[credit], &list, scenario.ctx());

    assert_eq!(coin.value(), 11);
    destroy(coin);
    test_scenario::return_shared(list);
    test_scenario::return_shared(safe);
    destroy(cap);
    scenario.end();
}

#[test]
#[expected_failure(
    abort_code = blast_partners::errors::EWithdrawalRestricted,
    location = blast_partners::blast_partners,
)]
fun a_restricted_object_cannot_redeem_its_credit() {
    let (mut scenario, mut cap, safe_id) = setup_safe();
    restrict(&mut scenario, &mut cap, safe_id.to_address());

    destroy(cap);
    receive_into_abort(scenario, safe_id);
}

#[test]
#[expected_failure(
    abort_code = blast_partners::errors::EWithdrawalRestricted,
    location = blast_partners::blast_partners,
)]
fun a_pause_blocks_an_object_from_redeeming_its_credit() {
    let (mut scenario, mut cap, safe_id) = setup_safe();
    let mut list = scenario.take_shared<DenyList>();
    coin::deny_list_v2_enable_global_pause(&mut list, &mut cap, scenario.ctx());
    test_scenario::return_shared(list);

    destroy(cap);
    receive_into_abort(scenario, safe_id);
}

// === Test Helpers ===

/// `setup` with a credit of 11 sent to the address of a shared `Safe`.
fun setup_safe(): (Scenario, DenyCapV2<CREDIT_TESTS>, ID) {
    let (mut scenario, cap) = setup();
    let safe = Safe { id: object::new(scenario.ctx()) };
    let safe_id = object::id(&safe);

    transfer::share_object(safe);
    partners::credit(
        balance::create_for_testing<CREDIT_TESTS>(11),
        safe_id.to_address(),
        scenario.ctx(),
    );
    scenario.next_tx(@0xA);

    (scenario, cap, safe_id)
}

fun restrict(scenario: &mut Scenario, cap: &mut DenyCapV2<CREDIT_TESTS>, payee: address) {
    let mut list = scenario.take_shared<DenyList>();
    coin::deny_list_v2_add(&mut list, cap, payee, scenario.ctx());
    test_scenario::return_shared(list);
}

fun receive_into_abort(mut scenario: Scenario, safe_id: ID) {
    scenario.next_tx(@0xA);
    let mut safe = scenario.take_shared<Safe>();
    let list = scenario.take_shared<DenyList>();
    let credit = test_scenario::most_recent_receiving_ticket<PayoutCredit<CREDIT_TESTS>>(&safe_id);

    destroy(safe.id.receive_credit(vector[credit], &list, scenario.ctx()));
    abort
}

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

use sui::{
    balance,
    coin::{Self, Coin, DenyCapV2},
    coin_registry,
    deny_list::{Self, DenyList},
    test_scenario::{Self, Scenario}
};

use fun partners::receive_credit as UID.receive_credit;
