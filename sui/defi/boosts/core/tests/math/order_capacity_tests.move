// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// Execution-quote caps and the bounded minimum-lot closing exception.
module blast_boosts_core::order_capacity_tests;

// === Constants ===

const USDC: u64 = 1_000_000;
const SEED: u64 = 10_000 * USDC;
const RESERVE: u64 = 500 * USDC;
const LARGE_LOT: u64 = 100_000_000_000;
const PRICE_SCALE: u64 = 1_000_000_000;
const NVDA_PRICE: u64 = 227_000_000_000;
const NVDA_LOT: u64 = 10_000;

// === Test-Only Types ===

public struct Product {}

// === Tests ===

#[test]
fun capacity_matches_enumerated_quote_costs_and_rounds_down_to_lots() {
    // Enumerate candidates and evaluate their rounded-up quote directly.
    // A fractional sell price just below the next price atom must fit too.
    vector[1u64, 7, 19].do!(|price| {
        vector[0u64, 100, 500].do!(|slippage| {
            vector[1u64, 3].do!(|lot| {
                let mut cap = 1u64;
                while (cap <= 20) {
                    let upper = price * (10_000 + slippage) / 10_000 + 1;
                    let mut expected = 0;
                    let mut candidate = lot;
                    while (candidate <= 40) {
                        let cost = (candidate * upper).div_ceil(2);
                        if (cost <= cap) expected = candidate;
                        candidate = candidate + lot;
                    };
                    let actual = rebalance_math::base_for_execution_notional_down(
                        cap,
                        price,
                        2,
                        lot,
                        slippage,
                        1,
                        1
                    );
                    assert_eq!(actual, expected);
                    let fractional_quote = actual * (upper * 1_000 - 1);
                    assert!(fractional_quote.div_ceil(2_000) <= cap);
                    cap = cap + 1;
                };
            });
        });
    });
}

#[test]
fun huge_caps_and_prices_keep_wide_arithmetic_and_narrow_only_whole_lots() {
    let max = std::u64::max_value!();
    assert_eq!(
        rebalance_math::base_for_execution_notional_down(
            max,
            1,
            max,
            7,
            9_999,
            1_000_000_000_000_000_000,
            1
        ),
        max / 7 * 7
    );
    let base = rebalance_math::base_for_execution_notional_down(max, max, max, 1, 9_999, 1, 1);
    assert!(base > 0 && base < max);
    let upper = (max as u256) * 19_999 / 10_000 + 1;
    assert!(((base as u256) * upper).div_ceil(max as u256) <= max as u256);
}

#[test]
fun a_large_target_at_a_tiny_price_still_places_a_representable_capped_order() {
    let base = rebalance_math::increase_base_down(
        10_000_000, 0, 20_000, 1, 1_000_000_000, 1, 1_000_000, 0, 0, 1_000_000_000, 1_000_000,
    );
    assert_eq!(base, 500_000_000_000_000_000);
}

#[test]
fun tighter_caps_or_wider_bounds_never_increase_order_capacity() {
    let mut previous = std::u64::max_value!();
    vector[0u64, 100, 250, 500, 9_999].do!(|slippage| {
        let capacity = rebalance_math::base_for_execution_notional_down(
            10_000,
            1_000,
            1,
            1,
            slippage,
            1_000,
            1
        );
        assert!(capacity <= previous);
        let tighter = rebalance_math::base_for_execution_notional_down(
            9_999,
            1_000,
            1,
            1,
            slippage,
            1_000,
            1
        );
        assert!(tighter <= capacity);
        previous = capacity;
    });
}

#[test]
fun both_sides_close_over_multiple_transactions_after_a_live_lot_increase() {
    vector[policy::long(), policy::short()].do!(|side| {
        let mut vault = test_adapter::calm_venue().with_side(side).issue().activate(SEED, RESERVE);
        vault.set_max_order_notional(100 * USDC);
        // A venue lot now costs $250, above the $100 cap. The 100-lot
        // proportional minimum also exceeds a transaction's 16-order budget.
        vault.venue_mut().set_lot_size(LARGE_LOT);
        vault.begin_shutdown();
        let before = vault.venue().base();
        assert_eq!(vault.unwind(16), 16);
        assert_eq!(vault.venue().base(), before - 16 * LARGE_LOT);
        while (vault.venue().base() > 0) {
            vault.unwind(16);
        };
        assert!(vault.finalize() > 0);
        vault.destroy();
    });
}

#[test]
fun cap_sized_short_shutdown_orders_accept_an_allowed_higher_fill() {
    let mut vault = test_adapter::calm_venue()
        .with_side(policy::short())
        .issue()
        .activate(SEED, RESERVE);
    vault.venue_mut().set_slippage_bps(100);
    vault.begin_shutdown();
    assert!(vault.unwind(16) > 0);
    assert_eq!(vault.venue().base(), 0);
    assert!(vault.finalize() > 0);
    vault.destroy();
}

