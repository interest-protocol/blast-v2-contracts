// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_fun_otc::blast_fun_otc_tests;

// === Constants ===

const TREASURY: address = @0xDD;

const MAKER: address = @0xAA;

const TAKER: address = @0xBB;

const OTHER: address = @0xCC;

const OFFERED_AMOUNT: u64 = 1_000;

/// Not a divisor of `OFFERED_AMOUNT`, so partial fills exercise the rounding.
const WANTED_AMOUNT: u64 = 333;

// === Test-Only Types ===

public struct OFFERED() has drop;

public struct Quote<phantom A, phantom B> has drop {}

/// Single-transaction fixture holding any number of unshared offers.
public struct UnitFixture {
    scenario: Scenario,
    policy: Policy,
    treasury: Treasury,
    clock: Clock,
    offers: vector<Offer<OFFERED, SUI>>,
}

/// Shared offer lifecycle with maker payout inspection.
public struct OfferFixture {
    scenario: Scenario,
    policy: Policy,
    treasury: Treasury,
    clock: Clock,
    offer: Option<Offer<OFFERED, SUI>>,
    created: OfferCreated,
    offer_id: ID,
}

// === Tests ===

#[test]
fun full_take_pays_the_maker_exactly_the_wanted_amount_and_replays_events() {
    let mut fixture = start_offer(option::none(), false);

    fixture.next_tx!(TAKER, |f| {
        f.assert_created(option::none(), false);

        let (bought, change) = f.take(OFFERED_AMOUNT, 400);
        assert_eq!(bought, OFFERED_AMOUNT);
        assert_eq!(change, 67);

        let taken = collect_one<OfferTaken>();
        let (offer_id, amount, paid, fee) = taken.offer_taken_fields();
        assert_eq!(offer_id, f.offer_id());
        assert_eq!(amount, OFFERED_AMOUNT);
        assert_eq!(paid, WANTED_AMOUNT);
        assert_eq!(fee, 1);
    });

    fixture.next_tx!(TREASURY, |f| {
        assert_eq!(f.take_sui_payout(), 1);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), WANTED_AMOUNT - 1);
        assert_eq!(f.cancel(), 0);

        let canceled = collect_one<OfferCanceled>();
        let (offer_id, refund) = canceled.offer_canceled_fields();
        assert_eq!(offer_id, f.offer_id());
        assert_eq!(refund, 0);
    });

    fixture.end();
}

#[test]
fun partial_fills_round_every_cost_up_for_the_maker() {
    let mut fixture = start_offer(option::none(), true);

    fixture.next_tx!(TAKER, |f| {
        f.assert_created(option::none(), true);

        // 4 * 333 / 1_000 = 1.332 rounds up to two units.
        let (bought, change) = f.take(4, 2);
        assert_eq!(bought, 4);
        assert_eq!(change, 0);

        let taken = collect_one<OfferTaken>();
        let (_, amount, paid, _) = taken.offer_taken_fields();
        assert_eq!(amount, 4);
        assert_eq!(paid, 2);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), 2);
    });

    fixture.next_tx!(OTHER, |f| {
        // 500 * 333 / 1_000 = 166.5 rounds up to 167.
        let (bought, change) = f.take(500, 200);
        assert_eq!(bought, 500);
        assert_eq!(change, 33);

        let taken = collect_one<OfferTaken>();
        let (_, amount, paid, _) = taken.offer_taken_fields();
        assert_eq!(amount, 500);
        assert_eq!(paid, 167);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), 167);
    });

    fixture.next_tx!(TAKER, |f| {
        // The third fill crosses the fee threshold.
        let (bought, change) = f.take(496, 166);
        assert_eq!(bought, 496);
        assert_eq!(change, 0);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), 165);
        assert_eq!(f.cancel(), 0);
    });

    fixture.end();
}

#[test]
fun maker_cancel_returns_the_unfilled_remainder() {
    let mut fixture = start_offer(option::none(), true);

    fixture.next_tx!(TAKER, |f| {
        let (bought, change) = f.take(400, 134);
        assert_eq!(bought, 400);
        assert_eq!(change, 0);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), 134);
        assert_eq!(f.cancel(), 600);

        let canceled = collect_one<OfferCanceled>();
        let (offer_id, refund) = canceled.offer_canceled_fields();
        assert_eq!(offer_id, f.offer_id());
        assert_eq!(refund, 600);
    });

    fixture.end();
}

#[test]
fun maker_cancel_of_an_untouched_offer_returns_the_full_escrow() {
    let mut fixture = start_offer(option::some(TAKER), false);

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.cancel(), OFFERED_AMOUNT);

        let canceled = collect_one<OfferCanceled>();
        let (_, refund) = canceled.offer_canceled_fields();
        assert_eq!(refund, OFFERED_AMOUNT);
    });

    fixture.end();
}

