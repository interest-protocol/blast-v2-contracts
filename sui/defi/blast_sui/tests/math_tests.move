// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::math_tests;

// === Constants ===

const MIST_PER_SUI: u64 = 1_000_000_000;

/// Blast backing and supply before the example's instant deposit, one SUI per share.
const EXAMPLE_BACKING: u64 = 10_000 * MIST_PER_SUI;

const EXAMPLE_DEPOSIT: u64 = 1_000 * MIST_PER_SUI;
const EXAMPLE_POSTING: u64 = 20 * MIST_PER_SUI;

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
/// With a flat 5 basis point fee alone the depositor redeems 1,001.117 SUI at once, paid by earlier shares.
#[test]
fun a_flat_fee_alone_sells_a_share_of_the_next_posting() {
    let (fee, charge, shares) = example_quote(5, 0);
    assert_eq!(fee, 500_000_000);
    assert_eq!(charge, 0);
    assert_eq!(shares, 999_450_027_498);

    let (gross, exit_fee, net, earlier_value) = example_exit(shares, EXAMPLE_POSTING);
    assert_eq!(gross, 1_001_317_272_726);
    assert_eq!(exit_fee, 200_263_455);
    assert_eq!(net, 1_001_117_009_271);
    assert!(net > EXAMPLE_DEPOSIT);
    assert!(earlier_value < EXAMPLE_BACKING + EXAMPLE_POSTING);
}

/// The posting charge closes that trade: the depositor gets back less than it paid in and
/// earlier shares keep the whole 20 SUI, plus the flat fee and the multiplier's margin.
#[test]
fun the_posting_charge_leaves_earlier_shares_the_next_posting() {
    let estimate = expected_example_posting();
    // The estimate is 1.05 times the same growth. Rounding up twice adds one MIST.
    assert_eq!(estimate, 21 * MIST_PER_SUI + 1);

    let (fee, charge, shares) = example_quote(constants::default_instant_fee_bps!(), estimate);
    assert_eq!(fee, 2_000_000_000);
    assert_eq!(charge, 1_901_987_477);
    assert_eq!(shares, 995_709_487_927);

    let (gross, exit_fee, net, earlier_value) = example_exit(shares, EXAMPLE_POSTING);
    assert_eq!(gross, 997_909_099_817);
    assert_eq!(exit_fee, 199_581_820);
    assert_eq!(net, 997_709_517_997);
    assert_eq!(earlier_value, 10_022_090_900_182);
}

/// The estimate is not a guarantee. The default fee and multiplier cover a posting of twice the
/// recorded growth here; one of three times it costs earlier shares 1.531 SUI.
#[test]
fun the_default_margins_absorb_twice_the_recorded_growth() {
    let (_, _, shares) = example_quote(
        constants::default_instant_fee_bps!(),
        expected_example_posting(),
    );

    let double = 2 * EXAMPLE_POSTING;
    let (_, _, _, earlier_value) = example_exit(shares, double);
    assert!(earlier_value >= EXAMPLE_BACKING + double);

    let triple = 3 * EXAMPLE_POSTING;
    let (_, _, _, earlier_value) = example_exit(shares, triple);
    assert_eq!(EXAMPLE_BACKING + triple - earlier_value, 1_531_274_409);
}

/// Without a flat fee the multiplier is the whole margin, here five percent.
#[test]
fun the_multiplier_alone_absorbs_a_posting_up_to_its_margin() {
    let estimate = expected_example_posting();
    let (fee, charge, shares) = example_quote(0, estimate);
    assert_eq!(fee, 0);
    assert!(charge > 0);

    let covered = EXAMPLE_POSTING * 21 / 20;
    let (_, _, _, earlier_value) = example_exit(shares, covered);
    assert!(earlier_value >= EXAMPLE_BACKING + covered);

    let larger = EXAMPLE_POSTING * 11 / 10;
    let (_, _, _, earlier_value) = example_exit(shares, larger);
    assert!(earlier_value < EXAMPLE_BACKING + larger);
}

