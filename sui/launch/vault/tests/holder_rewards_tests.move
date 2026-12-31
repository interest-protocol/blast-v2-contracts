// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_vault::holder_rewards_tests;

// === Constants ===

const ALICE: address = @0xA11CE;
const BOB: address = @0xB0B;
const RELAYER: address = @0x4E1A;
const ROUND_DELAY_MS: u64 = 2 * 60 * 60 * 1_000;
const CLAIM_WINDOW_MS: u64 = 7 * 24 * 60 * 60 * 1_000;
const MIN_CLAIM_WINDOW_MS: u64 = 24 * 60 * 60 * 1_000;
const MAX_CLAIM_WINDOW_MS: u64 = 365 * 24 * 60 * 60 * 1_000;
/// When every test starts, so real checkpoint numbers are in the past.
const START_MS: u64 = 1_800_000_000_000;
const MANIFEST: vector<u8> = x"0000000000000000000000000000000000000000000000000000000000000001";

// === Tests ===

// Publication and claims

#[test]
fun a_published_round_pays_each_leaf_once_and_returns_the_rest_at_close() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 1_000, 1_000);
    let vault_id = object::id(&vault);
    let (alice, bob) = (entry(vault_id, 0, ALICE, 100, 10), entry(vault_id, 1, BOB, 50, 10));
    schedule_two_leaves(&mut vault, &f, merkle::node(alice, bob), 150, 20, alice);
    let mut f = publish_after_delay(&mut scenario, f, &mut vault);

    let (unreserved_meme, unreserved_quote) = vault.rewards_balances();
    assert_eq!(vector[unreserved_meme, unreserved_quote], vector[850, 979]);
    scenario.next_tx(RELAYER);
    let mut round = take_round(&scenario);
    round.claim(f.version(), 0, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());
    assert!(round.is_claimed_for_testing(0) && !round.is_claimed_for_testing(1));
    let (round_meme, round_quote, gas_reserve) = round.round_balances_for_testing();
    assert_eq!(vector[round_meme, round_quote], vector[50, 10]);
    assert_eq!(gas_reserve, option::some(1));
    assert_eq!(event::events_by_type<RewardClaimed<VAULT_FIXTURE, QUOTE>>().length(), 1);
    scenario.next_tx(RELAYER);
    assert_eq!(vault_fixture::take_coin_value<VAULT_FIXTURE>(&scenario, ALICE), 100);
    assert_eq!(vault_fixture::take_credit_value<QUOTE>(&scenario, ALICE), 10);

    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);
    round.close_round(f.version(), &mut vault, f.clock(), scenario.ctx());

    let (unreserved_meme, unreserved_quote) = vault.rewards_balances();
    assert_eq!(vector[unreserved_meme, unreserved_quote], vector[900, 990]);
    assert_eq!(vault.next_round(), 1);
    assert_eq!(event::events_by_type<RoundClosed<VAULT_FIXTURE, QUOTE>>().length(), 1);
    test_scenario::return_shared(vault);
    f.end();
    scenario.end();
}

#[test]
fun restricted_quote_keeps_the_credit_redeemable_after_round_close() {
    let (mut scenario, mut cap) = vault_fixture::begin_with_restricted_quote(ALICE);
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 10);
    schedule(&mut vault, &f, 0, 0, 100, 100, 10, 0);
    let mut f = publish_after_delay(&mut scenario, f, &mut vault);

    scenario.next_tx(RELAYER);
    let list = scenario.take_shared<DenyList>();
    assert!(coin::deny_list_v2_contains_current_epoch<QUOTE>(&list, ALICE, scenario.ctx()));
    test_scenario::return_shared(list);
    let mut round = take_round(&scenario);
    round.claim(f.version(), 0, ALICE, 100, 10, vector[], f.clock(), scenario.ctx());
    assert!(round.is_claimed_for_testing(0));

    scenario.next_tx(vault_fixture::sender());
    assert_eq!(vault_fixture::take_coin_value<VAULT_FIXTURE>(&scenario, ALICE), 100);
    assert!(!vault_fixture::has_coin<QUOTE>(ALICE));
    assert!(test_scenario::has_most_recent_for_address<PayoutCredit<QUOTE>>(ALICE));
    assert!(!test_scenario::has_most_recent_for_address<PayoutCredit<QUOTE>>(RELAYER));
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);
    round.close_round(f.version(), &mut vault, f.clock(), scenario.ctx());
    let (_, remaining) = vault.rewards_balances();
    assert_eq!(remaining, 0);

    let mut list = scenario.take_shared<DenyList>();
    coin::deny_list_v2_remove(&mut list, &mut cap, ALICE, scenario.ctx());
    test_scenario::return_shared(list);
    scenario.next_epoch(ALICE);
    let list = scenario.take_shared<DenyList>();
    let credit = scenario.take_from_sender<PayoutCredit<QUOTE>>();
    assert_eq!(credit.withdraw_credit(&list, scenario.ctx()).burn_for_testing(), 10);
    test_scenario::return_shared(list);
    destroy(cap);
    finish_vault(scenario, f, vault);
}