#[test]
fun named_taker_offer_accepts_its_taker() {
    let mut fixture = start_offer(option::some(TAKER), false);

    fixture.next_tx!(TAKER, |f| {
        f.assert_created(option::some(TAKER), false);

        let (bought, change) = f.take(OFFERED_AMOUNT, WANTED_AMOUNT);
        assert_eq!(bought, OFFERED_AMOUNT);
        assert_eq!(change, 0);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), WANTED_AMOUNT - 1);
    });

    fixture.end();
}

#[test]
fun named_taker_may_fill_a_partial_offer_in_steps() {
    let mut fixture = start_offer(option::some(TAKER), true);

    fixture.next_tx!(TAKER, |f| {
        f.assert_created(option::some(TAKER), true);

        let (bought, _) = f.take(400, 134);
        assert_eq!(bought, 400);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), 134);
    });

    fixture.next_tx!(TAKER, |f| {
        // 600 * 333 / 1_000 = 199.8 rounds up to 200.
        let (bought, change) = f.take(600, 200);
        assert_eq!(bought, 600);
        assert_eq!(change, 0);
    });

    fixture.next_tx!(MAKER, |f| {
        assert_eq!(f.take_sui_payout(), 199);
        assert_eq!(f.cancel(), 0);
    });

    fixture.end();
}

#[test]
fun taken_events_replay_to_the_refund_and_the_maker_receipts() {
    let mut fixture = start_offer(option::none(), true);
    let mut sold = 0;
    let mut paid = 0;
    let mut received = 0;

    fixture.next_tx!(TAKER, |f| {
        f.take(4, 2);

        let taken = collect_one<OfferTaken>();
        let (_, amount, cost, _) = taken.offer_taken_fields();
        sold = sold + amount;
        paid = paid + cost;
    });

    fixture.next_tx!(MAKER, |f| {
        received = received + f.take_sui_payout();
    });

    fixture.next_tx!(OTHER, |f| {
        f.take(500, 200);

        let taken = collect_one<OfferTaken>();
        let (_, amount, cost, _) = taken.offer_taken_fields();
        sold = sold + amount;
        paid = paid + cost;
    });

    fixture.next_tx!(MAKER, |f| {
        received = received + f.take_sui_payout();
    });

    fixture.next_tx!(TAKER, |f| {
        f.take(250, 100);

        let taken = collect_one<OfferTaken>();
        let (_, amount, cost, _) = taken.offer_taken_fields();
        sold = sold + amount;
        paid = paid + cost;
    });

    fixture.next_tx!(MAKER, |f| {
        received = received + f.take_sui_payout();
        let refund = f.cancel();

        let canceled = collect_one<OfferCanceled>();
        let (_, emitted_refund) = canceled.offer_canceled_fields();
        let (_, _, _, _, offered_amount, _, _, _, _) = f.created.offer_created_fields();
        assert_eq!(emitted_refund, refund);
        assert_eq!(refund, offered_amount - sold);
    });

    assert_eq!(sold, 754);
    assert_eq!(paid, 2 + 167 + 84);
    assert_eq!(received, paid - 1);

    fixture.end();
}

#[test]
fun costs_round_up_only_on_a_remainder() {
    let mut fixture = start_unit();

    fixture.create(1_000, 250, option::none(), 5);
    let (_, change) = fixture.take(0, 8, 100);
    assert_eq!(change, 98);
    let (_, change) = fixture.take(0, 9, 100);
    assert_eq!(change, 97);
    assert_eq!(fixture.cancel(0), 983);

    // Rate 10/3: 1 unit costs 3.33 → 4, 2 units cost 6.67 → 7.
    fixture.create(3, 10, option::none(), 1);
    let (_, change) = fixture.take(0, 1, 100);
    assert_eq!(change, 96);
    let (_, change) = fixture.take(0, 2, 100);
    assert_eq!(change, 93);
    assert_eq!(fixture.cancel(0), 0);

    fixture.end();
}