#[test]
fun short_shutdown_uses_the_widened_bound_when_sizing_cap_limited_buybacks() {
    let mut vault = test_adapter::calm_venue()
        .with_side(policy::short())
        .issue()
        .activate(SEED, RESERVE);
    vault.set_max_order_notional(1_000 * USDC);
    vault.begin_shutdown();
    vault.venue_mut().advance(86_400_000);
    vault.venue_mut().set_slippage_bps(500);
    assert_eq!(vault.unwind(16), 16);
    assert!(vault.venue().base() > 0);
    while (vault.venue().base() > 0) {
        vault.unwind(16);
    };
    assert!(vault.finalize() > 0);
    vault.destroy();
}

#[test]
fun short_emergency_buybacks_reserve_the_wider_execution_price() {
    let mut vault = test_adapter::calm_venue()
        .with_side(policy::short())
        .issue()
        .activate(SEED, RESERVE);
    vault.set_max_order_notional(1_000 * USDC);
    let price = vault.venue().base_price();
    vault.venue_mut().set_base_price(price * 125 / 100);
    vault.venue_mut().set_slippage_bps(300);
    assert!(vault.leverage_bps() > 30_000);
    assert!(vault.rebalance() > 1);
    assert!(vault.leverage_bps() <= 30_000 && vault.leverage_bps() > 26_000);
    vault.destroy();
}

/// A venue lot now costs 2.5 times the cap and the 100-lot minimum 250 times it.
/// Two minimum operations still fit the 16-order budget in 13-lot slices, on
/// both sides and in both directions, and the holder leaves in full.
#[test]
fun a_minimum_mint_and_redemption_stay_servable_at_a_collapsed_cap() {
    vector[policy::long(), policy::short()].do!(|side| {
        let mut vault = test_adapter::calm_venue().with_side(side).issue().activate(SEED, RESERVE);
        vault.set_max_order_notional(100 * USDC);
        vault.venue_mut().set_lot_size(LARGE_LOT);

        let first = vault.mint(13_000 * USDC, 1);
        assert_eq!(vault.last_orders(), 8);
        let second = vault.mint(25_000 * USDC, 1);
        assert!(vault.last_orders() > 8 && vault.last_orders() <= 16);

        vault.redeem(first, 1);
        assert_eq!(vault.last_orders(), 8);
        vault.redeem(second, 1);
        assert!(vault.last_orders() <= 16);
        assert_eq!(vault.supply(), vault.locked());
        vault.destroy();
    });
}

/// The floor belongs to holders' minimum operations. Maintenance increases
/// still need a cap of at least one lot.
#[test]
#[expected_failure(abort_code = errors::EOrderCapBelowMinimum, location = blast_boosts_core::state)]
fun a_rebalance_cannot_open_a_lot_above_the_cap() {
    let mut vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    vault.set_max_order_notional(100 * USDC);
    vault.venue_mut().set_lot_size(LARGE_LOT);
    let price = vault.venue().base_price();
    vault.venue_mut().set_base_price(price * 180 / 100);
    vault.rebalance();
    vault.destroy();
}

/// The finding's numbers: a 250-unit cap, 227.0 base, a 10,000-atom lot and 30
/// bps size an ask at 1,098,020,000 atoms. Bids above the reserved price used
/// to charge the improvement against the cap and revert the close.
#[test]
fun a_cap_sized_sell_keeps_every_favorable_fill_under_the_cap() {
    let state = nvda_state();
    let bound = state.execution_bound();
    let sized = rebalance_math::base_for_execution_notional_down(
        250_000_000, NVDA_PRICE, PRICE_SCALE, NVDA_LOT, 30, 1_000_000_000, 1_000_000,
    );
    assert_eq!(sized, 1_098_020_000);

    // The reserved edge, the first price that used to revert, and twice the reference.
    vector[227_681_000_001, 227_682_555_874, 2 * NVDA_PRICE].do!(|price| {
        let quote = ((sized as u256) * (price as u256)).div_ceil(1_000_000_000_000) as u64;
        state.assert_order_notional_allowed(nvda_fill(quote, sized, true, bound), true);
    });
    let quote = ((sized as u256) * 227_682_555_874).div_ceil(1_000_000_000_000) as u64;
    assert!(quote > 250_000_000);
    state.destroy_for_testing();
}

#[test]
#[expected_failure(abort_code = errors::EOrderNotionalExceedsMaximum, location = blast_boosts_core::state)]
fun a_sell_one_lot_past_the_cap_size_is_rejected_at_the_reserved_price() {
    let state = nvda_state();
    let sized = 1_098_020_000 + NVDA_LOT;
    let quote = ((sized as u256) * 227_681_000_001).div_ceil(1_000_000_000_000) as u64;
    state.assert_order_notional_allowed(nvda_fill(quote, sized, true, state.execution_bound()), true);
    state.destroy_for_testing();
}

