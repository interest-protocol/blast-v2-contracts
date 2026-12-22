// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// A redemption must be payable out of the cash the venue releases. The venue
/// counts unrealized profit in equity but not in cash it lets leave, so these
/// tests drive the real core against an independent model of that rule.
module blast_boosts_core::m2_redemption_realization_tests;

// === Constants ===

const NOW: u64 = 100_000;
const PRICE: u64 = 1_000_000_000;
const USDC: u64 = 1_000_000;
const LOT: u64 = 1_000_000;
const SUPPLY: u64 = 1_000_000_000;
const BPS: u64 = 10_000;
/// The reciprocal of the 3x hard cap, rounded up.
const IMR_BPS: u64 = 3_334;
/// Base atoms worth one collateral atom at the unit price.
const BASE_PER_ATOM: u64 = 1_000;

// === Test-Only Types ===

public struct Product {}

/// One isolated position at a fixed unit price: allocated cash, whole-lot base
/// and the entry value that base was opened at.
public struct ProfitVenue has copy, drop {
    cash: u64,
    base: u64,
    entry: u64,
    side: PositionSide,
    slippage_bps: u64,
    taker_fee_bps: u64,
    haircut_bps: u64,
}

// === Tests ===

/// The audited example: 100 of cash under a 320 notional carries 60 of profit at
/// a third initial margin. The venue lets nothing leave, so every fraction used
/// to revert. Each one now pays, at zero and at realistic trading costs. The
/// last exit closes almost everything, which already frees nearly all the cash.
#[test]
fun a_profitable_vault_pays_every_redemption_fraction() {
    vector[policy::long(), policy::short()].do!(|side| {
        vector[10_000_000, 100_000_000, 500_000_000, 990_000_000].do!(|shares| {
            vector[0, 20].do!(|slippage_bps| {
                let venue = audited_venue(side, slippage_bps, 0);
                let (_, realized) = venue.assert_redeems(shares);
                assert!(realized > 0 || shares == 990_000_000);
            });
        });
    });
}

/// A venue haircut opens the window earlier and is repaid the same way.
#[test]
fun a_collateral_haircut_is_covered_by_the_realized_cash() {
    vector[policy::long(), policy::short()].do!(|side| {
        let (_, realized) = audited_venue(side, 20, 100).assert_redeems(100_000_000);
        assert!(realized > 0);
    });
}

/// The same redemption without the new step asks the venue for more than it releases.
#[test]
fun the_proportional_sell_alone_leaves_the_payout_unreleasable() {
    let state = new_state(policy::long(), 10_000 * USDC);
    let mut venue = audited_venue(policy::long(), 0, 0);
    let plan = state.prepare_redemption(venue.observe(), 100_000_000, SUPPLY, 0, NOW);
    venue.close(plan.base_to_sell());
    // About 16 is owed and about 10 is free.
    assert!(venue.releasable() < 11 * USDC);
    assert!(redemption_need(&state, &plan, &venue) > 0);
    destroy(plan);
    state.destroy_for_testing();
}

/// At worst-case execution of the ordinary bound the redeemer still exits, and
/// pays the whole cost: the holders who stay keep their full claim.
#[test]
fun the_redeemer_alone_pays_for_realizing_its_cash() {
    let free = audited_venue(policy::long(), 0, 0);
    let costly = audited_venue(policy::long(), 90, 0);
    let (full, _) = free.assert_redeems(100_000_000);
    let (reduced, _) = costly.assert_redeems(100_000_000);
    assert!(reduced < full && reduced > full * 80 / 100);
}

/// Cash that already covers the payout places no extra order.
#[test]
fun a_redemption_the_venue_can_pay_realizes_nothing() {
    vector[policy::long(), policy::short()].do!(|side| {
        let venue = ProfitVenue {
            cash: 150 * USDC, base: 200 * USDC * BASE_PER_ATOM, entry: 200 * USDC,
            side, slippage_bps: 20, taker_fee_bps: 5, haircut_bps: 0,
        };
        let (_, realized) = venue.assert_redeems(100_000_000);
        assert_eq!(realized, 0);
    });
}

/// A loss leaves nothing to realize. The sizing returns zero and the adapter's
/// releasable check names the failure; a rebalance is the cure.
#[test]
fun a_losing_position_is_not_churned() {
    let state = new_state(policy::long(), 10_000 * USDC);
    let mut venue = audited_venue(policy::long(), 0, 0);
    let plan = state.prepare_redemption(venue.observe(), 100_000_000, SUPPLY, 0, NOW);
    venue.close(plan.base_to_sell());
    assert_eq!(state.redemption_realization_base(&plan, venue.observe(), 0, 1, 0, NOW), 0);
    destroy(plan);
    state.destroy_for_testing();
}