#[test]
fun offer_composes_within_one_transaction_before_sharing() {
    let mut fixture = start_unit();
    fixture.create(OFFERED_AMOUNT, WANTED_AMOUNT, option::none(), 4);
    let offer_id = fixture.offer_id(0);

    let (bought, change) = fixture.take(0, 250, 100);
    assert_eq!(bought, 250);
    assert_eq!(change, 16);
    assert_eq!(fixture.cancel(0), 750);

    let created = collect_one<OfferCreated>();
    let (created_id, _, _, taker, offered_amount, wanted_amount, min_fill, _, _) =
        created.offer_created_fields();
    let taken = collect_one<OfferTaken>();
    let (taken_id, amount, paid, _) = taken.offer_taken_fields();
    let canceled = collect_one<OfferCanceled>();
    let (canceled_id, refund) = canceled.offer_canceled_fields();

    assert_eq!(created_id, offer_id);
    assert!(taker.is_none());
    assert_eq!(min_fill, 4);
    assert_eq!(offered_amount, OFFERED_AMOUNT);
    assert_eq!(wanted_amount, WANTED_AMOUNT);
    assert_eq!(taken_id, offer_id);
    assert_eq!(amount, 250);
    assert_eq!(paid, 84);
    assert_eq!(canceled_id, offer_id);
    assert_eq!(refund, 750);

    fixture.end();
}

#[test]
fun offers_in_one_transaction_emit_events_matched_by_id() {
    let mut fixture = start_unit();
    fixture.create(OFFERED_AMOUNT, WANTED_AMOUNT, option::none(), 4);
    fixture.create(500, 100, option::some(MAKER), 500);
    let first_id = fixture.offer_id(0);
    let second_id = fixture.offer_id(1);

    fixture.take(1, 500, 100);
    fixture.take(0, 250, 100);
    assert_eq!(fixture.cancel(1), 0);
    assert_eq!(fixture.cancel(0), 750);

    let created = event::events_by_type<OfferCreated>();
    let (id, _, _, taker, offered_amount, wanted_amount, min_fill, _, _) =
        created[0].offer_created_fields();
    assert_eq!(id, first_id);
    assert!(taker.is_none());
    assert_eq!(min_fill, 4);
    assert_eq!(offered_amount, OFFERED_AMOUNT);
    assert_eq!(wanted_amount, WANTED_AMOUNT);
    let (id, _, _, taker, offered_amount, wanted_amount, min_fill, _, _) =
        created[1].offer_created_fields();
    assert_eq!(id, second_id);
    assert_eq!(taker, option::some(MAKER));
    assert_eq!(min_fill, 500);
    assert_eq!(offered_amount, 500);
    assert_eq!(wanted_amount, 100);

    let taken = event::events_by_type<OfferTaken>();
    let (id, amount, paid, _) = taken[0].offer_taken_fields();
    assert_eq!(id, second_id);
    assert_eq!(amount, 500);
    assert_eq!(paid, 100);
    let (id, amount, paid, _) = taken[1].offer_taken_fields();
    assert_eq!(id, first_id);
    assert_eq!(amount, 250);
    assert_eq!(paid, 84);

    let canceled = event::events_by_type<OfferCanceled>();
    let (id, refund) = canceled[0].offer_canceled_fields();
    assert_eq!(id, second_id);
    assert_eq!(refund, 0);
    let (id, refund) = canceled[1].offer_canceled_fields();
    assert_eq!(id, first_id);
    assert_eq!(refund, 750);

    fixture.end();
}

