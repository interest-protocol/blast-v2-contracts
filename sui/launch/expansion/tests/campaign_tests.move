// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_expansion::campaign_tests;

// === Constants ===

const DIGEST: vector<u8> = x"0101010101010101010101010101010101010101010101010101010101010101";

// === Tests ===

#[test]
fun worker_receives_budget_once_and_fee_waits_for_verification() {
    let mut f = start_campaign();
    f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4);
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(324));
    f.next_tx!(@1, |f| f.configure<WrappedEth>(72, @12, 1, 4, 0, 0, @5, @6, @7));
    f.next_tx!(@9, |f| f.donate<Usdc>(1));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@2, |f| assert!(f.payout<Usdc>() == 300));
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @22, DIGEST));
    f.next_tx!(@4, |f| assert!(f.payout<Usdc>() == 25));
    f.end();
}


#[test]
fun one_coin_can_expand_to_two_chains_with_different_payments() {
    let mut f = start_campaign();
    f.configure<Usdc>(72, @11, 1, 200, 0, 25, @2, @3, @4);
    f.next_tx!(@1, |f| f.configure<WrappedEth>(2, @12, 1, 10, 0, 0, @5, @6, @7));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@1, |f| f.open<WrappedEth>(2));
    f.next_tx!(@8, |f| f.donate<Usdc>(225));
    f.next_tx!(@9, |f| f.donate<WrappedEth>(10));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@5, |f| f.dispatch<WrappedEth>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @22, DIGEST));
    f.next_tx!(@6, |f| f.settle<WrappedEth>(@21, @22, DIGEST));
    f.next_tx!(@2, |f| assert!(f.payout<Usdc>() == 200));
    f.next_tx!(@5, |f| assert!(f.payout<WrappedEth>() == 10));
    f.next_tx!(@4, |f| assert!(f.payout<Usdc>() == 25));
    f.next_tx!(@7, |f| f.assert_no_payout<WrappedEth>());
    f.end();
}

#[test]
fun admin_can_replace_the_payment_type_and_use_maximum_target() {
    let mut f = start_campaign();
    f.configure<Usdc>(72, @11, 1, 2, 0, 1, @2, @3, @4);
    f.next_tx!(@1, |f| f.configure<WrappedEth>(72, @12, 1, std::u64::max_value!() - 1, 0, 1, @5, @6, @7));
    f.next_tx!(@1, |f| f.open<WrappedEth>(72));
    f.next_tx!(@9, |f| f.donate<WrappedEth>(std::u64::max_value!()));
    f.next_tx!(@5, |f| f.dispatch<WrappedEth>());
    f.next_tx!(@5, |f| assert!(f.payout<WrappedEth>() == std::u64::max_value!() - 1));
    f.next_tx!(@6, |f| f.settle<WrappedEth>(@21, @22, DIGEST));
    f.next_tx!(@7, |f| assert!(f.payout<WrappedEth>() == 1));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidDestination, location = blast_expansion::blast_routes)]
fun rejects_local_domain_before_recipients() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(21, @11, 10, 200, 100, 25, @2, @2, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidDestination, location = blast_expansion::blast_routes)]
fun rejects_empty_quote() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @0, 10, 200, 100, 25, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidRecipients, location = blast_expansion::blast_routes)]
fun rejects_worker_as_verifier() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @2, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidRecipients, location = blast_expansion::blast_routes)]
fun rejects_missing_treasury() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @0));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidBudget, location = blast_expansion::blast_routes)]
fun rejects_missing_liquidity() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 0, 100, 25, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidBudget, location = blast_expansion::blast_routes)]
fun rejects_overflow_before_minimum() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 0, std::u64::max_value!(), 0, 1, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidMinimum, location = blast_expansion::blast_routes)]
fun rejects_zero_minimum() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 0, 1, 0, 0, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EInvalidMinimum, location = blast_expansion::blast_routes)]
fun rejects_unreachable_minimum() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 11, 10, 0, 0, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EUnchangedRoute, location = blast_expansion::blast_expansion)]
fun rejects_noop() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EWrongPayment, location = blast_expansion::blast_expansion)]
fun rejects_primitive() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<u64>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EMissingRoute, location = blast_expansion::blast_expansion)]
fun requires_route() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EWrongPayment, location = blast_expansion::blast_expansion)]
fun rejects_wrong_payment_type() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<WrappedEth>(72));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EAlreadyOpened, location = blast_expansion::blast_expansion)]
fun payment_change_cannot_duplicate_campaign() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@1, |f| f.configure<WrappedEth>(72, @12, 1, 10, 0, 0, @5, @6, @7));
    f.next_tx!(@1, |f| f.open<WrappedEth>(72));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadAmount, location = blast_expansion::blast_expansion)]
fun rejects_zero_donation() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(0));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadAmount, location = blast_expansion::blast_expansion)]
fun rejects_below_minimum() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(9));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadAmount, location = blast_expansion::blast_expansion)]
fun rejects_stale_last_donation() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(324));
    f.next_tx!(@9, |f| f.donate<Usdc>(10));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EClosed, location = blast_expansion::blast_expansion)]