#[test]
fun publication_announces_the_round_once() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    assert_eq!(event::events_by_type<RoundPublished<VAULT_FIXTURE, QUOTE>>().length(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
fun a_single_leaf_round_verifies_with_an_empty_proof() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    let mut round = take_round(&scenario);
    round.claim(f.version(), 0, ALICE, 100, 0, vector[], f.clock(), scenario.ctx());

    let (round_meme, round_quote, gas_reserve) = round.round_balances_for_testing();
    assert_eq!(vector[round_meme, round_quote], vector[0, 0]);
    assert!(gas_reserve.is_none());
    scenario.next_tx(RELAYER);
    assert!(!test_scenario::has_most_recent_for_address<PayoutCredit<QUOTE>>(ALICE));
    finish(scenario, f, vault, round);
}

#[test]
fun claims_continue_while_the_package_is_paused() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    let mut f = publish_after_delay(&mut scenario, f, &mut vault);
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    let mut round = take_round(&scenario);
    round.claim(f.version(), 0, ALICE, 100, 0, vector[], f.clock(), scenario.ctx());

    assert!(round.is_claimed_for_testing(0));
    finish(scenario, f, vault, round);
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EAlreadyClaimed, location = blast_vault::holder_rewards)]
fun a_leaf_cannot_be_claimed_twice() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();

    round.claim(f.version(), 0, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());
    round.claim(f.version(), 0, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidProof, location = blast_vault::holder_rewards)]
fun a_claim_for_more_than_its_leaf_is_rejected() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();

    round.claim(f.version(), 0, ALICE, 101, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidProof, location = blast_vault::holder_rewards)]
fun a_claim_for_another_beneficiary_is_rejected() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();

    round.claim(f.version(), 0, RELAYER, 100, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidIndex, location = blast_vault::holder_rewards)]
fun a_claim_past_the_last_leaf_is_rejected() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();

    round.claim(f.version(), 2, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidBeneficiary, location = blast_vault::holder_rewards)]
fun a_claim_to_the_zero_address_is_rejected() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();

    round.claim(f.version(), 0, @0x0, 100, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EEmptyClaim, location = blast_vault::holder_rewards)]
fun an_empty_claim_is_rejected() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();

    round.claim(f.version(), 0, ALICE, 0, 0, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EClaimsClosed, location = blast_vault::holder_rewards)]
fun claims_close_at_the_deadline() {
    let (mut scenario, mut f, vault, mut round, bob) = two_leaf_round();
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);

    round.claim(f.version(), 0, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EClaimsStillOpen, location = blast_vault::holder_rewards)]
fun a_round_cannot_close_before_its_deadline() {
    let (mut scenario, mut f, mut vault, round, _) = two_leaf_round();
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS - 1);

    round.close_round(f.version(), &mut vault, f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EWrongVault, location = blast_vault::holder_rewards)]
fun a_round_cannot_close_into_another_vault() {
    let (mut scenario, mut f, vault, round, _) = two_leaf_round();
    f.admit_terms_witness<TestVenue>();
    let terms = f.terms_sealed_by(vault_fixture::venue(), owner_split());
    let mut other = f.new_vault(terms, scenario.ctx());
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);

    round.close_round(f.version(), &mut other, f.clock(), scenario.ctx());

    destroy(other);
    abort_with_vault(scenario, f, vault)
}

// What the root commits

#[test]
#[expected_failure(abort_code = blast_vault::errors::ERoundMismatch, location = blast_vault::holder_rewards)]
fun a_root_that_allocates_more_than_the_budget_cannot_be_scheduled() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 1_000, 1_000);
    let vault_id = object::id(&vault);
    let (alice, bob) = (entry(vault_id, 0, ALICE, 100, 10), entry(vault_id, 1, BOB, 50, 10));

    schedule_two_leaves(&mut vault, &f, merkle::node(alice, bob), 149, 20, alice);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::ERoundMismatch, location = blast_vault::holder_rewards)]
fun a_root_that_allocates_less_quote_than_the_budget_cannot_be_scheduled() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 1_000, 1_000);
    let vault_id = object::id(&vault);
    let (alice, bob) = (entry(vault_id, 0, ALICE, 100, 10), entry(vault_id, 1, BOB, 50, 10));

    schedule_two_leaves(&mut vault, &f, merkle::node(alice, bob), 150, 21, alice);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::ERoundMismatch, location = blast_vault::holder_rewards)]
