// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// Order lifecycle: creation terms, keeper fills against the floor, fee routing to the core
/// treasury, DCA scheduling, and the owner's and anyone's exits.
module blast_orders::order_tests;

// === Constants ===

const OWNER: address = @0xA0;

const RECIPIENT: address = @0xB0;

const KEEPER: address = @0xC0;

const STRANGER: address = @0xD0;

const TREASURY: address = @0x7EA5;

const START_MS: u64 = 1_000_000;

const HOUR_MS: u64 = 3_600_000;

const DAY_MS: u64 = 86_400_000;

const FEE_BPS: u64 = 5;

// === Test-Only Types ===

public struct IN() has drop;

public struct OUT() has drop;

public struct Fixture {
    scenario: Scenario,
    clock: Clock,
    version: PackageVersion<BLAST_ORDERS>,
    fee_rate: FeeRate,
    treasury: Treasury,
}

// === Tests ===

#[test]
fun a_limit_fills_at_its_floor_and_pays_both_fee_halves_to_the_treasury() {
    let mut f = start();
    // At least 2 OUT per IN.
    let mut order = f.create(1_000_000_000, trigger::limit(), price::new(2, 1));
    f.fill(&mut order, 2_000_000_000);

    let filled = event::events_by_type<OrderFilled<IN, OUT>>();
    assert_eq!(filled.length(), 1);
    let (order_id, input, output, input_fee, output_fee, fills_left) =
        filled[0].order_filled_fields();
    assert_eq!(order_id, object::id(&order));
    assert_eq!(input, 1_000_000_000);
    assert_eq!(output, 2_000_000_000);
    // Half of 5 bps on each side.
    assert_eq!(input_fee, 250_000);
    assert_eq!(output_fee, 500_000);
    assert_eq!(fills_left, 0);

    assert_eq!(f.received<OUT>(RECIPIENT), 2_000_000_000 - 500_000);
    assert_eq!(f.received<OUT>(TREASURY), 500_000);
    assert_eq!(f.received<IN>(TREASURY), 250_000);
    assert_eq!(order.filled_input(), 1_000_000_000);
    assert_eq!(order.filled_output(), 2_000_000_000);
    assert_eq!(order.balance_value(), 0);

    // Anyone retires a finished order.
    f.scenario.next_tx(STRANGER);
    order.retire(&f.clock, f.scenario.ctx());
    let closed = event::events_by_type<OrderClosed<IN, OUT>>();
    let (_, refund, cancelled) = closed[0].order_closed_fields();
    assert_eq!(refund, 0);
    assert!(!cancelled);
    f.end();
}

#[test]
fun creation_records_its_terms() {
    let mut f = start();
    let stop = price::new(3, 1);
    let order = f.create(1_000, trigger::stop_loss(stop), price::new(5, 2));

    let created = event::events_by_type<OrderCreated<IN, OUT>>();
    let (order_id, recipient, recorded, input_amount, floor, expires, fee) =
        created[0].order_created_fields();
    assert_eq!(order_id, object::id(&order));
    assert_eq!(recipient, RECIPIENT);
    assert_eq!(recorded, trigger::stop_loss(stop));
    assert_eq!(input_amount, 1_000);
    assert_eq!(floor, price::new(5, 2));
    assert_eq!(expires, START_MS + DAY_MS);
    assert_eq!(fee, FEE_BPS);
    assert_eq!(order.owner(), OWNER);
    assert_eq!(order.recipient(), RECIPIENT);
    assert_eq!(order.trigger().stop(), option::some(stop));
    assert_eq!(order.fee().value(), FEE_BPS);
    assert_eq!(order.fills_left(), 1);
    assert_eq!(order.next_slice(), 1_000);
    assert_eq!(order.expires_at_ms(), START_MS + DAY_MS);
    assert_eq!(order.floor().output(), 5);
    assert_eq!(order.floor().input(), 2);

    order.share();
    f.end();
}