fun full_campaign_rejects_even_zero() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@8, |f| f.donate<Usdc>(0));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EClosed, location = blast_expansion::blast_expansion)]
fun cannot_reopen_after_dispatch() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@8, |f| f.donate<Usdc>(300));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::ENotFunded, location = blast_expansion::blast_expansion)]
fun rejects_early_dispatch() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(324));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::ENotDispatched, location = blast_expansion::blast_expansion)]
fun requires_dispatch_before_proof() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@3, |f| f.settle<Usdc>(@0, @0, vector[]));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EWrongCampaign, location = blast_expansion::blast_expansion)]
fun rejects_foreign_worker_before_balance() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@1, |f| f.configure<WrappedEth>(2, @12, 1, 10, 0, 0, @5, @6, @7));
    f.next_tx!(@1, |f| f.open<WrappedEth>(2));
    f.next_tx!(@5, |f| f.dispatch<Usdc>());
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EWrongCampaign, location = blast_expansion::blast_expansion)]
fun rejects_foreign_verifier_before_proof() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@1, |f| f.configure<WrappedEth>(2, @12, 1, 10, 0, 0, @5, @6, @7));
    f.next_tx!(@1, |f| f.open<WrappedEth>(2));
    f.next_tx!(@6, |f| f.settle<Usdc>(@0, @0, vector[]));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadSettlement, location = blast_expansion::blast_expansion)]
fun rejects_empty_digest() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @22, vector[]));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadSettlement, location = blast_expansion::blast_expansion)]
fun rejects_zero_digest() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @22, x"0000000000000000000000000000000000000000000000000000000000000000"));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadSettlement, location = blast_expansion::blast_expansion)]
fun rejects_identical_destinations() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @21, DIGEST));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::EBadSettlement, location = blast_expansion::blast_expansion)]
fun rejects_quote_as_meme() {
    let mut f = start_campaign();
    f.next_tx!(@1, |f| f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4));
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@11, @22, DIGEST));
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_expansion::errors::ETokenUsed, location = blast_expansion::blast_expansion)]
fun cannot_reuse_a_token_on_the_same_chain() {
    let mut f = start_campaign();
    f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4);
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@8, |f| f.donate<Usdc>(325));
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @22, DIGEST));
    f.next_tx!(@1, |f| f.open_second_meme());
    f.next_tx!(@2, |f| f.dispatch_second());
    f.next_tx!(@3, |f| f.settle_second(DIGEST));
    f.end();
}

#[test]
fun events_reconstruct_budget_and_completion() {
    let mut f = start_campaign();
    let terms = blast_routes::new(72, @11, 10, 200, 100, 25, @2, @3, @4);
    f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4);
    assert!(events_by_type() == vector[events::route_for_testing<Usdc>(terms)]);
    let vault = most_recent_id_shared<Vault<VAULT_FIXTURE, QUOTE>>().destroy_some();
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    let opened = events_by_type<Opened<VAULT_FIXTURE, Usdc>>();
    let campaign = opened[0].opened_campaign();
    assert!(opened == vector[
        events::opened_for_testing<VAULT_FIXTURE, Usdc>(campaign, vault, vault_fixture::pool_id(), 72),
    ]);
    f.next_tx!(@8, |f| f.donate<Usdc>(10));
    assert!(events_by_type() == vector[events::donation_for_testing(campaign, 10, 10)]);
    f.next_tx!(@9, |f| f.donate<Usdc>(315));
    assert!(events_by_type() == vector[events::donation_for_testing(campaign, 315, 325)]);
    f.next_tx!(@2, |f| f.dispatch<Usdc>());
    assert!(events_by_type() == vector[events::dispatch_for_testing(campaign, 300)]);
    f.next_tx!(@4, |f| f.assert_no_payout<Usdc>());
    f.next_tx!(@3, |f| f.settle<Usdc>(@21, @22, DIGEST));
    assert!(events_by_type() == vector[events::settlement_for_testing(campaign, @21, @22, DIGEST, 25)]);
    f.end();
}

#[test]
#[expected_failure(abort_code = sui::test_scenario::EEmptyInventory, location = sui::test_scenario)]
fun worker_cannot_open_an_unapproved_second_coin() {
    let mut f = start_campaign();
    f.configure<Usdc>(72, @11, 10, 200, 100, 25, @2, @3, @4);
    f.next_tx!(@1, |f| f.open<Usdc>(72));
    f.next_tx!(@2, |f| f.open_second_meme());
    f.end();
}

// === Imports ===

use sui::{event::events_by_type, test_scenario::most_recent_id_shared};
use blast_vault::{vault::Vault, vault_fixture::{Self, VAULT_FIXTURE, QUOTE}};
use blast_expansion::{
    blast_expansion_events::{Self as events, Opened},
    blast_routes,
    campaign_fixture::{start_campaign, Usdc, WrappedEth},
};