fun a_leaf_count_the_root_does_not_have_cannot_be_scheduled() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    let root = leaf(object::id(&vault), 0, 0, ALICE, 100, 0);

    schedule_tree(&mut vault, &f, root, 2, 100, 0, vector[]);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::ERoundMismatch, location = blast_vault::holder_rewards)]
fun the_zero_root_cannot_be_scheduled() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_tree(&mut vault, &f, zero_root(), 1, 100, 0, vector[]);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[allow(deprecated_usage)]
#[expected_failure(abort_code = blast_vault::errors::EUnprovenRound, location = blast_vault::holder_rewards)]
fun a_round_cannot_be_scheduled_without_its_proof() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    let root = leaf(object::id(&vault), 0, 0, ALICE, 100, 0);

    holder_rewards::schedule_round(
        &mut vault,
        &rewards_admin(),
        f.version(),
        0,
        0,
        100,
        root,
        MANIFEST,
        1,
        100,
        0,
        0,
        CLAIM_WINDOW_MS,
        vault_fixture::treasury_address(),
        f.clock(),
    );

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EUnprovenRound, location = blast_vault::holder_rewards)]
fun a_round_left_scheduled_by_version_1_cannot_publish() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 1_000, 0);
    vault.schedule_round_publication(version_1_terms(zero_root(), 2), f.clock());

    let f = publish_after_delay(&mut scenario, f, &mut vault);

    abort_with_vault(scenario, f, vault)
}

#[test]
fun scheduling_again_replaces_a_round_left_by_version_1() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 1_000, 0);
    vault.schedule_round_publication(version_1_terms(zero_root(), 2), f.clock());

    schedule(&mut vault, &f, 0, 0, 100, 150, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.next_round(), 1);
    assert!(vault.take_proven_root().is_none());
    finish_vault(scenario, f, vault);
}

#[test]
/// A round shared before the upgrade has a plain root, 32-byte proofs, and no marker.
fun a_round_published_by_version_1_keeps_paying_and_closing() {
    let (mut scenario, mut f, mut vault, mut round, _) = two_leaf_round();
    let vault_id = object::id(&vault);
    let alice = holder_rewards::reward_leaf_for_testing(vault_id, 0, 0, ALICE, 100, 10);
    let bob = holder_rewards::reward_leaf_for_testing(vault_id, 0, 1, BOB, 50, 10);
    round.as_version_1_for_testing(merkle::node(alice, bob));

    round.claim(f.version(), 0, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());
    round.claim(f.version(), 1, BOB, 50, 10, vector[alice], f.clock(), scenario.ctx());
    // Such a leaf may name an object that cannot redeem a credit, so Quote arrives as a coin.
    scenario.next_tx(RELAYER);
    assert_eq!(vault_fixture::take_coin_value<QUOTE>(&scenario, ALICE), 10);
    assert_eq!(vault_fixture::take_coin_value<QUOTE>(&scenario, BOB), 10);
    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 1, scenario.ctx());
    scenario.next_tx(RELAYER);
    assert_eq!(
        vault_fixture::take_coin_value<QUOTE>(&scenario, vault_fixture::treasury_address()),
        1,
    );
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);
    round.close_round(f.version(), &mut vault, f.clock(), scenario.ctx());

    let (unreserved_meme, unreserved_quote) = vault.rewards_balances();
    assert_eq!(vector[unreserved_meme, unreserved_quote], vector[850, 979]);
    finish_vault(scenario, f, vault);
}

#[test]
fun every_leaf_of_a_proven_round_is_paid_in_full() {
    let (mut scenario, f, vault, mut round, bob) = two_leaf_round();
    let alice = entry(object::id(&vault), 0, ALICE, 100, 10);

    round.claim(f.version(), 1, BOB, 50, 10, vector[alice], f.clock(), scenario.ctx());
    round.claim(f.version(), 0, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());

    let (round_meme, round_quote, _) = round.round_balances_for_testing();
    assert_eq!(vector[round_meme, round_quote], vector[0, 0]);
    finish(scenario, f, vault, round);
}

// Gas reserve

#[test]
fun settling_the_gas_reserve_credits_the_treasury_and_returns_the_rest_at_once() {
    let (mut scenario, f, mut vault, mut round, _) = two_leaf_round();

    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 1, scenario.ctx());

    let (_, _, gas_reserve) = round.round_balances_for_testing();
    assert!(gas_reserve.is_none());
    let (_, unreserved_quote) = vault.rewards_balances();
    assert_eq!(unreserved_quote, 979);
    assert_eq!(event::events_by_type<GasReserveSettled<VAULT_FIXTURE, QUOTE>>().length(), 1);
    scenario.next_tx(RELAYER);
    assert_eq!(
        vault_fixture::take_credit_value<QUOTE>(&scenario, vault_fixture::treasury_address()),
        1,
    );
    finish(scenario, f, vault, round);
}