#[test]
fun maximum_width_fills_multiply_without_overflow() {
    let max = std::u64::max_value!();
    let mut fixture = start_unit();
    fixture.create(max, max, option::none(), 2);

    let (bought, change) = fixture.take(0, max - 2, max);
    assert_eq!(bought, max - 2);
    assert_eq!(change, 2);

    let (bought, change) = fixture.take(0, 2, 2);
    assert_eq!(bought, 2);
    assert_eq!(change, 0);
    assert_eq!(fixture.cancel(0), 0);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EInvalidTaker,
    location = blast_fun_otc::blast_fun_otc,
)]
fun constructor_rejects_zero_taker_before_zero_amounts() {
    let mut fixture = start_unit();
    fixture.create(0, 0, option::some(@0x0), 0);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EZeroOffered,
    location = blast_fun_otc::blast_fun_otc,
)]
fun constructor_rejects_zero_offered_before_zero_wanted() {
    let mut fixture = start_unit();
    fixture.create(0, 0, option::none(), 0);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EZeroWanted,
    location = blast_fun_otc::blast_fun_otc,
)]
fun constructor_rejects_zero_wanted() {
    let mut fixture = start_unit();
    fixture.create(1, 0, option::none(), 1);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EZeroWanted,
    location = blast_fun_otc::blast_fun_otc,
)]
fun constructor_rejects_zero_wanted_before_the_same_coin_type() {
    let mut fixture = start_unit();
    fixture.create_with_same_coin(1, 0);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::ESameCoin,
    location = blast_fun_otc::blast_fun_otc,
)]
fun constructor_rejects_the_same_coin_type() {
    let mut fixture = start_unit();
    fixture.create_with_same_coin(OFFERED_AMOUNT, WANTED_AMOUNT);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::ENotTaker,
    location = blast_fun_otc::blast_fun_otc,
)]
fun named_taker_offer_rejects_another_sender_before_amount_checks() {
    let mut fixture = start_offer(option::some(TAKER), false);

    fixture.next_tx!(OTHER, |f| {
        f.take(0, WANTED_AMOUNT);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EZeroAmount,
    location = blast_fun_otc::blast_fun_otc,
)]
fun take_rejects_zero_amount_before_the_full_take_rule() {
    let mut fixture = start_offer(option::none(), false);

    fixture.next_tx!(TAKER, |f| {
        f.take(0, WANTED_AMOUNT);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EAmountExceedsBalance,
    location = blast_fun_otc::blast_fun_otc,
)]
fun take_rejects_amount_above_the_balance_before_the_full_take_rule() {
    let mut fixture = start_offer(option::none(), false);

    fixture.next_tx!(TAKER, |f| {
        f.take(OFFERED_AMOUNT + 1, WANTED_AMOUNT + 1);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EAmountExceedsBalance,
    location = blast_fun_otc::blast_fun_otc,
)]
fun taken_offer_rejects_another_take() {
    let mut fixture = start_offer(option::none(), false);

    fixture.next_tx!(TAKER, |f| {
        f.take(OFFERED_AMOUNT, WANTED_AMOUNT);
    });

    fixture.next_tx!(OTHER, |f| {
        f.take(1, WANTED_AMOUNT);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EBelowMinimum,
    location = blast_fun_otc::blast_fun_otc,
)]
fun all_or_nothing_offer_rejects_a_partial_take() {
    let mut fixture = start_offer(option::none(), false);

    fixture.next_tx!(TAKER, |f| {
        f.take(OFFERED_AMOUNT - 1, WANTED_AMOUNT);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EInsufficientPayment,
    location = blast_fun_otc::blast_fun_otc,
)]
fun take_rejects_a_payment_below_the_cost() {
    let mut fixture = start_offer(option::none(), false);

    fixture.next_tx!(TAKER, |f| {
        f.take(OFFERED_AMOUNT, WANTED_AMOUNT - 1);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::ENotMaker,
    location = blast_fun_otc::blast_fun_otc,
)]
fun cancel_rejects_a_sender_other_than_the_maker() {
    let mut fixture = start_offer(option::none(), true);

    fixture.next_tx!(TAKER, |f| {
        f.cancel();
    });

    fixture.end();
}

#[test]
fun rate_changes_only_affect_future_offers_and_fractional_fees_carry() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.set_fee_bps(&blast_acl::witness_for_testing(), 100);
    let (old, new_rate) = collect_one<FeeChanged>().fee_changed_fields();
    assert_eq!(old, 50);
    assert_eq!(new_rate, 100);
    fixture.take(0, 199, 199);
    fixture.take(0, 2, 2);
    fixture.take(0, 199, 199);
    let events = event::events_by_type<OfferTaken>();
    let (_, _, _, first) = events[0].offer_taken_fields();
    let (_, _, paid, second) = events[1].offer_taken_fields();
    let (_, _, _, third) = events[2].offer_taken_fields();
    assert_eq!(first, 0);
    assert_eq!(second, 1);
    assert_eq!(paid - second, 1);
    assert_eq!(third, 1);
    fixture.policy.set_fee_bps(&blast_acl::witness_for_testing(), 0);
    fixture.end();
}

#[test]
fun expiry_and_version_cutover_preserve_recovery() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.clock.set_for_testing(99);
    fixture.take(0, 200, 200);
    fixture.clock.set_for_testing(101);
    fixture.policy.advance_for_testing();
    assert_eq!(fixture.cancel(0), 200);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EExpired,
    location = blast_fun_otc::blast_fun_otc,
)]
fun exact_expiry_blocks_take() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.clock.set_for_testing(100);
    fixture.take(0, 2, 2);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EExpired,
    location = blast_fun_otc::blast_fun_otc,
)]
fun past_expiry_blocks_creation() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.clock.set_for_testing(101);
    fixture.create(2, 2, option::none(), 2);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EFeeChanged,
    location = blast_fun_otc::blast_fun_otc,
)]
fun stale_fee_blocks_creation() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.set_fee_bps(&blast_acl::witness_for_testing(), 49);
    fixture.create(2, 2, option::none(), 2);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EFeeTooHigh,
    location = blast_fun_otc::blast_fun_otc,
)]
fun excess_fee_is_rejected() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.set_fee_bps(&blast_acl::witness_for_testing(), 101);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EFeeUnchanged,
    location = blast_fun_otc::blast_fun_otc,
)]
fun same_fee_is_rejected() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.set_fee_bps(&blast_acl::witness_for_testing(), 50);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EInvalidMinimum,
    location = blast_fun_otc::blast_fun_otc,
)]
fun minimum_must_be_positive() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.create(2, 2, option::none(), 0);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EInvalidMinimum,
    location = blast_fun_otc::blast_fun_otc,
)]
fun minimum_cannot_exceed_escrow() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.create(2, 2, option::none(), 3);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EDust,
    location = blast_fun_otc::blast_fun_otc,
)]
fun minimum_must_pay_seller() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.create(500, 500, option::none(), 1);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::ERemainderTooSmall,
    location = blast_fun_otc::blast_fun_otc,
)]
fun partial_fill_must_leave_tradable_balance() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.take(0, 399, 399);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EWrongVersion,
    location = blast_fun_otc::blast_fun_otc,
)]
fun old_version_blocks_fill_before_amount_check() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.advance_for_testing();
    fixture.take(0, 0, 0);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EWrongVersion,
    location = blast_fun_otc::blast_fun_otc,
)]
fun old_version_blocks_creation() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.advance_for_testing();
    fixture.create(2, 2, option::none(), 2);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EWrongVersion,
    location = blast_fun_otc::blast_fun_otc,
)]
fun old_version_blocks_fee_change() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    fixture.policy.advance_for_testing();
    fixture.policy.set_fee_bps(&blast_acl::witness_for_testing(), 1);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EUnsupportedPayment,
    location = blast_fun_otc::blast_fun_otc,
)]
fun unapproved_payment_type_is_rejected() {
    let mut fixture = start_unit();
    fixture.create(400, 400, option::none(), 2);
    destroy(fixture.new_quote_offer<OFFERED>());
    fixture.end();
}

