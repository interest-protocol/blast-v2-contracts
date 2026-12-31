// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::errors_tests;

// === Tests ===

#[test]
fun shared_error_codes_are_stable() {
    assert_eq!(errors::zero_amount!(), 0);
    assert_eq!(errors::invalid_share_amount!(), 1);
    assert_eq!(errors::zero_blast_shares!(), 2);
    assert_eq!(errors::zero_sui_redemption!(), 3);
    assert_eq!(errors::validator_not_accepted!(), 4);
    assert_eq!(errors::validator_not_active!(), 5);
    assert_eq!(errors::nonzero_initial_supply!(), 6);
    assert_eq!(errors::slippage_exceeded!(), 7);
    assert_eq!(errors::insufficient_native_redemption!(), 8);
    assert_eq!(errors::blast_assets_depleted!(), 9);
    assert_eq!(errors::bootstrap_below_native_minimum!(), 10);
    assert_eq!(errors::redeem_fee_above_maximum!(), 11);
    assert_eq!(errors::fun_backing_below_supply!(), 12);
    assert_eq!(errors::stale_exchange_rate!(), 13);
    assert_eq!(errors::blast_deposit_below_native_minimum!(), 14);
    assert_eq!(errors::blast_deposit_not_active!(), 15);
    assert_eq!(errors::wrong_receipt_vault!(), 16);
    assert_eq!(errors::zero_sui_after_fee!(), 17);
    assert_eq!(errors::wrong_delegation_pool!(), 18);
    assert_eq!(errors::unguarded_delay!(), 19);
    assert_eq!(errors::max_validators_reached!(), 20);
    assert_eq!(errors::validator_still_active!(), 21);
    assert_eq!(errors::incompatible_upgrade_policy!(), 22);
    assert_eq!(errors::invalid_instant_terms!(), 23);
    assert_eq!(errors::empty_metadata_field!(), 24);
    assert_eq!(errors::invalid_metadata_url!(), 25);
    assert_eq!(errors::instant_deposit_limit_exceeded!(), 26);
    assert_eq!(errors::missing_reward_history!(), 27);
    assert_eq!(errors::posting_estimate_too_large!(), 28);
    assert_eq!(errors::delay_below_minimum!(), 29);
    assert_eq!(errors::partial_withdrawal_too_small!(), 30);
    assert_eq!(errors::reward_growth_capped!(), 31);
}

// === Imports ===

use blast_sui::errors;
use std::unit_test::assert_eq;