#[test]
fun a_restricted_treasury_cannot_delay_the_unused_reserve_return() {
    let treasury = vault_fixture::treasury_address();
    let (mut scenario, cap) = vault_fixture::begin_with_restricted_quote(treasury);
    let (f, mut vault) = start_with_rewards(&mut scenario, 0, 110);
    schedule(&mut vault, &f, 0, 0, 100, 0, 100, 10);
    let f = publish_after_delay(&mut scenario, f, &mut vault);
    let mut round = take_round(&scenario);
    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 4, scenario.ctx());

    let (_, unreserved_quote) = vault.rewards_balances();
    assert_eq!(unreserved_quote, 6);
    round.claim(f.version(), 0, ALICE, 0, 100, vector[], f.clock(), scenario.ctx());
    scenario.next_tx(RELAYER);
    assert!(!vault_fixture::has_coin<QUOTE>(treasury));
    assert_eq!(vault_fixture::take_credit_value<QUOTE>(&scenario, treasury), 4);
    assert!(!vault_fixture::has_coin<VAULT_FIXTURE>(ALICE));
    assert_eq!(vault_fixture::take_credit_value<QUOTE>(&scenario, ALICE), 100);
    destroy(cap);
    finish(scenario, f, vault, round);
}

#[test]
fun an_unsettled_gas_reserve_returns_at_close() {
    let (mut scenario, mut f, mut vault, round, _) = two_leaf_round();
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);

    round.close_round(f.version(), &mut vault, f.clock(), scenario.ctx());

    let (unreserved_meme, unreserved_quote) = vault.rewards_balances();
    assert_eq!(vector[unreserved_meme, unreserved_quote], vector[1_000, 1_000]);
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EReserveSettled, location = blast_vault::holder_rewards)]
fun the_gas_reserve_settles_once() {
    let (mut scenario, f, mut vault, mut round, _) = two_leaf_round();
    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 0, scenario.ctx());

    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 0, scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EOverReserve, location = blast_vault::holder_rewards)]
fun a_reimbursement_above_the_reserve_is_rejected() {
    let (mut scenario, f, mut vault, mut round, _) = two_leaf_round();

    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 2, scenario.ctx());

    abort_with(scenario, f, vault, round)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EWrongVault, location = blast_vault::holder_rewards)]
fun the_gas_reserve_cannot_settle_into_another_vault() {
    let (mut scenario, mut f, vault, mut round, _) = two_leaf_round();
    f.admit_terms_witness<TestVenue>();
    let terms = f.terms_sealed_by(vault_fixture::venue(), owner_split());
    let mut other = f.new_vault(terms, scenario.ctx());

    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut other, 1, scenario.ctx());

    destroy(other);
    abort_with(scenario, f, vault, round)
}

// Scheduling against the vault

#[test]
#[expected_failure(abort_code = blast_vault::errors::EWrongRound, location = blast_vault::holder_rewards)]
fun a_round_must_carry_the_next_number() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 100);

    schedule(&mut vault, &f, 1, 0, 100, 100, 0, 0);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EOverlappingInterval, location = blast_vault::holder_rewards)]
fun a_round_cannot_start_before_the_previous_one_ended() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 200, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    schedule(&mut vault, &f, 1, 99, 200, 100, 0, 0);

    abort_with_vault(scenario, f, vault)
}

#[test]
fun a_round_may_start_where_the_previous_one_ended() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 200, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    schedule(&mut vault, &f, 1, 100, 200, 100, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.next_round(), 2);
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInsufficientBudget, location = blast_vault::holder_rewards)]
fun a_round_cannot_schedule_beyond_the_unreserved_rewards() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 100);

    schedule(&mut vault, &f, 0, 0, 100, 100, 100, 1);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInsufficientBudget, location = blast_vault::holder_rewards)]
