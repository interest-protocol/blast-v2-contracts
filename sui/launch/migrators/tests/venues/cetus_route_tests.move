// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// The single Cetus routes' pair proof and checked retype (ADR 0100), the pool-reservation fact
/// `cetus::prepare` emits, and the venue's vault-registry admission. The routes themselves run against real Cetus bytecode in the PTB
/// venue-fork tests, since the Cetus interfaces are `abort 0` link stubs.
module blast_migrators::cetus_route_tests;

// === Test-Only Types ===

public struct MEME() has drop;
public struct QUOTE() has drop;
public struct OTHER() has drop;

// === Tests ===

#[test]
fun seed_keeps_the_preferred_side_when_both_balances_cover_the_venue_quote() {
    assert!(cetus::seed_fixed_side_for_testing(true, 10, 20, 10, 20));
    assert!(!cetus::seed_fixed_side_for_testing(false, 10, 20, 10, 19));
}

#[test]
fun seed_flips_the_preferred_side_on_one_atom_of_rounding_overdraw() {
    assert!(cetus::seed_fixed_side_for_testing(false, 10, 20, 11, 20));
    assert!(!cetus::seed_fixed_side_for_testing(true, 10, 20, 10, 21));
}

#[test]
/// One route serves both Cetus coin orders: it reports which side the Meme is on.
fun the_route_locates_meme_in_either_coin_order() {
    assert!(cetus::is_meme_coin_a_for_testing<MEME, QUOTE, MEME, QUOTE>());
    assert!(!cetus::is_meme_coin_a_for_testing<MEME, QUOTE, QUOTE, MEME>());
}

#[test]
#[expected_failure(abort_code = blast_migrators::errors::EWrongCoinPair, location = blast_migrators::cetus)]
/// A pair that is not exactly the sale's Meme and Quote is rejected before any retype.
fun the_route_rejects_a_foreign_coin_pair() {
    cetus::is_meme_coin_a_for_testing<MEME, QUOTE, MEME, OTHER>();
}

#[test]
#[expected_failure(abort_code = blast_migrators::errors::EWrongCoinPair, location = blast_migrators::cetus)]
/// Naming the Meme on both sides is not the sale's pair either.
fun the_route_rejects_the_same_coin_twice() {
    cetus::is_meme_coin_a_for_testing<MEME, QUOTE, MEME, MEME>();
}

#[test]
/// With Meme as coin A the pair keeps its order; otherwise it swaps, in both directions, and every
/// value arrives intact.
fun a_reorder_maps_either_coin_order_onto_the_other() {
    let mut ctx = tx_context::dummy();

    let (coin_a, coin_b) = cetus::reorder_for_testing<_, _, Balance<MEME>, Balance<QUOTE>>(
        balance::create_for_testing<MEME>(7),
        balance::create_for_testing<QUOTE>(11),
        true,
        &mut ctx,
    );
    assert_eq!(coin_a.destroy_for_testing(), 7);
    assert_eq!(coin_b.destroy_for_testing(), 11);

    let (coin_a, coin_b) = cetus::reorder_for_testing<_, _, Balance<QUOTE>, Balance<MEME>>(
        balance::create_for_testing<MEME>(7),
        balance::create_for_testing<QUOTE>(11),
        false,
        &mut ctx,
    );
    assert_eq!(coin_a.destroy_for_testing(), 11);
    assert_eq!(coin_b.destroy_for_testing(), 7);

    let (meme, quote) = cetus::reorder_for_testing<_, _, Balance<MEME>, Balance<QUOTE>>(
        balance::create_for_testing<QUOTE>(11),
        balance::create_for_testing<MEME>(7),
        false,
        &mut ctx,
    );
    assert_eq!(meme.destroy_for_testing(), 7);
    assert_eq!(quote.destroy_for_testing(), 11);
}

#[test]
#[expected_failure(abort_code = sui::dynamic_field::EFieldTypeMismatch, location = sui::dynamic_field)]
/// The framework refuses to hand a stored balance back under any other type.
fun a_reorder_to_another_type_aborts_in_the_framework() {
    let mut ctx = tx_context::dummy();

    let (coin_a, coin_b) = cetus::reorder_for_testing<_, _, Balance<QUOTE>, Balance<MEME>>(
        balance::create_for_testing<MEME>(7),
        balance::create_for_testing<QUOTE>(11),
        true,
        &mut ctx,
    );
    destroy(coin_a);
    destroy(coin_b);
    abort
}