#[test]
fun reward_growth_rounds_up_and_never_goes_below_zero() {
    let third = math::reward_growth_up(3, 3, 4, 3);
    assert_eq!(third, 333_333_333_333_333_334);
    assert_eq!(math::reward_growth_up(4, 3, 4, 3), 0);
    assert_eq!(math::reward_growth_up(4, 3, 3, 3), 0);
    // Both sides stay exact far past 128 bits.
    let large = 10_000_000_000_000_000_000;
    assert_eq!(math::reward_growth_up(large, large, large + 1, large), 1);
}

/// The scale is 1e18, so a `u64` holds a growth of up to 18.446744073709551615 times.
#[test]
fun reward_growth_stops_at_the_largest_value() {
    let scale = constants::reward_growth_scale!();
    let max = std::u64::max_value!();
    // 19 times the rate is growth of 18 times, which fits. 20 times the rate does not.
    assert_eq!(math::reward_growth_up(1, 1, 19, 1), 18 * scale);
    assert_eq!(math::reward_growth_up(1, 1, 20, 1), max);

    // The first and last arguments cancel the scale, leaving their product minus the scale:
    // one below the maximum, exactly at it and one above.
    let unit = 1_000_000_000;
    assert_eq!(math::reward_growth_up(unit, 2, 9_723_372_036_854_775_807, unit), max - 1);
    assert_eq!(math::reward_growth_up(unit, 5, 3_889_348_814_741_910_323, unit), max);
    assert_eq!(math::reward_growth_up(unit, 2, 9_723_372_036_854_775_808, unit), max);
    assert_eq!(math::reward_growth_up(1, max, max, 1), max);
}

#[test]
fun expected_posting_applies_the_multiplier_and_rounds_up() {
    let third = math::reward_growth_up(3, 3, 4, 3);
    // 3.33 MIST, then 3.50 at 1.05 times and 6.67 at twice.
    assert_eq!(math::expected_posting_up(10, third, 10_000), 4);
    assert_eq!(math::expected_posting_up(100, third, 10_500), 36);
    assert_eq!(math::expected_posting_up(10, third, 20_000), 7);
    assert_eq!(math::expected_posting_up(0, third, 20_000), 0);
    assert_eq!(math::expected_posting_up(10, 0, 20_000), 0);
}

/// With the scale and both units cancelled, the estimate is `stake × growth / 1e18`.
#[test]
fun expected_posting_stops_at_the_largest_value() {
    let scale = constants::reward_growth_scale!();
    let max = std::u64::max_value!();
    assert_eq!(math::expected_posting_up(max - 1, scale, 10_000), max - 1);
    assert_eq!(math::expected_posting_up(max, scale, 10_000), max);
    assert_eq!(math::expected_posting_up(max, scale + 1, 10_000), max);
    assert_eq!(math::expected_posting_up(max, max, 20_000), max);
}

/// Assets, net and posting may add up to the largest `u64`, but not past it.
#[test]
fun instant_quote_accepts_the_largest_posting_that_fits() {
    let amount = 10_000_000_000;
    let posting = std::u64::max_value!() - 2 * amount;
    let (fee, charge, shares) = math::instant_mint_quote(amount, amount, amount, 0, posting);
    assert_eq!(fee, 0);
    // The charge leaves 10 MIST, priced at almost two MIST per share.
    assert_eq!(charge, amount - 10);
    assert_eq!(shares, 5);
}

#[test]
#[expected_failure(abort_code = errors::EPostingEstimateTooLarge, location = blast_sui::math)]
fun instant_quote_refuses_a_posting_that_does_not_fit() {
    let amount = 10_000_000_000;
    let posting = std::u64::max_value!() - 2 * amount + 1;
    math::instant_mint_quote(amount, amount, amount, 0, posting);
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

/// The example's estimate: one day's growth of a 2% yearly rate on all 365,000 SUI, multiplied.
fun expected_example_posting(): u64 {
    let growth = math::reward_growth_up(365_000, 365_000, 365_020, 365_000);

    math::expected_posting_up(365_000 * MIST_PER_SUI, growth, constants::default_reward_multiplier_bps!())
}

fun example_quote(fee_bps: u64, posting: u64): (u64, u64, u64) {
    math::instant_mint_quote(
        EXAMPLE_DEPOSIT,
        EXAMPLE_BACKING,
        EXAMPLE_BACKING,
        fee_bps,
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