fun a_round_cannot_publish_beyond_the_rewards_left_at_publication() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    let (meme, quote) = vault.withdraw_rewards_for_testing(1, 0);
    destroy(meme);
    destroy(quote);
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::ETreasuryChanged, location = blast_vault::holder_rewards)]
fun a_round_cannot_publish_after_the_treasury_changed() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    f.change_treasury(RELAYER);

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed)]
fun a_round_cannot_publish_before_its_delay() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS - 1);

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EClaimDeadlineOverflow, location = blast_vault::holder_rewards)]
fun a_claim_window_past_the_end_of_time_is_rejected_at_publication() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    // The first moment at which the longest window no longer fits.
    let publishes_at_ms = std::u64::max_value!() - MAX_CLAIM_WINDOW_MS + 1;
    f.clock_mut().set_for_testing(publishes_at_ms - ROUND_DELAY_MS);
    schedule_with_window(&mut vault, &f, 100, MAX_CLAIM_WINDOW_MS);
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun the_admin_pause_stops_round_scheduling() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);

    abort_with_vault(scenario, f, vault)
}

// Cancellation and delay changes

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_action)]
fun a_cancelled_round_cannot_publish() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    holder_rewards::cancel_round(&mut vault, &cancel_admin(), f.version());
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EWrongRoundProposal, location = blast_vault::vault)]
fun cancelling_a_round_cannot_discard_a_delay_change() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    holder_rewards::schedule_round_delay(&mut vault, &rewards_admin(), f.version(), 1, f.clock());

    holder_rewards::cancel_round(&mut vault, &cancel_admin(), f.version());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EWrongRoundProposal, location = blast_vault::vault)]
fun cancelling_a_delay_change_cannot_discard_a_round() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);

    holder_rewards::cancel_round_delay(&mut vault, &cancel_admin(), f.version());

    abort_with_vault(scenario, f, vault)
}

#[test]
fun a_round_delay_change_applies_after_the_current_delay() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    holder_rewards::schedule_round_delay(&mut vault, &rewards_admin(), f.version(), 1, f.clock());
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);
    holder_rewards::apply_round_delay(&mut vault, f.version(), f.clock());

    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    f.clock_mut().increment_for_testing(1);
    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    assert_eq!(vault.round_publication_for_testing().delay_ms(), 1);
    assert_eq!(vault.next_round(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_action)]
fun a_cancelled_delay_change_cannot_apply() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    holder_rewards::schedule_round_delay(&mut vault, &rewards_admin(), f.version(), 1, f.clock());
    holder_rewards::cancel_round_delay(&mut vault, &cancel_admin(), f.version());
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);

    holder_rewards::apply_round_delay(&mut vault, f.version(), f.clock());

    abort_with_vault(scenario, f, vault)
}

// Static round terms

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidCommitment, location = blast_vault::vault)]
fun a_root_of_the_wrong_length_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_tree(&mut vault, &f, x"00", 1, 100, 0, vector[]);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidLeafCount, location = blast_vault::vault)]
fun a_round_without_leaves_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_tree(&mut vault, &f, zero_root(), 0, 100, 0, vector[]);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EInvalidLeafCount, location = blast_vault::vault)]
fun a_round_above_the_leaf_maximum_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_tree(&mut vault, &f, zero_root(), 65_537, 100, 0, vector[]);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EEmptyBudget, location = blast_vault::vault)]
fun a_round_without_a_budget_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule(&mut vault, &f, 0, 0, 100, 0, 0, 0);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EEmptyInterval, location = blast_vault::vault)]
fun a_round_over_an_empty_interval_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule(&mut vault, &f, 0, 100, 100, 100, 0, 0);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EBudgetOverflow, location = blast_vault::vault)]
fun a_quote_budget_and_reserve_that_overflow_are_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule(&mut vault, &f, 0, 0, 100, 0, std::u64::max_value!(), 1);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EGasReserveTooLarge, location = blast_vault::vault)]
fun a_gas_reserve_above_ten_percent_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 0, 1_000);

    schedule(&mut vault, &f, 0, 0, 100, 0, 100, 11);

    abort_with_vault(scenario, f, vault)
}

#[test]
fun a_gas_reserve_of_exactly_ten_percent_schedules() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 0, 1_000);

    schedule(&mut vault, &f, 0, 0, 100, 0, 100, 10);

    assert!(vault.round_publication_for_testing().pending().is_some());
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EZeroTreasury, location = blast_vault::vault)]
fun a_round_expecting_the_zero_treasury_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_for_treasury(&mut vault, &f, 100, CLAIM_WINDOW_MS, @0x0);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EClaimWindowTooShort, location = blast_vault::vault)]
fun a_claim_window_below_one_day_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_with_window(&mut vault, &f, 100, MIN_CLAIM_WINDOW_MS - 1);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EClaimWindowTooLong, location = blast_vault::vault)]
fun a_claim_window_above_one_year_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_with_window(&mut vault, &f, 100, MAX_CLAIM_WINDOW_MS + 1);

    abort_with_vault(scenario, f, vault)
}