#[test]
fun live_fee_role_controls_new_terms() {
    let mut fixture = start_unit();
    fixture.exercise_role(false);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = 5, location = blast_admin::blast_acl)]
fun revoked_role_cannot_change_fee() {
    let mut fixture = start_unit();
    fixture.exercise_role(true);
    fixture.end();
}

#[test]
fun native_usdc_payment_splits_proceeds_fee_and_change() {
    let mut fixture = start_unit();
    fixture.settle_quote<USDC>();
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EUnsupportedPayment,
    location = blast_fun_otc::blast_fun_otc,
)]
fun same_symbol_from_another_package_cannot_pay() {
    let mut fixture = start_unit();
    destroy(fixture.new_quote_offer<OtherUSDC>());
    fixture.end();
}

#[test]
fun listing_admin_can_add_an_exact_quote_and_settle() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.policy.set_quote_allowed<OtherUSDC>(&admin, true);

    let (quote, allowed) = collect_one<QuoteAllowed>().quote_allowed_fields();
    assert_eq!(quote, std::type_name::with_original_ids<OtherUSDC>());
    assert_eq!(allowed, true);
    f.settle_quote<OtherUSDC>();
    f.end();
}

#[test]
#[expected_failure(abort_code = 5, location = blast_admin::blast_acl)]
fun revoked_listing_admin_cannot_list() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(true);
    f.policy.set_quote_allowed<OtherUSDC>(&admin, true);
    f.end();
}

#[test]
fun delisting_preserves_refunds_and_relisting_resumes_fills() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.create(400, 400, option::none(), 2);
    f.create(400, 400, option::none(), 2);
    f.take(0, 200, 200);

    f.policy.set_quote_allowed<SUI>(&admin, false);
    let (quote, allowed) = collect_one<QuoteAllowed>().quote_allowed_fields();
    assert_eq!(quote, std::type_name::with_original_ids<SUI>());
    assert_eq!(allowed, false);
    assert_eq!(f.cancel(0), 200);

    f.policy.set_quote_allowed<SUI>(&admin, true);
    let (bought, change) = f.take(0, 400, 400);
    assert_eq!(bought, 400);
    assert_eq!(change, 0);
    f.end();
}

#[test]
fun outstanding_offer_pays_only_the_applied_treasury() {
    let mut f = start_unit();
    f.settle_across_rotation();
    f.end();
}

