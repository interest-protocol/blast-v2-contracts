// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::math_tests;

// === Constants ===

const MIST_PER_SUI: u64 = 1_000_000_000;

/// Blast backing and supply before the example's instant deposit, one SUI per share.
const EXAMPLE_BACKING: u64 = 10_000 * MIST_PER_SUI;

const EXAMPLE_DEPOSIT: u64 = 1_000 * MIST_PER_SUI;

// === Tests ===

#[test]
fun sweep_retains_exact_backing_and_cannot_repeat() {
    assert_eq!(math::sweepable_tokens(3, 1, 3, 2), 1);
    assert_eq!(math::sweepable_tokens(2, 0, 3, 2), 0);
    let max = std::u64::max_value!();
    assert_eq!(math::sweepable_tokens(7, max, 1, max), 7);
}

/// Catches assigning a later depositor any blast value earned before its deposit.
#[test]
fun later_blast_deposit_uses_current_assets_per_share() {
    assert_eq!(math::blast_shares_out_down(10, 30, 20), 6);
}

/// Catches paying a redeemer more than its floor-rounded pro-rata claim.
#[test]
fun blast_redemption_rounds_gross_sui_down() {
    assert_eq!(math::blast_gross_sui_out_down(7, 31, 20), 10);
}

/// Catches a zero-fee result for any positive redemption below one fee quantum.
#[test]
fun redemption_fee_rounds_up_to_one_mist_at_every_rate() {
    assert_eq!(math::blast_redeem_fee_up(1, constants::default_redeem_fee_bps!()), 1);
    assert_eq!(math::blast_redeem_fee_up(5_000, constants::default_redeem_fee_bps!()), 1);
    assert_eq!(math::blast_redeem_fee_up(5_001, constants::default_redeem_fee_bps!()), 2);
    assert_eq!(math::blast_redeem_fee_up(10_000, constants::max_redeem_fee_bps!()), 100);
    assert_eq!(math::blast_redeem_fee_up(10_001, constants::max_redeem_fee_bps!()), 101);
    assert_eq!(math::blast_redeem_fee_up(10_000, 0), 0);
}

/// Catches an off-by-one on operands where the floor equals the exact quotient.
#[test]
fun share_math_is_exact_when_division_has_no_remainder() {
    assert_eq!(math::blast_shares_out_down(10, 40, 20), 5);
    assert_eq!(math::blast_gross_sui_out_down(10, 40, 20), 20);
    assert_eq!(math::blast_redeem_fee_up(10_000, constants::default_redeem_fee_bps!()), 2);
    assert_eq!(math::sui_at_rate_down(6, 30, 20), 9);
    assert_eq!(math::sweepable_tokens(20, 9, 30, 20), 6);
    assert_eq!(math::pool_tokens_for_sui_up(33, 100, 165), 20);
}

/// Catches intermediate multiplication overflow at the maximum supported coin amount.
#[test]
fun share_math_supports_maximum_u64_inputs() {
    let max = std::u64::max_value!();

    assert_eq!(math::blast_shares_out_down(max, max, max), max);
    assert_eq!(math::blast_gross_sui_out_down(max, max, max), max);
    assert_eq!(math::blast_redeem_fee_up(max, constants::max_redeem_fee_bps!()), max / 100 + 1);
    assert_eq!(math::sui_at_rate_down(max, max, max), max);
    assert_eq!(math::sweepable_tokens(max, max, max, max), max);
    assert_eq!(math::pool_tokens_for_sui_up(max, max, max), max);
}

/// Catches a fee that ignores the live rate or any fee-free redemption other than a zero rate.
#[test]
fun redemption_quote_always_retains_the_live_fee() {
    let (gross, fee, net) = math::blast_redemption_quote(10, 150, 40, 2);
    assert_eq!(gross, 37);
    assert_eq!(fee, 1);
    assert_eq!(net, 36);

    let (gross, fee, net) = math::blast_redemption_quote(10, 150, 40, 100);
    assert_eq!(gross, 37);
    assert_eq!(fee, 1);
    assert_eq!(net, 36);

    let (gross, fee, net) = math::blast_redemption_quote(10, 1_500_000, 40, 100);
    assert_eq!(gross, 375_000);
    assert_eq!(fee, 3_750);
    assert_eq!(net, 371_250);

    // Presenting the whole supply is unreachable in production, and even that
    // quote pays the fee: there is no final-share exemption.
    let (gross, fee, net) = math::blast_redemption_quote(40, 123, 40, 100);
    assert_eq!(gross, 123);
    assert_eq!(fee, 2);
    assert_eq!(net, 121);

    // A zero rate is the only fee-free redemption.
    let (gross, fee, net) = math::blast_redemption_quote(10, 150, 40, 0);
    assert_eq!(gross, 37);
    assert_eq!(fee, 0);
    assert_eq!(net, 37);
}