/// Above the hard cap the exit stays open when the venue asks for less margin
/// than the cap implies, here a tenth. The redeemer is paid from realized profit,
/// the kept exposure is exact and the leverage of those who stay does not rise.
#[test]
fun an_exit_above_the_hard_cap_pays_when_the_venue_margin_allows_it() {
    let mut state = new_state(policy::long(), 10_000 * USDC);
    let mut venue = ProfitVenue {
        cash: 20 * USDC, base: 400 * USDC * BASE_PER_ATOM, entry: 320 * USDC,
        side: policy::long(), slippage_bps: 0, taker_fee_bps: 0, haircut_bps: 0,
    };
    let plan = state.prepare_redemption(venue.observe(), 100_000_000, SUPPLY, 0, NOW);
    venue.close(plan.base_to_sell());
    let (margin, kept_base) = (venue.value() / 10, venue.base);
    assert!(venue.cash < margin);

    let base = state.redemption_realization_base(
        &plan, venue.observe(), 0, margin - venue.cash, venue.profit(), NOW,
    );
    venue.close(base);
    venue.open(base);
    let (net, admin, _, _) = state.complete_redemption(plan, venue.observe(), NOW);

    assert!(net > 0 && net + admin <= venue.cash - margin);
    assert_eq!(venue.base, kept_base);
    assert!(venue.value() * 100 <= 400 * (venue.equity() - net - admin));
    state.destroy_for_testing();
}

/// The capped rounds add up: a 25-unit order cap needs several and still pays.
#[test]
fun a_small_order_cap_realizes_over_several_rounds() {
    let state = new_state(policy::long(), 25 * USDC);
    let venue = audited_venue(policy::long(), 0, 0);
    let (_, _, rounds) = venue.redeem(state, 100_000_000);
    assert!(rounds > 1 && rounds <= state::max_redemption_realizations());
}

/// Entitlements below the vault-wide conversion cost are refused by the payout
/// quote rather than charged to the holders who stay.
#[test]
#[expected_failure(abort_code = errors::ENonpositiveGross, location = blast_boosts_core::accounting_math)]
fun a_claim_smaller_than_the_conversion_cost_is_refused() {
    audited_venue(policy::long(), 90, 0).assert_redeems(500_000);
}

/// Leverage, profit share and order cost swept over the admitted band: whenever
/// the position is above its margin requirement, the payout is releasable.
#[test]
fun every_admitted_profitable_position_pays_its_redemptions() {
    let mut notional = 165;
    while (notional <= 255) {
        let mut profit = 5;
        while (profit <= 95) {
            vector[50_000_000, 400_000_000, 900_000_000].do!(|shares| {
                let venue = ProfitVenue {
                    cash: (100 - profit) * USDC,
                    base: notional * USDC * BASE_PER_ATOM,
                    entry: (notional - profit) * USDC,
                    side: policy::long(),
                    slippage_bps: 10,
                    taker_fee_bps: 5,
                    haircut_bps: 0,
                };
                venue.assert_redeems(shares);
            });
            profit = profit + 15;
        };
        notional = notional + 30;
    };
}

// === Test Helpers ===

/// Redeems `shares` and returns the net paid and the base realized for it.
fun assert_redeems(self: ProfitVenue, shares: u64): (u64, u64) {
    let (net, realized, rounds) = self.redeem(new_state(self.side, 10_000 * USDC), shares);
    assert!(rounds <= 3);

    (net, realized)
}

/// Runs the adapter's sequence: proportional sell, bounded realization, payout.
/// Proves the venue can release the payout, the kept exposure is exact, and the
/// remaining holders keep at least their claim before the redemption.
fun redeem(self: ProfitVenue, state: State<Product>, shares: u64): (u64, u64, u64) {
    let mut state = state;
    let mut venue = self;
    let equity_before = venue.equity();
    let plan = state.prepare_redemption(venue.observe(), shares, SUPPLY, 0, NOW);
    venue.close(plan.base_to_sell());
    let kept_base = venue.base;

    let mut realized = 0;
    let mut rounds = 0;
    while (rounds < state::max_redemption_realizations()) {
        let base = redemption_need(&state, &plan, &venue);
        if (base == 0) break;
        assert!(base % LOT == 0 && base <= state.max_holder_order_base(&plan.redemption_position()));
        venue.close(base);
        venue.open(base);
        realized = realized + base;
        rounds = rounds + 1;
    };
    assert_eq!(venue.base, kept_base);

    let (net, admin, _, _) = state.complete_redemption(plan, venue.observe(), NOW);
    assert!(net > 0 && net + admin <= venue.releasable());
    let equity_after = venue.equity() - net - admin;
    assert!(
        (equity_after as u128) * (SUPPLY as u128)
            >= (equity_before as u128) * ((SUPPLY - shares) as u128),
    );
    state.destroy_for_testing();

    (net, realized, rounds)
}