#[test]
fun every_trigger_records_its_own_facts() {
    assert_eq!(trigger::take_profit().fills(), 1);
    assert_eq!(trigger::limit().interval_duration_ms(), 0);
    assert_eq!(trigger::trailing_stop(1_000).drop().map!(|drop| drop.value()), option::some(1_000));
    assert_eq!(trigger::trailing_stop(9_999).fills(), 1);
    assert!(trigger::limit().drop().is_none());
    assert!(trigger::limit().stop().is_none());
    let dca = trigger::dca(255, 2_592_000_000);
    assert_eq!(dca.fills(), 255);
    assert_eq!(dca.interval_duration_ms(), 2_592_000_000);
}

#[test]
fun a_dca_fills_on_schedule_and_conserves_every_unit() {
    let mut f = start();
    let mut order = f.create(1_000_000, trigger::dca(3, HOUR_MS), price::new(1, 1));
    assert_eq!(order.next_slice(), 333_333);
    f.fill(&mut order, 333_333);
    assert_eq!(order.next_fill_at_ms(), START_MS + HOUR_MS);
    f.clock.increment_for_testing(HOUR_MS);
    f.fill(&mut order, 333_333);
    f.clock.increment_for_testing(HOUR_MS);
    assert_eq!(order.next_slice(), 333_334);
    f.fill(&mut order, 333_334);
    assert_eq!(order.filled_input(), 1_000_000);
    assert_eq!(order.balance_value(), 0);
    assert_eq!(order.next_slice(), 0);
    // Each slice pays floor(333_333 * 5 / 20_000) = 83 per side; the last 83 too.
    assert_eq!(f.received<OUT>(TREASURY), 83 * 3);
    assert_eq!(f.received<OUT>(RECIPIENT), 1_000_000 - 83 * 3);
    destroy(order);
    f.end();
}

#[test]
fun fee_halves_round_down_and_a_dust_fill_pays_nothing() {
    let mut f = start();
    // 3,999 * 5 / 20,000 rounds to 0; 4,000 pays 1.
    let mut dust = f.create(3_999, trigger::limit(), price::new(1, 1));
    f.fill(&mut dust, 3_999);
    assert_eq!(f.received<OUT>(TREASURY), 0);
    let mut paying = f.create(4_000, trigger::limit(), price::new(1, 1));
    f.fill(&mut paying, 4_000);
    assert_eq!(f.received<OUT>(TREASURY), 1);
    destroy(dust);
    destroy(paying);
    f.end();
}

#[test]
fun a_fill_exactly_at_the_floor_one_millisecond_before_expiry_settles() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::take_profit(), price::new(3, 2));
    f.clock.increment_for_testing(DAY_MS - 1);
    f.fill(&mut order, 1_500);
    assert_eq!(order.fills_left(), 0);
    destroy(order);
    f.end();
}

#[test]
fun the_floor_is_compared_exactly_at_the_u64_limit() {
    let max = std::u64::max_value!();
    let floor = price::new(max, max - 1);
    assert!(floor.is_met_by(max - 1, max));
    assert!(!floor.is_met_by(max, max));
    assert!(floor.is_at_least(&price::new(1, 1)));
    assert!(!price::new(1, 1).is_at_least(&floor));
}

#[test]
fun the_edges_of_every_creation_bound_are_accepted() {
    let mut f = start();
    // A lifetime of exactly 366 days.
    let input = coin::mint_for_testing<IN>(1_000, f.scenario.ctx());
    let longest = order::new<IN, OUT>(
        &f.fee_rate,
        &f.version,
        input,
        trigger::limit(),
        price::new(1, 1),
        RECIPIENT,
        START_MS + 366 * DAY_MS,
        FEE_BPS,
        &f.clock,
        f.scenario.ctx(),
    );
    // As many units as fills, and a schedule one millisecond shorter than the lifetime.
    let tightest = f.create(2, trigger::dca(2, DAY_MS - 1), price::new(1, 1));
    // A stop exactly at its floor.
    let level = f.create(1_000, trigger::stop_loss(price::new(1, 1)), price::new(2, 2));
    destroy(longest);
    destroy(tightest);
    destroy(level);
    f.end();
}