#[test]
fun a_claim_window_of_exactly_one_day_publishes() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_with_window(&mut vault, &f, 100, MIN_CLAIM_WINDOW_MS);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.next_round(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
fun a_round_ending_at_the_clocks_checkpoint_ceiling_publishes() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule(&mut vault, &f, 0, 0, START_MS / 100, 100, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.last_checkpoint(), option::some(START_MS / 100));
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EFutureCheckpoint, location = blast_vault::holder_rewards)]
fun a_round_ending_above_the_clocks_checkpoint_ceiling_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule(&mut vault, &f, 0, 0, START_MS / 100 + 1, 100, 0, 0);

    abort_with_vault(scenario, f, vault)
}

#[test]
fun a_claim_window_of_exactly_one_year_publishes() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_with_window(&mut vault, &f, 100, MAX_CLAIM_WINDOW_MS);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.next_round(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::ETreasuryChanged, location = blast_vault::holder_rewards)]
fun a_round_cannot_schedule_for_a_wrong_treasury() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    schedule_for_treasury(&mut vault, &f, 100, CLAIM_WINDOW_MS, RELAYER);

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::ETreasuryChanged, location = blast_vault::holder_rewards)]
fun a_pending_treasury_does_not_admit_another_address() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    f.schedule_treasury(RELAYER);

    schedule_for_treasury(&mut vault, &f, 100, CLAIM_WINDOW_MS, BOB);

    abort_with_vault(scenario, f, vault)
}

#[test]
fun a_round_for_the_current_treasury_publishes_while_a_change_is_pending() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    f.schedule_treasury(RELAYER);

    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.next_round(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
fun a_round_for_the_pending_treasury_publishes_once_the_change_applies() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    f.schedule_treasury(RELAYER);

    schedule_for_treasury(&mut vault, &f, 100, CLAIM_WINDOW_MS, RELAYER);
    f.apply_treasury();
    let f = publish_after_delay(&mut scenario, f, &mut vault);

    assert_eq!(vault.next_round(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun the_admin_pause_stops_round_publication() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    schedule(&mut vault, &f, 0, 0, 100, 100, 0, 0);
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    holder_rewards::publish_round(&mut vault, f.version(), f.treasury(), f.clock(), scenario.ctx());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun the_admin_pause_stops_round_delay_changes() {
    let mut scenario = vault_fixture::begin();
    let (mut f, mut vault) = start_with_rewards(&mut scenario, 100, 0);
    holder_rewards::schedule_round_delay(&mut vault, &rewards_admin(), f.version(), 1, f.clock());
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    holder_rewards::apply_round_delay(&mut vault, f.version(), f.clock());

    abort_with_vault(scenario, f, vault)
}

#[test]
fun the_admin_pause_preserves_bounded_gas_settlement() {
    let (mut scenario, mut f, mut vault, mut round, _) = two_leaf_round();
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());

    round.settle_gas_reserve(&rewards_admin(), f.version(), &mut vault, 1, scenario.ctx());

    let (_, _, reserve) = round.round_balances_for_testing();
    assert!(reserve.is_none());
    finish(scenario, f, vault, round);
}

#[test]
fun the_admin_pause_never_stops_closing_a_round() {
    let (mut scenario, mut f, mut vault, round, _) = two_leaf_round();
    package_admin::pause(f.version_mut(), &pause_admin(), constants::admin_pause_bit!());
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);

    round.close_round(f.version(), &mut vault, f.clock(), scenario.ctx());

    assert_eq!(vault.next_round(), 1);
    finish_vault(scenario, f, vault);
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_action)]
fun cancelling_without_a_scheduled_round_is_rejected() {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 100, 0);

    holder_rewards::cancel_round(&mut vault, &cancel_admin(), f.version());

    abort_with_vault(scenario, f, vault)
}

#[test]
#[expected_failure(abort_code = blast_vault::errors::EClaimsClosed, location = blast_vault::holder_rewards)]
/// The deadline is checked before the index, so a late claim reports the closed window.
fun a_late_claim_reports_the_deadline_before_the_index() {
    let (mut scenario, mut f, vault, mut round, bob) = two_leaf_round();
    f.clock_mut().increment_for_testing(CLAIM_WINDOW_MS);

    round.claim(f.version(), 2, ALICE, 100, 10, vector[bob], f.clock(), scenario.ctx());

    abort_with(scenario, f, vault, round)
}

// === Test Helpers ===