#[test]
fun removal_frees_a_slot_at_capacity() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.fill_allowlist(&admin);
    f.policy.set_quote_allowed<SUI>(&admin, false);
    f.policy.set_quote_allowed<OtherUSDC>(&admin, true);
    f.settle_quote<OtherUSDC>();
    f.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EUnsupportedPayment,
    location = blast_fun_otc::blast_fun_otc,
)]
fun removed_quote_blocks_creation() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.policy.set_quote_allowed<USDC>(&admin, false);
    destroy(f.new_quote_offer<USDC>());
    f.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EUnsupportedPayment,
    location = blast_fun_otc::blast_fun_otc,
)]
fun removed_quote_blocks_existing_fills() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.create(400, 400, option::none(), 2);
    f.policy.set_quote_allowed<SUI>(&admin, false);
    f.take(0, 200, 200);
    f.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EQuoteUnchanged,
    location = blast_fun_otc::blast_fun_otc,
)]
fun unchanged_quote_is_rejected() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.policy.set_quote_allowed<SUI>(&admin, true);
    f.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EWrongVersion,
    location = blast_fun_otc::blast_fun_otc,
)]
fun old_version_blocks_listing() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.policy.advance_for_testing();
    f.policy.set_quote_allowed<SUI>(&admin, false);
    f.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EQuoteLimit,
    location = blast_fun_otc::blast_fun_otc,
)]
fun allowlist_capacity_is_enforced() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.fill_allowlist(&admin);
    f.policy.set_quote_allowed<OtherUSDC>(&admin, true);
    f.end();
}

#[test]
#[expected_failure(
    abort_code = blast_fun_otc::blast_fun_otc::EQuoteTooLong,
    location = blast_fun_otc::blast_fun_otc,
)]
fun oversized_quote_is_rejected() {
    let mut f = start_unit();
    let admin = f.sign_in<ListingAdmin>(false);
    f.policy.set_quote_allowed<Option<Option<Option<Option<Option<Option<SUI>>>>>>>(&admin, true);
    f.end();
}

// === Test Helpers ===

// Two default quotes plus 62 distinct types reach the policy limit.
fun fill_allowlist(self: &mut UnitFixture, admin: &AdminWitness<ListingAdmin>) {
    self.policy.set_quote_allowed<Quote<bool, u8>>(admin, true);
    self.policy.set_quote_allowed<Quote<bool, u16>>(admin, true);
    self.list_ten_quotes<u8>(admin);
    self.list_ten_quotes<u16>(admin);
    self.list_ten_quotes<u32>(admin);
    self.list_ten_quotes<u64>(admin);
    self.list_ten_quotes<u128>(admin);
    self.list_ten_quotes<u256>(admin);
}

fun list_ten_quotes<T>(self: &mut UnitFixture, admin: &AdminWitness<ListingAdmin>) {
    self.policy.set_quote_allowed<Quote<T, u8>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, u16>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, u32>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, u64>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, u128>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, u256>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, bool>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, address>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, SUI>>(admin, true);
    self.policy.set_quote_allowed<Quote<T, USDC>>(admin, true);
}

fun settle_across_rotation(self: &mut UnitFixture) {
    let delay = self.treasury.delay_ms();
    self.treasury.accept_destination_for_testing(OTHER);
    self.treasury.schedule_destination(&blast_acl::witness_for_testing(), OTHER, delay, &self.clock);

    self.clock.set_for_testing(delay - 1);
    let offered = coin::mint_for_testing<OFFERED>(400, self.scenario.ctx());
    let offer = otc::new(
        &self.policy, offered, 400, option::none(), 2, delay + 1, 50, &self.clock, self.scenario.ctx(),
    );
    self.offers.push_back(offer);
    self.take(0, 200, 200);
    self.scenario.next_tx(TREASURY);
    assert_eq!(self.scenario.take_from_sender<Coin<SUI>>().burn_for_testing(), 1);

    self.clock.set_for_testing(delay);
    self.treasury.apply_destination(&self.clock);
    self.scenario.next_tx(TAKER);
    self.take(0, 200, 200);
    self.scenario.next_tx(OTHER);
    assert_eq!(self.scenario.take_from_sender<Coin<SUI>>().burn_for_testing(), 1);
}

fun new_quote_offer<Quote>(self: &mut UnitFixture): Offer<SUI, Quote> {
    let offered = coin::mint_for_testing<SUI>(100, self.scenario.ctx());
    otc::new<_, Quote>(
        &self.policy, offered, 9_000_000, option::some(TAKER), 100, 100, 50,
        &self.clock, self.scenario.ctx(),
    )
}

fun settle_quote<Quote>(self: &mut UnitFixture) {
    self.new_quote_offer<Quote>().share();
    self.scenario.next_tx(TAKER);
    let mut shared = self.scenario.take_shared<Offer<SUI, Quote>>();
    let mut payment = coin::mint_for_testing<Quote>(10_000_000, self.scenario.ctx());
    let bought = shared.take(
        &self.policy, &self.treasury, 100, &mut payment, &self.clock, self.scenario.ctx(),
    );
    assert_eq!(bought.burn_for_testing(), 100);
    assert_eq!(payment.burn_for_testing(), 1_000_000);
    test_scenario::return_shared(shared);
    self.scenario.next_tx(TREASURY);
    assert_eq!(self.scenario.take_from_sender<Coin<Quote>>().burn_for_testing(), 45_000);
    self.scenario.next_tx(MAKER);
    assert_eq!(self.scenario.take_from_sender<Coin<Quote>>().burn_for_testing(), 8_955_000);
    self.scenario.take_shared<Offer<SUI, Quote>>().cancel(self.scenario.ctx()).destroy_zero();
}