#[test]
fun the_owner_cancels_and_recovers_the_unfilled_input_while_paused() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::dca(2, HOUR_MS), price::new(1, 1));
    f.fill(&mut order, 500);
    f.pause(constants::valid_pause_bits!());

    f.scenario.next_tx(OWNER);
    let refund = order.cancel(f.scenario.ctx());
    assert_eq!(refund.value(), 500);
    let closed = event::events_by_type<OrderClosed<IN, OUT>>();
    let (_, refunded, cancelled) = closed[0].order_closed_fields();
    assert_eq!(refunded, 500);
    assert!(cancelled);
    refund.burn_for_testing();
    f.end();
}

#[test]
fun anyone_retires_an_expired_partly_filled_dca_for_its_owner() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::dca(2, HOUR_MS), price::new(1, 1));
    f.fill(&mut order, 500);
    f.clock.increment_for_testing(DAY_MS);
    f.scenario.next_tx(STRANGER);
    order.retire(&f.clock, f.scenario.ctx());
    assert_eq!(f.received<IN>(OWNER), 500);
    f.end();
}

#[test]
fun a_new_fee_reaches_only_new_orders() {
    let mut f = start();
    let mut order = f.create(1_000_000_000, trigger::limit(), price::new(1, 1));
    let Fixture { fee_rate, version, .. } = &mut f;
    fee_rate.set_fee_bps(version, &blast_acl::witness_for_testing<FeeAdmin>(), 100);
    f.fill(&mut order, 1_000_000_000);
    assert_eq!(f.received<OUT>(TREASURY), 250_000);
    destroy(order);
    f.end();
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EBelowFloor, location = blast_orders::order)]
fun a_fill_below_the_floor_aborts() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::limit(), price::new(2, 1));
    f.fill(&mut order, 1_999);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EFinished, location = blast_orders::order)]
fun a_one_fill_order_cannot_fill_twice() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::limit(), price::new(1, 1));
    f.fill(&mut order, 1_000);
    f.fill(&mut order, 1_000);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::ETooEarly, location = blast_orders::order)]
fun a_dca_waits_its_interval() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::dca(3, HOUR_MS), price::new(1, 1));
    f.fill(&mut order, 333);
    f.clock.increment_for_testing(HOUR_MS - 1);
    f.fill(&mut order, 333);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EExpired, location = blast_orders::order)]
fun an_expired_order_cannot_fill() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::limit(), price::new(1, 1));
    f.clock.increment_for_testing(DAY_MS);
    f.fill(&mut order, 1_000);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EWrongOrder, location = blast_orders::order)]
fun a_slice_settles_only_against_its_own_order() {
    let mut f = start();
    let mut strict = f.create(1_000, trigger::limit(), price::new(10, 1));
    let mut loose = f.create(1_000, trigger::limit(), price::new(1, 1));
    let keeper = blast_acl::witness_for_testing<OrderKeeper>();
    let (fill, sold) = strict.take_slice(
        &f.version,
        &keeper,
        &f.treasury,
        &f.clock,
        f.scenario.ctx(),
    );
    sold.burn_for_testing();
    let bought = coin::mint_for_testing<OUT>(1_000, f.scenario.ctx());
    loose.settle_fill(&f.version, &f.treasury, fill, bought, f.scenario.ctx());
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::ENotOwner, location = blast_orders::order)]
fun only_the_owner_cancels() {
    let mut f = start();
    let order = f.create(1_000, trigger::limit(), price::new(1, 1));
    f.scenario.next_tx(STRANGER);
    let refund = order.cancel(f.scenario.ctx());
    refund.burn_for_testing();
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EStillOpen, location = blast_orders::order)]
fun an_open_order_cannot_be_retired() {
    let mut f = start();
    let order = f.create(1_000, trigger::limit(), price::new(1, 1));
    order.retire(&f.clock, f.scenario.ctx());
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EFeeChanged, location = blast_orders::order)]
fun creation_requires_the_approved_fee() {
    let mut f = start();
    let _order = f.create_with(1_000, trigger::limit(), price::new(1, 1), RECIPIENT, DAY_MS, 4);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidRecipient, location = blast_orders::order)]
fun the_recipient_is_never_the_zero_address() {
    let mut f = start();
    let _order = f.create_with(1_000, trigger::limit(), price::new(1, 1), @0x0, DAY_MS, FEE_BPS);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::ESameCoin, location = blast_orders::order)]