#[test]
/// The reservation is typed by the pair and names the reserved capability and the tick spacing the
/// migration will use.
fun the_pool_reservation_records_the_pair_the_capability_and_the_tick_spacing() {
    let pool_creation_cap_id = @0xCA9.to_id();

    events::cetus_pool_reserved<MEME, QUOTE>(pool_creation_cap_id, 60);

    assert_eq!(
        event::events_by_type<CetusPoolReserved<MEME, QUOTE>>(),
        vector[events::cetus_pool_reserved_for_testing(pool_creation_cap_id, 60)],
    );
}

#[test]
#[expected_failure(abort_code = blast_migrators::errors::EVenueNotPrepared, location = blast_migrators::cetus)]
/// A coin Cetus never prepared has no reservation to migrate with, and can no longer get one once
/// its sale started, so the venue refuses to state its readiness for it.
fun an_unprepared_coin_is_never_ready_for_cetus() {
    let mut scenario = test_scenario::begin(@0xA);
    venue_config::init_for_testing(scenario.ctx());
    scenario.next_tx(@0xA);
    let venue_config = scenario.take_shared<VenueConfig>();

    cetus::prepared_tick_spacing_for_testing<MEME>(&venue_config);

    abort
}

#[test]
/// The bytes are the mainnet proof 0x7f3662a37b3f9482c791cee0d38d11c18bae74d7a716ac8e7aa6da160a8629a0;
/// its vault's `VaultCreated` event reports the same liquidity.
fun a_mainnet_burn_proof_yields_the_migration_seed() {
    let proof = x"7f3662a37b3f9482c791cee0d38d11c18bae74d7a716ac8e7aa6da160a8629a0184365747573204275726e6564204c50207c20506f6f6c2d311650726f6f66206f66204365747573204c50204275726e7468747470733a2f2f627137626b76646a65376776676d763636687278647937777835683567677472726e6d74363672646b6b656862363472767a33712e617277656176652e6e65742f4444345656476b6e7a564d797676486a6365503276305f54476e474c5754393649314b4963507552726e63673546218d23e1686ec635aa2673410090f5228db59d925ee7d3c3dceaf7dc58f508616ba39ed36e98c04b836f9fe63f1d0f8c778f1c1802b15c2aef27b5bd6001000000000000004e633165396264303937613430333163333034666630353631393463663638383064383535633231303531643861633862646634333732646563343130376337333a3a626c6173743a3a424c4153544a303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030323a3a7375693a3a535549164365747573204c50207c20506f6f6c34353430362d31184365747573204c697175696469747920506f736974696f6e7468747470733a2f2f627137626b76646a65376776676d763636687278647937777835683567677472726e6d74363672646b6b656862363472767a33712e617277656176652e6e65742f4444345656476b6e7a564d797676486a6365503276305f54476e474c5754393649314b4963507552726e63303bf9ffd0c406004642ed16350b00000000000000000000";
    assert_eq!(cetus::burned_liquidity_for_testing(proof), 12_322_645_819_974);
}

#[test]
fun a_pair_cetus_allows_passes_the_coin_check() {
    cetus::assert_coins_allowed_for_testing(true, true);
}

#[test]
#[expected_failure(abort_code = blast_migrators::errors::ECoinDenied, location = blast_migrators::cetus)]
fun a_denied_meme_is_rejected_before_the_sale() {
    cetus::assert_coins_allowed_for_testing(false, true);
}

#[test]
#[expected_failure(abort_code = blast_migrators::errors::ECoinDenied, location = blast_migrators::cetus)]
fun a_denied_quote_is_rejected_before_the_sale() {
    cetus::assert_coins_allowed_for_testing(true, false);
}