fun sign_in<Role>(self: &mut UnitFixture, revoke: bool): AdminWitness<Role> {
    let (root, mut acl) = blast_acl::new_for_testing(self.scenario.ctx());
    acl.grant_admin(&root, MAKER, self.scenario.ctx());
    self.scenario.next_tx(MAKER);
    let cap = self.scenario.take_from_sender<AdminCap>();
    acl.grant_role<Role>(&root, object::id(&cap));
    if (revoke) acl.revoke_role<Role>(&root, object::id(&cap));
    let witness = acl.sign_in<Role>(&cap);
    destroy(root);
    destroy(acl);
    destroy(cap);

    witness
}

fun exercise_role(self: &mut UnitFixture, revoke: bool) {
    let admin = self.sign_in<FeeAdmin>(revoke);
    self.policy.set_fee_bps(&admin, 100);
    let offered = coin::mint_for_testing<OFFERED>(100, self.scenario.ctx());
    let mut offer = otc::new<_, SUI>(
        &self.policy, offered, 100, option::none(), 2, 100, 100, &self.clock, self.scenario.ctx(),
    );
    let mut payment = coin::mint_for_testing<SUI>(100, self.scenario.ctx());
    let bought = offer.take(
        &self.policy, &self.treasury, 100, &mut payment, &self.clock, self.scenario.ctx(),
    );
    let (_, _, paid, fee) = collect_one<OfferTaken>().offer_taken_fields();
    assert_eq!(paid, 100);
    assert_eq!(fee, 1);
    assert_eq!(bought.burn_for_testing(), 100);
    payment.destroy_zero();
    offer.cancel(self.scenario.ctx()).destroy_zero();
}

macro fun offer_next_tx(
    $fixture: &mut OfferFixture,
    $sender: address,
    $fn: |&mut OfferFixture|,
) {
    let fixture = $fixture;

    fixture.scenario.next_tx($sender);
    $fn(fixture);
}

fun start_unit(): UnitFixture {
    let mut scenario = test_scenario::begin(MAKER);
    otc::init_for_testing(scenario.ctx());
    scenario.next_tx(MAKER);
    let policy = scenario.take_shared<Policy>();
    let treasury = blast_treasury::new_for_testing(TREASURY, scenario.ctx());
    let clock = clock::create_for_testing(scenario.ctx());
    UnitFixture {
        scenario,
        policy,
        treasury,
        clock,
        offers: vector[],
    }
}

fun unit_create(
    self: &mut UnitFixture,
    offered_amount: u64,
    wanted_amount: u64,
    taker: Option<address>,
    min_fill: u64,
) {
    let offered = coin::mint_for_testing<OFFERED>(offered_amount, self.scenario.ctx());

    let offer = otc::new<_, SUI>(
        &self.policy,
        offered,
        wanted_amount,
        taker,
        min_fill,
        100,
        50,
        &self.clock,
        self.scenario.ctx(),
    );
    self.offers.push_back(offer);
}

fun unit_create_with_same_coin(
    self: &mut UnitFixture,
    offered_amount: u64,
    wanted_amount: u64,
) {
    let offered = coin::mint_for_testing<OFFERED>(offered_amount, self.scenario.ctx());
    let offer = otc::new<_, OFFERED>(
        &self.policy,
        offered,
        wanted_amount,
        option::none(),
        1,
        100,
        50,
        &self.clock,
        self.scenario.ctx(),
    );

    destroy(offer);
}

fun unit_offer_id(self: &UnitFixture, index: u64): ID {
    object::id(&self.offers[index])
}

fun unit_take(
    self: &mut UnitFixture,
    index: u64,
    amount: u64,
    budget: u64,
): (u64, u64) {
    let mut payment = coin::mint_for_testing<SUI>(budget, self.scenario.ctx());
    let bought = self.offers[index].take(
        &self.policy, &self.treasury, amount, &mut payment, &self.clock, self.scenario.ctx(),
    );

    (bought.burn_for_testing(), payment.burn_for_testing())
}

fun unit_cancel(self: &mut UnitFixture, index: u64): u64 {
    self.offers.remove(index).cancel(self.scenario.ctx()).burn_for_testing()
}

fun unit_end(self: UnitFixture) {
    destroy(self);
}