fun input_and_output_coins_differ() {
    let mut f = start();
    let input = coin::mint_for_testing<IN>(1_000, f.scenario.ctx());
    let _order = order::new<IN, IN>(
        &f.fee_rate,
        &f.version,
        input,
        trigger::limit(),
        price::new(1, 1),
        RECIPIENT,
        START_MS + DAY_MS,
        FEE_BPS,
        &f.clock,
        f.scenario.ctx(),
    );
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidStop, location = blast_orders::order)]
fun a_stop_sits_at_or_above_its_floor() {
    let mut f = start();
    let _order = f.create(1_000, trigger::stop_loss(price::new(1, 2)), price::new(1, 1));
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidExpiry, location = blast_orders::order)]
fun an_order_lives_at_most_366_days() {
    let mut f = start();
    let _order = f.create_with(
        1_000,
        trigger::limit(),
        price::new(1, 1),
        RECIPIENT,
        366 * DAY_MS + 1,
        FEE_BPS,
    );
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidExpiry, location = blast_orders::order)]
fun an_order_expires_in_the_future() {
    let mut f = start();
    let _order = f.create_with(1_000, trigger::limit(), price::new(1, 1), RECIPIENT, 0, FEE_BPS);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidFills, location = blast_orders::trigger)]
fun a_dca_has_at_least_two_fills() {
    trigger::dca(1, HOUR_MS);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidFills, location = blast_orders::trigger)]
fun a_dca_has_at_most_255_fills() {
    trigger::dca(256, HOUR_MS);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidSchedule, location = blast_orders::trigger)]
fun a_dca_interval_is_positive() {
    trigger::dca(2, 0);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidSchedule, location = blast_orders::trigger)]
fun a_dca_interval_is_at_most_30_days() {
    trigger::dca(2, 2_592_000_001);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidSchedule, location = blast_orders::order)]
fun a_dca_schedule_finishes_before_expiry() {
    let mut f = start();
    // 25 fills an hour apart span exactly the 24-hour lifetime.
    let _order = f.create(1_000, trigger::dca(25, HOUR_MS), price::new(1, 1));
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidAmount, location = blast_orders::order)]
fun every_fill_gets_at_least_one_unit() {
    let mut f = start();
    let _order = f.create(2, trigger::dca(3, HOUR_MS), price::new(1, 1));
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidDrop, location = blast_orders::trigger)]
fun a_trailing_drop_is_below_the_whole_price() {
    trigger::trailing_stop(10_000);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidDrop, location = blast_orders::trigger)]
fun a_trailing_drop_is_positive() {
    trigger::trailing_stop(0);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidPrice, location = blast_orders::price)]
fun a_price_has_no_zero_output() {
    price::new(0, 1);
    abort
}