/// Catches diverging from the native floor conversions between pool tokens and SUI.
#[test]
fun rate_conversions_mirror_native_floors() {
    assert_eq!(math::sui_at_rate_down(500_000_000, 3_000_000_001, 1_500_000_000), 1_000_000_000);
    assert_eq!(
        math::sweepable_tokens(1_500_000_000, 1_000_000_001, 3_000_000_001, 1_500_000_000),
        500_000_000,
    );
}

#[test]
fun only_rates_with_both_components_positive_are_usable() {
    assert!(math::is_usable_rate(1, 1));
    assert!(!math::is_usable_rate(0, 1));
    assert!(!math::is_usable_rate(1, 0));
    assert!(!math::is_usable_rate(0, 0));
}

#[test]
fun conversion_loss_bound_rounds_up() {
    assert_eq!(math::conversion_loss_bound_up(1, 1), 1);
    assert_eq!(math::conversion_loss_bound_up(3, 2), 2);
    assert_eq!(
        math::conversion_loss_bound_up(
            std::u64::max_value!(),
            std::u64::max_value!(),
        ),
        1,
    );
}

/// Catches requesting too few pool tokens for an exact native redemption.
#[test]
fun pool_tokens_for_sui_rounds_up_and_caps_at_held() {
    assert_eq!(math::pool_tokens_for_sui_up(10, 100, 165), 7);
    assert_eq!(math::pool_tokens_for_sui_up(165, 100, 165), 100);
    assert_eq!(math::pool_tokens_for_sui_up(1_000, 100, 165), 100);
    assert_eq!(math::pool_tokens_for_sui_up(1, 100, 0), 100);
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::math)]
fun zero_deposit_is_rejected() {
    math::blast_shares_out_down(0, 10, 10);
}

#[test]
#[expected_failure(abort_code = errors::EBlastAssetsDepleted, location = blast_sui::math)]
fun deposit_against_depleted_blast_custody_is_rejected() {
    math::blast_shares_out_down(1, 0, 1);
}

#[test]
#[expected_failure(abort_code = errors::EZeroBlastShares, location = blast_sui::math)]
fun zero_share_mint_is_rejected() {
    math::blast_shares_out_down(1, 10, 1);
}

/// Catches reintroducing a one-share-per-MIST issue against an empty supply.
#[test]
#[expected_failure(abort_code = errors::EZeroBlastShares, location = blast_sui::math)]
fun zero_supply_never_mints_shares() {
    math::blast_shares_out_down(7, 5, 0);
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::math)]
fun zero_share_redemption_is_rejected() {
    math::blast_gross_sui_out_down(0, 10, 10);
}

#[test]
#[expected_failure(abort_code = errors::EBlastAssetsDepleted, location = blast_sui::math)]
fun redemption_against_depleted_blast_custody_is_rejected() {
    math::blast_gross_sui_out_down(1, 0, 10);
}

#[test]
#[expected_failure(abort_code = errors::EInvalidShareAmount, location = blast_sui::math)]
fun redemption_above_supply_is_rejected() {
    math::blast_gross_sui_out_down(11, 10, 10);
}

#[test]
#[expected_failure(abort_code = errors::EZeroSuiRedemption, location = blast_sui::math)]
fun zero_gross_redemption_is_rejected() {
    math::blast_gross_sui_out_down(1, 1, 10);
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::math)]
fun zero_gross_fee_is_rejected() {
    math::blast_redeem_fee_up(0, 2);
}

/// One epoch of rewards at a 2% simple yearly rate on 10,000 SUI of blast backing and 355,000
/// SUI of funSUI backing posts 20 SUI, just after a 1,000 SUI instant deposit.
///
/// With the flat fee alone the depositor redeems 1,001.117 SUI at once, paid by earlier shares.
#[test]
fun the_flat_fee_alone_sells_a_share_of_the_next_posting() {
    let posting = expected_example_posting();
    assert_eq!(posting, 20 * MIST_PER_SUI);

    let (fee, charge, shares) = example_quote(0);
    assert_eq!(fee, 500_000_000);
    assert_eq!(charge, 0);
    assert_eq!(shares, 999_450_027_498);

    let (gross, exit_fee, net, earlier_value) = example_exit(shares, posting);
    assert_eq!(gross, 1_001_317_272_726);
    assert_eq!(exit_fee, 200_263_455);
    assert_eq!(net, 1_001_117_009_271);
    assert!(net > EXAMPLE_DEPOSIT);
    assert!(earlier_value < EXAMPLE_BACKING + posting);
}