/// A fixture with an owner-only vault holding `meme` and `quote` of unreserved holder rewards.
fun start_with_rewards(
    scenario: &mut Scenario,
    meme: u64,
    quote: u64,
): (VaultFixture, Vault<VAULT_FIXTURE, QUOTE>) {
    let mut f = vault_fixture::start(scenario);
    f.clock_mut().set_for_testing(START_MS);
    let terms = f.terms_for(owner_split(), 0, 0, false, false);
    f.share_vault(scenario, terms, 0, 0);
    let mut vault = vault_fixture::take_vault(scenario);
    let rewards_meme = f.meme(meme);
    vault.fund_rewards_for_testing(rewards_meme, balance::create_for_testing(quote));

    (f, vault)
}

/// A published round 0 over two leaves, Alice's (100, 10) at index 0 and Bob's (50, 10) at index
/// 1, with a one-unit gas reserve; returns Bob's tree entry, the proof for Alice's claim.
fun two_leaf_round(): (
    Scenario,
    VaultFixture,
    Vault<VAULT_FIXTURE, QUOTE>,
    Round<VAULT_FIXTURE, QUOTE>,
    vector<u8>,
) {
    let mut scenario = vault_fixture::begin();
    let (f, mut vault) = start_with_rewards(&mut scenario, 1_000, 1_000);
    let vault_id = object::id(&vault);
    let (alice, bob) = (entry(vault_id, 0, ALICE, 100, 10), entry(vault_id, 1, BOB, 50, 10));
    schedule_two_leaves(&mut vault, &f, merkle::node(alice, bob), 150, 20, alice);
    let f = publish_after_delay(&mut scenario, f, &mut vault);
    let round = take_round(&scenario);

    (scenario, f, vault, round, bob)
}

/// Schedules a round paying its whole budget to Alice in one leaf.
fun schedule(
    vault: &mut Vault<VAULT_FIXTURE, QUOTE>,
    f: &VaultFixture,
    number: u64,
    start_checkpoint: u64,
    end_checkpoint: u64,
    meme_amount: u64,
    quote_amount: u64,
    gas_reserve_amount: u64,
) {
    let root = leaf(object::id(vault), number, 0, ALICE, meme_amount, quote_amount);

    holder_rewards::schedule_proven_round(
        vault,
        &rewards_admin(),
        f.version(),
        f.treasury(),
        number,
        start_checkpoint,
        end_checkpoint,
        root,
        MANIFEST,
        1,
        meme_amount,
        quote_amount,
        gas_reserve_amount,
        CLAIM_WINDOW_MS,
        vault_fixture::treasury_address(),
        ALICE,
        meme_amount,
        quote_amount,
        vector[],
        f.clock(),
    );
}

/// Schedules round 0 over two leaves, opening Bob's (50, 10) at index 1 beside `alice`'s entry.
fun schedule_two_leaves(
    vault: &mut Vault<VAULT_FIXTURE, QUOTE>,
    f: &VaultFixture,
    root: vector<u8>,
    meme_amount: u64,
    quote_amount: u64,
    alice: vector<u8>,
) {
    holder_rewards::schedule_proven_round(
        vault,
        &rewards_admin(),
        f.version(),
        f.treasury(),
        0,
        0,
        100,
        root,
        MANIFEST,
        2,
        meme_amount,
        quote_amount,
        1,
        CLAIM_WINDOW_MS,
        vault_fixture::treasury_address(),
        BOB,
        50,
        10,
        vector[alice],
        f.clock(),
    );
}

/// Schedules round 0 with an arbitrary root and leaf count, opening Alice's leaf for the budget.
fun schedule_tree(
    vault: &mut Vault<VAULT_FIXTURE, QUOTE>,
    f: &VaultFixture,
    root: vector<u8>,
    leaf_count: u64,
    meme_amount: u64,
    quote_amount: u64,
    proof: vector<vector<u8>>,
) {
    holder_rewards::schedule_proven_round(
        vault,
        &rewards_admin(),
        f.version(),
        f.treasury(),
        0,
        0,
        100,
        root,
        MANIFEST,
        leaf_count,
        meme_amount,
        quote_amount,
        0,
        CLAIM_WINDOW_MS,
        vault_fixture::treasury_address(),
        ALICE,
        meme_amount,
        quote_amount,
        proof,
        f.clock(),
    );
}

/// Schedules round 0 for `meme_amount` with a claim window of `claim_window_duration_ms`.
fun schedule_with_window(
    vault: &mut Vault<VAULT_FIXTURE, QUOTE>,
    f: &VaultFixture,
    meme_amount: u64,
    claim_window_duration_ms: u64,
) {
    schedule_for_treasury(
        vault,
        f,
        meme_amount,
        claim_window_duration_ms,
        vault_fixture::treasury_address(),
    );
}