#[test]
#[expected_failure(abort_code = blast_orders::errors::EInvalidPrice, location = blast_orders::price)]
fun a_price_has_no_zero_input() {
    price::new(1, 0);
    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun a_paused_package_stops_fills() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::limit(), price::new(1, 1));
    f.pause(constants::fill_pause_bit!());
    f.fill(&mut order, 1_000);
    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun a_paused_package_stops_creation_before_checking_its_terms() {
    let mut f = start();
    f.pause(constants::create_pause_bit!());
    let _order = f.create_with(1_000, trigger::limit(), price::new(1, 1), @0x0, 0, 4);
    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun a_stale_version_stops_creation_before_checking_its_terms() {
    let mut f = start();
    f.version.set_version_for_testing(constants::version!() + 1);
    let _order = f.create_with(1_000, trigger::limit(), price::new(1, 1), @0x0, 0, 4);
    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun a_stale_version_stops_fills() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::limit(), price::new(1, 1));
    f.version.set_version_for_testing(constants::version!() + 1);
    f.fill(&mut order, 1_000);
    abort
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun a_stale_version_stops_settlement() {
    let mut f = start();
    let mut order = f.create(1_000, trigger::limit(), price::new(1, 1));
    let keeper = blast_acl::witness_for_testing<OrderKeeper>();
    let (fill, sold) = order.take_slice(
        &f.version,
        &keeper,
        &f.treasury,
        &f.clock,
        f.scenario.ctx(),
    );
    sold.burn_for_testing();
    f.version.set_version_for_testing(constants::version!() + 1);
    let bought = coin::mint_for_testing<OUT>(1_000, f.scenario.ctx());
    order.settle_fill(&f.version, &f.treasury, fill, bought, f.scenario.ctx());
    abort
}

// === Test Helpers ===

fun start(): Fixture {
    let mut scenario = test_scenario::begin(OWNER);
    let mut clock = clock::create_for_testing(scenario.ctx());
    clock.set_for_testing(START_MS);
    let version = blast_orders::blast_orders::version_for_testing(scenario.ctx());
    let fee_rate = fee_rate::new_for_testing(scenario.ctx());
    let treasury = blast_treasury::new_for_testing(TREASURY, scenario.ctx());

    Fixture { scenario, clock, version, fee_rate, treasury }
}

fun create(f: &mut Fixture, amount: u64, trigger: Trigger, floor: Price): Order<IN, OUT> {
    f.create_with(amount, trigger, floor, RECIPIENT, DAY_MS, FEE_BPS)
}

/// Creates as the owner with an expiry `lifetime_duration_ms` after the fixture's start.
fun create_with(
    f: &mut Fixture,
    amount: u64,
    trigger: Trigger,
    floor: Price,
    recipient: address,
    lifetime_duration_ms: u64,
    fee_bps: u64,
): Order<IN, OUT> {
    f.scenario.next_tx(OWNER);
    let input = coin::mint_for_testing<IN>(amount, f.scenario.ctx());

    order::new(
        &f.fee_rate,
        &f.version,
        input,
        trigger,
        floor,
        recipient,
        START_MS + lifetime_duration_ms,
        fee_bps,
        &f.clock,
        f.scenario.ctx(),
    )
}

/// The keeper takes the next slice, burns it as if swapped, and settles `output`.
fun fill(f: &mut Fixture, order: &mut Order<IN, OUT>, output: u64) {
    f.scenario.next_tx(KEEPER);
    let keeper = blast_acl::witness_for_testing<OrderKeeper>();
    let (fill, sold) = order.take_slice(
        &f.version,
        &keeper,
        &f.treasury,
        &f.clock,
        f.scenario.ctx(),
    );
    sold.burn_for_testing();
    let bought = coin::mint_for_testing<OUT>(output, f.scenario.ctx());
    order.settle_fill(&f.version, &f.treasury, fill, bought, f.scenario.ctx());
}

fun pause(f: &mut Fixture, bits: u8) {
    package_admin::pause(
        &mut f.version,
        &blast_acl::witness_for_testing<PauseAdmin<BLAST_ORDERS>>(),
        bits,
    );
}

/// Every coin of `T` sent to `who` in earlier transactions, burned and summed.
fun received<T>(f: &mut Fixture, who: address): u64 {
    f.scenario.next_tx(who);
    let mut total = 0;
    while (test_scenario::has_most_recent_for_address<Coin<T>>(who)) {
        let coin = f.scenario.take_from_address<Coin<T>>(who);
        total = total + coin.burn_for_testing();
    };

    total
}

fun end(self: Fixture) {
    let Fixture { scenario, clock, version, fee_rate, treasury } = self;
    clock.destroy_for_testing();
    destroy(version);
    destroy(fee_rate);
    destroy(treasury);
    scenario.end();
}

// === Imports ===

use blast_admin::{
    blast_acl,
    package_admin::{Self, PauseAdmin},
    package_version::PackageVersion,
};

use blast_core::{blast_domain::FeeAdmin, blast_treasury::{Self, Treasury}};

use blast_orders::{
    blast_orders::{BLAST_ORDERS, OrderKeeper},
    constants,
    events::{OrderClosed, OrderCreated, OrderFilled},
    fee_rate::{Self, FeeRate},
    order::{Self, Order},
    price::{Self, Price},
    trigger::{Self, Trigger},
};

use std::unit_test::{assert_eq, destroy};

use sui::{clock::{Self, Clock}, coin::{Self, Coin}, event, test_scenario::{Self, Scenario}};