/// The posting charge closes that trade: the depositor gets back less than it paid in and
/// earlier shares keep the whole 20 SUI, plus the flat fee.
#[test]
fun the_posting_charge_leaves_earlier_shares_the_next_posting() {
    let posting = expected_example_posting();

    let (fee, charge, shares) = example_quote(posting);
    assert_eq!(fee, 500_000_000);
    assert_eq!(charge, 1_814_056_900);
    assert_eq!(shares, 997_455_126_308);

    let (gross, exit_fee, net, earlier_value) = example_exit(shares, posting);
    assert_eq!(gross, 999_499_917_541);
    assert_eq!(exit_fee, 199_899_984);
    assert_eq!(net, 999_300_017_557);
    assert_eq!(earlier_value, 10_020_500_082_458);
}

/// The estimate is not a guarantee. The flat fee covers a posting a quarter above it here;
/// a posting half above it costs earlier shares 0.407 SUI.
#[test]
fun the_flat_fee_absorbs_a_posting_a_quarter_above_the_estimate() {
    let (_, _, shares) = example_quote(expected_example_posting());

    let covered = 25 * MIST_PER_SUI;
    let (_, _, _, earlier_value) = example_exit(shares, covered);
    assert!(earlier_value >= EXAMPLE_BACKING + covered);

    let larger = 30 * MIST_PER_SUI;
    let (_, _, _, earlier_value) = example_exit(shares, larger);
    assert_eq!(EXAMPLE_BACKING + larger - earlier_value, 406_904_763);
}

#[test]
fun posting_credit_rounds_up_and_never_goes_below_zero() {
    // Growth of 1/3 on 10 MIST credits 3.33 MIST.
    assert_eq!(math::posting_credit_up(10, 3, 3, 4, 3), 4);
    assert_eq!(math::posting_credit_up(10, 4, 3, 4, 3), 0);
    assert_eq!(math::posting_credit_up(10, 4, 3, 3, 3), 0);
    assert_eq!(math::posting_credit_up(0, 3, 3, 4, 3), 0);
    // Both sides stay exact far past 128 bits.
    let large = 10_000_000_000_000_000_000;
    assert_eq!(math::posting_credit_up(large, large, large, large + 1, large), 1);
}

#[test]
fun instant_quote_handles_wide_products_and_full_scale_amounts() {
    let (fee, charge, shares) = math::instant_mint_quote(
        10_000_000_000_000_000_000, 8_000_000_000_000_000_000, 8_000_000_000_000_000_000, 100, 0,
    );
    assert_eq!(fee, 100_000_000_000_000_000);
    assert_eq!(charge, 0);
    assert_eq!(shares, 9_777_777_777_777_777_777);
}

#[test]
#[expected_failure(abort_code = errors::EBlastAssetsDepleted, location = blast_sui::math)]
fun instant_fee_cannot_mask_depleted_assets() {
    math::instant_mint_quote(1_000_000_000, 0, 1, 30, 0);
}

#[test]
#[expected_failure(abort_code = errors::EZeroBlastShares, location = blast_sui::math)]
fun instant_quote_rejects_dust() {
    math::instant_mint_quote(1_000_000_000, 2_000_000_000_000_000_000, 1_000_000_000, 30, 0);
}

// === Test Helpers ===

/// The example's expected posting: one day's growth of a 2% yearly rate on all 365,000 SUI.
fun expected_example_posting(): u64 {
    math::posting_credit_up(365_000 * MIST_PER_SUI, 365_000, 365_000, 365_020, 365_000)
}

fun example_quote(posting: u64): (u64, u64, u64) {
    math::instant_mint_quote(
        EXAMPLE_DEPOSIT,
        EXAMPLE_BACKING,
        EXAMPLE_BACKING,
        constants::default_instant_fee_bps!(),
        posting,
    )
}

/// Posts `posting` after the deposit. Returns the depositor's gross, exit fee and net, then the
/// value of the earlier shares before the exit.
fun example_exit(shares: u64, posting: u64): (u64, u64, u64, u64) {
    let assets = EXAMPLE_BACKING + EXAMPLE_DEPOSIT + posting;
    let supply = EXAMPLE_BACKING + shares;
    let (gross, exit_fee, net) = math::blast_redemption_quote(
        shares, assets, supply, constants::default_redeem_fee_bps!(),
    );

    (gross, exit_fee, net, assets.mul_div(EXAMPLE_BACKING, supply))
}

// === Imports ===

use blast_sui::{constants, errors, math};

use std::unit_test::assert_eq;