fun redemption_need(state: &State<Product>, plan: &RedemptionPlan<Product>, venue: &ProfitVenue): u64 {
    state.redemption_realization_base(
        plan,
        venue.observe(),
        venue.releasable(),
        venue.shortfall(),
        venue.profit(),
        NOW,
    )
}

fun audited_venue(side: PositionSide, slippage_bps: u64, haircut_bps: u64): ProfitVenue {
    ProfitVenue {
        cash: 100 * USDC,
        base: 320 * USDC * BASE_PER_ATOM,
        entry: if (side == policy::long()) { 260 * USDC } else { 380 * USDC },
        side,
        slippage_bps,
        taker_fee_bps: if (slippage_bps == 0) { 0 } else { 5 },
        haircut_bps,
    }
}

fun value(self: &ProfitVenue): u64 { self.base / BASE_PER_ATOM }

fun profit(self: &ProfitVenue): u64 {
    if (self.side == policy::long()) { self.value() - self.entry } else { self.entry - self.value() }
}

fun equity(self: &ProfitVenue): u64 { self.cash + self.profit() }

/// The cash the venue keeps as margin, grossed up for its collateral haircut.
fun margin_cash(self: &ProfitVenue): u64 {
    self.value().mul_div_ceil(IMR_BPS, BPS).mul_div_ceil(BPS, BPS - self.haircut_bps)
}

fun releasable(self: &ProfitVenue): u64 { self.cash - self.cash.min(self.margin_cash()) }

fun shortfall(self: &ProfitVenue): u64 { self.margin_cash() - self.margin_cash().min(self.cash) }

/// Closes at adverse slippage, realizing the closed share of the profit.
fun close(self: &mut ProfitVenue, base: u64) {
    let mark = base / BASE_PER_ATOM;
    let fee = mark.mul_div_ceil(self.taker_fee_bps, BPS);
    let adverse = mark.mul_div_ceil(self.slippage_bps, BPS);
    if (self.side == policy::long()) {
        let entry = self.entry.mul_div_ceil(base, self.base);
        self.cash = self.cash + mark - adverse - entry - fee;
        self.entry = self.entry - entry;
    } else {
        let entry = self.entry.mul_div(base, self.base);
        self.cash = self.cash + entry - mark - adverse - fee;
        self.entry = self.entry - entry;
    };
    self.base = self.base - base;
}

/// Opens at adverse slippage: only the fee leaves cash, the price moves the entry.
fun open(self: &mut ProfitVenue, base: u64) {
    let mark = base / BASE_PER_ATOM;
    let adverse = mark.mul_div_ceil(self.slippage_bps, BPS);
    self.cash = self.cash - mark.mul_div_ceil(self.taker_fee_bps, BPS);
    self.entry = if (self.side == policy::long()) { self.entry + mark + adverse } else {
        self.entry + mark - adverse
    };
    self.base = self.base + base;
}

fun observe(self: &ProfitVenue): PositionObservation {
    observation::new_position(
        self.equity(),
        self.base,
        LOT,
        self.side,
        observation::new_price(PRICE, 0, NOW),
        observation::new_price(PRICE, 0, NOW),
        PRICE,
    )
}

fun new_state(side: PositionSide, max_order_notional: u64): State<Product> {
    let (state, _, _) = state::issue<Product>(
        &blast_acl::witness_for_testing(),
        test_adapter::standard_policy(side),
        max_order_notional,
        1_000 * USDC,
        9,
        6,
    ).activate(
        observation::new_position(
            100 * USDC,
            200 * USDC * BASE_PER_ATOM,
            LOT,
            side,
            observation::new_price(PRICE, 0, NOW),
            observation::new_price(PRICE, 0, NOW),
            PRICE,
        ),
        0,
        NOW,
    );

    state
}

// === Imports ===

use blast_admin::blast_acl;

use blast_boosts_core::{
    errors,
    observation::{Self, PositionObservation},
    policy::{Self, PositionSide},
    state::{Self, RedemptionPlan, State},
    test_adapter
};

use std::unit_test::{assert_eq, destroy};