#[test]
/// The vault registry admits the Cetus venue's witness at its publication delay of zero.
fun the_vault_registry_admits_the_cetus_venue() {
    let mut ctx = tx_context::dummy();
    let mut registry = blast_vault_package::empty_registry_for_testing(&mut ctx);
    let vault_version = blast_vault_package::version_for_testing(&mut ctx);
    let clock = clock::create_for_testing(&mut ctx);
    let admin = blast_acl::witness_for_testing<VenueAdmin>();

    registry.schedule_witness<Venue>(&admin, &vault_version, &clock);
    registry.apply_witness<Venue>(&vault_version, &clock);

    let admitted = event::events_by_type<SetApplied<WitnessesKey, TypeName>>().map!(|applied| {
        let (_, _, change, _) = applied.set_applied_fields();
        change.member().destroy_some()
    });
    assert_eq!(admitted, vector[type_name::with_original_ids<Venue>()]);
    destroy(registry);
    destroy(vault_version);
    clock.destroy_for_testing();
}

#[test]
fun auto_lp_adds_what_the_scarcer_balance_funds() {
    assert_eq!(liquidity(ONE / 2, ONE, ONE * 2, 1_000_000, 1_000_000), 2_000_000);
    assert_eq!(liquidity(ONE / 2, ONE, ONE * 2, 1_000, U64_MAX), 2_000);
    assert_eq!(liquidity(ONE / 2, ONE, ONE * 2, U64_MAX, 1_000), 2_000);
    assert_eq!(liquidity(ONE / 2, ONE, ONE * 2, 0, U64_MAX), 0);
}

#[test]
fun auto_lp_waits_while_the_price_is_on_or_outside_the_range() {
    vector[ONE / 4, ONE / 2, ONE * 2, ONE * 4].do!(|price| {
        assert_eq!(liquidity(ONE / 2, price, ONE * 2, 1_000_000, 1_000_000), 0);
    });
}

#[test]
/// Fixing the whole balance on one side would need more than `u64::MAX` of the other here, where
/// Cetus's own quote aborts.
fun auto_lp_near_either_range_edge_is_limited_by_the_other_balance() {
    let near_lower = MIN_SQRT_PRICE + 1;
    let near_upper = MAX_SQRT_PRICE - 1;
    assert_eq!(liquidity(MIN_SQRT_PRICE, near_lower, MAX_SQRT_PRICE, 1_000_000_000_000, U64_MAX), 232);
    assert_eq!(
        liquidity(MIN_SQRT_PRICE, near_upper, MAX_SQRT_PRICE, U64_MAX, 1_000_000_000_000),
        232,
    );
}

#[test]
/// The two venues share one sizing; Bluefin holds back two atoms of each balance.
fun auto_lp_sizing_matches_bluefins_beside_its_margin() {
    let prices = vector[MIN_SQRT_PRICE + 1, ONE / 3, ONE, ONE * 3, MAX_SQRT_PRICE - 1];
    let amounts = vector[0, 1, 12_345, 1_000_000_000_000, U64_MAX - 2];
    prices.do!(|price| {
        amounts.do_ref!(|amount_a| amounts.do_ref!(|amount_b| {
            assert_eq!(
                liquidity(MIN_SQRT_PRICE, price, MAX_SQRT_PRICE, *amount_a, *amount_b),
                bluefin::auto_lp_liquidity_for_testing(
                    MIN_SQRT_PRICE,
                    price,
                    MAX_SQRT_PRICE,
                    *amount_a + 2,
                    *amount_b + 2,
                ),
            );
        }));
    });
}

// === Test Helpers ===

fun liquidity(lower: u128, price: u128, upper: u128, amount_a: u64, amount_b: u64): u128 {
    cetus::auto_lp_liquidity_for_testing(lower, price, upper, amount_a, amount_b)
}

// === Constants ===

/// 1.0 in Q64.64.
const ONE: u128 = 1 << 64;

/// Cetus's full-range sqrt-price bounds.
const MIN_SQRT_PRICE: u128 = 4_295_048_016;

const MAX_SQRT_PRICE: u128 = 79_226_673_515_401_279_992_447_579_055;

const U64_MAX: u64 = 18_446_744_073_709_551_615;

// === Imports ===

use blast_admin::{blast_acl, delayed_set::SetApplied};

use blast_core::blast_domain::VenueAdmin;

use blast_migrators::{
    bluefin,
    cetus::{Self, Venue},
    events::{Self, CetusPoolReserved},
    venue_config::{Self, VenueConfig}
};

use blast_vault::blast_vault_package::{Self, WitnessesKey};

use std::{type_name::{Self, TypeName}, unit_test::{assert_eq, destroy}};

use sui::{balance::{Self, Balance}, clock, event, test_scenario};