/// Schedules round 0 for `meme_amount`, expecting `expected_treasury` at publication.
fun schedule_for_treasury(
    vault: &mut Vault<VAULT_FIXTURE, QUOTE>,
    f: &VaultFixture,
    meme_amount: u64,
    claim_window_duration_ms: u64,
    expected_treasury: address,
) {
    let root = leaf(object::id(vault), 0, 0, ALICE, meme_amount, 0);

    holder_rewards::schedule_proven_round(
        vault,
        &rewards_admin(),
        f.version(),
        f.treasury(),
        0,
        0,
        100,
        root,
        MANIFEST,
        1,
        meme_amount,
        0,
        0,
        claim_window_duration_ms,
        expected_treasury,
        ALICE,
        meme_amount,
        0,
        vector[],
        f.clock(),
    );
}

/// The terms version 1 would have scheduled for `root` over `leaf_count` leaves and 150 Meme.
fun version_1_terms(root: vector<u8>, leaf_count: u64): RoundTerms {
    vault::new_round_terms(
        0,
        0,
        100,
        root,
        MANIFEST,
        leaf_count,
        150,
        0,
        0,
        CLAIM_WINDOW_MS,
        vault_fixture::treasury_address(),
    )
}

/// Waits out the round delay, publishes the scheduled round, and moves to the next transaction.
fun publish_after_delay(
    scenario: &mut Scenario,
    mut f: VaultFixture,
    vault: &mut Vault<VAULT_FIXTURE, QUOTE>,
): VaultFixture {
    f.clock_mut().increment_for_testing(ROUND_DELAY_MS);
    holder_rewards::publish_round(vault, f.version(), f.treasury(), f.clock(), scenario.ctx());
    scenario.next_tx(vault_fixture::sender());

    f
}

fun take_round(scenario: &Scenario): Round<VAULT_FIXTURE, QUOTE> {
    scenario.take_shared<Round<VAULT_FIXTURE, QUOTE>>()
}

fun leaf(
    vault_id: ID,
    round_number: u64,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
): vector<u8> {
    holder_rewards::proven_reward_leaf_for_testing(
        vault_id,
        round_number,
        index,
        beneficiary,
        meme_amount,
        quote_amount,
    )
}

/// The round 0 tree entry of one allocation.
fun entry(
    vault_id: ID,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
): vector<u8> {
    reward_tree::entry(
        leaf(vault_id, 0, index, beneficiary, meme_amount, quote_amount),
        meme_amount,
        quote_amount,
    )
}

fun zero_root(): vector<u8> {
    x"0000000000000000000000000000000000000000000000000000000000000000"
}

fun finish(
    scenario: Scenario,
    f: VaultFixture,
    vault: Vault<VAULT_FIXTURE, QUOTE>,
    round: Round<VAULT_FIXTURE, QUOTE>,
) {
    test_scenario::return_shared(round);
    finish_vault(scenario, f, vault);
}

fun finish_vault(scenario: Scenario, f: VaultFixture, vault: Vault<VAULT_FIXTURE, QUOTE>) {
    test_scenario::return_shared(vault);
    f.end();
    scenario.end();
}

/// Ends an expected-failure test that should have aborted before this point.
fun abort_with(
    _: Scenario,
    _: VaultFixture,
    _: Vault<VAULT_FIXTURE, QUOTE>,
    _: Round<VAULT_FIXTURE, QUOTE>,
) {
    abort
}

/// Ends an expected-failure test that should have aborted before this point.
fun abort_with_vault(_: Scenario, _: VaultFixture, _: Vault<VAULT_FIXTURE, QUOTE>) {
    abort
}

fun rewards_admin(): AdminWitness<RewardsAdmin> { blast_acl::witness_for_testing() }

fun cancel_admin(): AdminWitness<CancelAdmin> { blast_acl::witness_for_testing() }

fun pause_admin(): AdminWitness<PauseAdmin<BLAST_VAULT_PACKAGE>> {
    blast_acl::witness_for_testing()
}

// === Imports ===

use blast_admin::{blast_acl::{Self, AdminWitness}, package_admin::{Self, PauseAdmin}};

use blast_core::{blast_domain::{CancelAdmin, RewardsAdmin}, merkle};

use blast_partners::blast_partners::PayoutCredit;

use blast_vault::{
    blast_vault_events::{GasReserveSettled, RewardClaimed, RoundClosed, RoundPublished},
    blast_vault_package::BLAST_VAULT_PACKAGE,
    constants,
    holder_rewards::{Self, Round},
    reward_tree,
    vault::{Self, RoundTerms, Vault},
    vault_fixture::{Self, QUOTE, TestVenue, VAULT_FIXTURE, VaultFixture, owner_split}
};

use std::unit_test::{assert_eq, destroy};

use sui::{balance, coin, deny_list::DenyList, event, test_scenario::{Self, Scenario}};