/// A buy is still charged what it paid.
#[test]
#[expected_failure(abort_code = errors::EOrderNotionalExceedsMaximum, location = blast_boosts_core::state)]
fun a_buy_above_the_reserved_price_is_charged_its_actual_quote() {
    let state = nvda_state();
    state.assert_order_notional_allowed(
        nvda_fill(250_000_001, 1_098_020_000, false, state.execution_bound()),
        true
    );
    state.destroy_for_testing();
}

#[test]
#[expected_failure(abort_code = errors::EOrderNotionalExceedsMaximum, location = blast_boosts_core::state)]
fun two_closing_lots_cannot_use_the_one_lot_exception() {
    let vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    let cap = vault.state().max_order_notional_for_testing();
    vault.state().assert_order_notional_allowed(
        large_lot_fill(cap + 1, 2, vault.state().execution_bound()),
        true
    );
    vault.destroy();
}

#[test]
#[expected_failure(abort_code = errors::EOrderNotionalExceedsMaximum, location = blast_boosts_core::state)]
fun one_opening_lot_cannot_use_the_closing_exception() {
    let vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    let cap = vault.state().max_order_notional_for_testing();
    vault.state().assert_order_notional_allowed(
        large_lot_fill(cap + 1, 1, vault.state().execution_bound()),
        false
    );
    vault.destroy();
}

/// A 100-lot minimum gives every holder order a 13-lot floor; 14 lots need cap.
#[test]
fun holder_fills_up_to_the_minimum_slice_are_exempt_from_the_cap() {
    let vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    let cap = vault.state().max_order_notional_for_testing();
    vault.state().assert_holder_order_notional_allowed(
        large_lot_fill(cap + 1, 13, vault.state().execution_bound())
    );
    vault.destroy();
}

#[test]
#[expected_failure(abort_code = errors::EOrderNotionalExceedsMaximum, location = blast_boosts_core::state)]
fun a_holder_fill_one_lot_past_the_minimum_slice_needs_the_cap() {
    let vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    let cap = vault.state().max_order_notional_for_testing();
    vault.state().assert_holder_order_notional_allowed(
        large_lot_fill(cap + 1, 14, vault.state().execution_bound())
    );
    vault.destroy();
}

#[test]
#[expected_failure(abort_code = errors::EOrderCapBelowMinimum, location = blast_boosts_core::state)]
fun the_admin_cannot_set_a_cap_below_the_live_proportional_minimum() {
    let mut vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    vault.state_mut().set_nav_cap(1);
    vault.set_max_order_notional(1);
    vault.destroy();
}

#[test]
#[expected_failure(abort_code = errors::EExecutionOutsideMaxSlippage, location = blast_boosts_core::policy)]
fun one_lot_closing_still_checks_the_price_bound() {
    let mut vault = test_adapter::calm_venue().issue().activate(SEED, RESERVE);
    vault.set_max_order_notional(100 * USDC);
    vault.venue_mut().set_lot_size(LARGE_LOT);
    vault.venue_mut().set_slippage_bps(101);
    vault.begin_shutdown();
    vault.unwind(1);
    vault.destroy();
}

// === Test Helpers ===

fun large_lot_fill(notional: u64, lots: u64, bound: ExecutionBound): OrderFill {
    observation::new_order_fill(
        notional,
        lots * LARGE_LOT,
        false,
        LARGE_LOT,
        PRICE_SCALE,
        PRICE_SCALE,
        bound
    )
}

fun nvda_fill(notional: u64, base: u64, is_ask: bool, bound: ExecutionBound): OrderFill {
    observation::new_order_fill(
        notional,
        base,
        is_ask,
        NVDA_LOT,
        NVDA_PRICE,
        PRICE_SCALE,
        bound
    )
}

/// The live alpha's units: a 250 USDC cap, 30 bps of ordinary slippage and 65 lots.
fun nvda_state(): State<Product> {
    let vault_policy = policy::new_vault_policy(
        policy::long(),
        policy::new_rebalance_policy(18_000, 20_000, 22_000, 25_000, 30, 100, 10),
        policy::new_price_policy(30_000, 2_000, 100, 500),
        0, 0, 100, 100, 10_000, 65, 1_000,
    );
    let now = 100_000;
    let (state, _, _) = state::issue<Product>(
        &blast_acl::witness_for_testing(),
        vault_policy,
        250_000_000,
        1_000_000_000,
        9,
        6
    ).activate(
        observation::new_position(
            10_000_000,
            88_100_000,
            NVDA_LOT,
            policy::long(),
            observation::new_price(NVDA_PRICE, 0, now),
            observation::new_price(PRICE_SCALE, 0, now),
            NVDA_PRICE,
        ),
        0,
        now,
    );

    state
}

// === Imports ===

use blast_admin::blast_acl;

use blast_boosts_core::{
    errors,
    observation::{Self, OrderFill},
    policy::{Self, ExecutionBound},
    rebalance_math,
    state::{Self, State},
    test_adapter
};

use std::unit_test::assert_eq;