fun start_offer(taker: Option<address>, partial_fills: bool): OfferFixture {
    let mut scenario = test_scenario::begin(MAKER);
    otc::init_for_testing(scenario.ctx());
    scenario.next_tx(MAKER);
    let policy = scenario.take_shared<Policy>();
    let treasury = blast_treasury::new_for_testing(TREASURY, scenario.ctx());
    let clock = clock::create_for_testing(scenario.ctx());
    let offered = coin::mint_for_testing<OFFERED>(OFFERED_AMOUNT, scenario.ctx());
    let offer = otc::new<_, SUI>(
        &policy,
        offered,
        WANTED_AMOUNT,
        taker,
        if (partial_fills) 4 else OFFERED_AMOUNT,
        100,
        50,
        &clock,
        scenario.ctx(),
    );
    let offer_id = object::id(&offer);
    let created = collect_one<OfferCreated>();

    offer.share();
    scenario.next_tx(MAKER);
    let offer = scenario.take_shared<Offer<OFFERED, SUI>>();

    OfferFixture {
        scenario,
        policy,
        treasury,
        clock,
        offer: option::some(offer),
        created,
        offer_id,
    }
}

fun collect_one<T: copy + drop>(): T {
    let mut events = event::events_by_type<T>();
    assert!(events.length() == 1);
    events.pop_back()
}

fun offer_assert_created(
    self: &OfferFixture,
    expected_taker: Option<address>,
    expected_partial_fills: bool,
) {
    let (
        offer_id,
        offered_type,
        wanted_type,
        taker,
        offered_amount,
        wanted_amount,
        min_fill,
        expires_at_ms,
        fee_bps,
    ) = self.created.offer_created_fields();

    assert_eq!(offer_id, self.offer_id);
    assert_eq!(offered_type, std::type_name::with_original_ids<OFFERED>());
    assert_eq!(wanted_type, std::type_name::with_original_ids<SUI>());
    assert_eq!(taker, expected_taker);
    assert_eq!(min_fill, if (expected_partial_fills) 4 else OFFERED_AMOUNT);
    assert_eq!(expires_at_ms, 100);
    assert_eq!(fee_bps, 50);
    assert_eq!(offered_amount, OFFERED_AMOUNT);
    assert_eq!(wanted_amount, WANTED_AMOUNT);
}

fun offer_take(self: &mut OfferFixture, amount: u64, budget: u64): (u64, u64) {
    let mut payment = coin::mint_for_testing<SUI>(budget, self.scenario.ctx());
    let bought = self.offer.borrow_mut().take(
        &self.policy, &self.treasury, amount, &mut payment, &self.clock, self.scenario.ctx(),
    );

    (bought.burn_for_testing(), payment.burn_for_testing())
}

fun offer_cancel(self: &mut OfferFixture): u64 {
    self.offer.extract().cancel(self.scenario.ctx()).burn_for_testing()
}

fun offer_offer_id(self: &OfferFixture): ID {
    self.offer_id
}

fun offer_take_sui_payout(self: &OfferFixture): u64 {
    self.scenario.take_from_sender<Coin<SUI>>().burn_for_testing()
}

fun offer_end(self: OfferFixture) {
    destroy(self);
}

// === Imports ===

use blast_fun_otc::blast_fun_otc::{
    Self as otc,
    Offer,
    Policy,
    FeeChanged,
    QuoteAllowed,
    OfferCanceled,
    OfferCreated,
    OfferTaken,
};

use std::unit_test::{assert_eq, destroy};

use 0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC;

use 0x123::other_usdc::USDC as OtherUSDC;

use blast_admin::blast_acl::{Self, AdminCap, AdminWitness};

use blast_core::{blast_domain::{FeeAdmin, ListingAdmin}, blast_treasury::{Self, Treasury}};

use sui::{clock::{Self, Clock}, sui::SUI, coin::{Self, Coin}, event, test_scenario::{Self, Scenario}};

use fun offer_assert_created as OfferFixture.assert_created;

use fun offer_cancel as OfferFixture.cancel;

use fun offer_end as OfferFixture.end;

use fun offer_next_tx as OfferFixture.next_tx;

use fun offer_offer_id as OfferFixture.offer_id;

use fun offer_take as OfferFixture.take;

use fun offer_take_sui_payout as OfferFixture.take_sui_payout;

use fun unit_cancel as UnitFixture.cancel;

use fun unit_create as UnitFixture.create;

use fun unit_create_with_same_coin as UnitFixture.create_with_same_coin;

use fun unit_end as UnitFixture.end;

use fun unit_offer_id as UnitFixture.offer_id;

use fun unit_take as UnitFixture.take;
