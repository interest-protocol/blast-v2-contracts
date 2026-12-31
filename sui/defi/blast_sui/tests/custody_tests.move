// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::custody_tests;

// === Constants ===

const USER: address = @0xA11CE;

const MIST_PER_SUI: u64 = 1_000_000_000;

// === Test-Only Types ===

/// Native system with two genesis validators for direct ledger operations.
public struct CustodyFixture {
    runner: TestRunner,
    system_state: Option<SuiSystemState>,
    pool_id: Option<ID>,
}

// === Tests ===

/// An overstated valuation cannot underpay: native under-delivery aborts.
#[test]
#[expected_failure(
    abort_code = errors::EInsufficientNativeRedemption,
    location = blast_sui::custody,
)]
fun withdraw_exact_fails_closed_when_native_output_lags_the_valuation() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);
        // A fabricated doubled rate simulates a decreased pool exchange rate.
        ledger.revalue(&f.pool(), custody::new_rate(0, 2, 1));

        let rates = f.rates_at(2, 1);
        let sui_out = ledger.withdraw_exact(f.system!(), 3 * MIST_PER_SUI, &rates, f.ctx!());

        destroy(sui_out);
    });

    destroy(ledger);
    fixture.end();
}

/// The rounding margin pushes a withdrawal of the whole position past the held tokens, so the
/// entire native position redeems and nothing is left to value.
#[test]
fun withdraw_exact_redeems_the_whole_active_position_when_the_margin_exceeds_it() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);
        assert_eq!(ledger.active_pool_tokens(&f.pool()), 2 * MIST_PER_SUI);

        let rates = f.rates_at(1, 1);
        let sui_out = ledger.withdraw_exact(f.system!(), 2 * MIST_PER_SUI, &rates, f.ctx!());

        assert_eq!(sui_out.value(), 2 * MIST_PER_SUI);
        assert_eq!(ledger.active_pool_tokens(&f.pool()), 0);
        assert_eq!(ledger.assets(), 0);
        destroy(sui_out);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun transferring_every_active_token_moves_the_whole_native_position() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let source = ledger.borrow_mut();
        f.activate_at_par(source);
        let held = source.active_pool_tokens(&f.pool());
        assert_eq!(held, 2 * MIST_PER_SUI);
        let mut destination = custody::new();
        destination.add_position(f.pool());

        let pool_id = f.pool();
        source.transfer_active_tokens(
            &mut destination,
            &pool_id,
            held,
            custody::new_rate(0, 1, 1),
            f.ctx!(),
        );

        assert_eq!(source.active_pool_tokens(&f.pool()), 0);
        assert_eq!(source.assets(), 0);
        assert_eq!(destination.active_pool_tokens(&f.pool()), held);
        assert_eq!(destination.assets(), held);
        destroy(destination);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun stale_receipts_take_their_own_slots_until_the_ledger_cap_skips_delegation() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.stake_more(ledger.borrow_mut(), 3 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger.borrow()), 5 * MIST_PER_SUI);
        assert_eq!(ledger.borrow().liquid_sui(), 0);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.stake_more(ledger.borrow_mut(), 4 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger.borrow()), 9 * MIST_PER_SUI);
        assert_eq!(ledger.borrow().liquid_sui(), 0);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        // Three stale receipts fill the ledger and the newest cannot join a
        // fourth activation epoch: delegation skips and the deposit stays
        // liquid, still counted at face value.
        f.stake_more(ledger.borrow_mut(), 5 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger.borrow()), 9 * MIST_PER_SUI);
        assert_eq!(ledger.borrow().liquid_sui(), 5 * MIST_PER_SUI);
        assert_eq!(ledger.borrow().assets(), 14 * MIST_PER_SUI);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun same_epoch_stake_joins_the_newest_receipt_even_at_the_ledger_cap() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.stake_more(ledger.borrow_mut(), 3 * MIST_PER_SUI);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.stake_more(ledger.borrow_mut(), 4 * MIST_PER_SUI);
        // The ledger is full, but the newest receipt shares this epoch's
        // activation, so a further same-epoch stake joins it instead of
        // skipping.
        f.stake_more(ledger.borrow_mut(), 5 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger.borrow()), 14 * MIST_PER_SUI);
        assert_eq!(ledger.borrow().liquid_sui(), 0);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        // A new activation epoch cannot join and finds no free slot: skip.
        f.stake_more(ledger.borrow_mut(), 6 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger.borrow()), 14 * MIST_PER_SUI);
        assert_eq!(ledger.borrow().liquid_sui(), 6 * MIST_PER_SUI);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun activate_pending_stops_at_the_first_unarrived_receipt() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.stake_more(ledger, 3 * MIST_PER_SUI);

        f.activate_at_par(ledger);

        // Only the arrived first receipt converts; the receipt activating
        // next epoch stays pending.
        assert_eq!(ledger.active_pool_tokens(&f.pool()), 2 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger), 3 * MIST_PER_SUI);
    });

    destroy(ledger);
    fixture.end();
}

/// Stake earns from its activation epoch on, at live pools only. A receipt still waiting and
/// anything at a departed pool earn nothing.
#[test]
fun only_activated_stake_at_live_pools_counts_as_earning() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
        let rates = f.current_rates();
        assert_eq!(ledger.borrow().earning_sui(&rates, f.ctx!().epoch()), 0);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.stake_more(ledger, 3 * MIST_PER_SUI);

        let rates = f.current_rates();
        assert_eq!(ledger.earning_sui(&rates, f.ctx!().epoch()), 2 * MIST_PER_SUI);

        f.activate_at_par(ledger);
        assert_eq!(ledger.earning_sui(&rates, f.ctx!().epoch()), 2 * MIST_PER_SUI);

        let epoch = f.ctx!().epoch();
        assert_eq!(ledger.earning_sui(&rates, epoch + 1), 0);

        // The rate stays current, so only the departure can stop the stake from counting.
        let mut departed = rates;
        (&mut departed[&f.pool()]).record_refresh(epoch, true);
        assert_eq!(ledger.earning_sui(&departed, epoch), 0);
    });

    destroy(ledger);
    fixture.end();
}

/// Two receipts sit at the pool: one activates this epoch, the other next epoch. Neither has
/// completed its activation epoch, so the protective unwind leaves both earning.
#[test]
fun protective_unwind_keeps_receipts_still_in_their_activation_epoch() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.stake_more(ledger, 3 * MIST_PER_SUI);

        let rates = f.current_rates();
        ledger.unwind_current(f.system!(), &rates, f.ctx!());

        assert_eq!(f.pending(ledger), 5 * MIST_PER_SUI);
        assert_eq!(ledger.liquid_sui(), 0);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();

        // The first receipt has now completed an epoch. The second only reached activation.
        let rates = f.current_rates();
        ledger.unwind_current(f.system!(), &rates, f.ctx!());

        assert_eq!(f.pending(ledger), 3 * MIST_PER_SUI);
        assert!(ledger.liquid_sui() >= 2 * MIST_PER_SUI);
        assert_eq!(ledger.assets(), 3 * MIST_PER_SUI + ledger.liquid_sui());
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun protective_unwind_redeems_active_stake_beside_a_kept_receipt() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);
        f.stake_more(ledger, 3 * MIST_PER_SUI);

        let rates = f.current_rates();
        ledger.unwind_current(f.system!(), &rates, f.ctx!());

        let kept = constants::min_active_stake_mist!();
        assert_eq!(f.pending(ledger), 3 * MIST_PER_SUI);
        assert_eq!(ledger.active_pool_tokens(&f.pool()), kept);
        assert_eq!(ledger.liquid_sui(), 2 * MIST_PER_SUI - kept);

        // The next refresh finds only the remainder and leaves it alone.
        ledger.unwind_current(f.system!(), &rates, f.ctx!());
        assert_eq!(ledger.active_pool_tokens(&f.pool()), kept);
    });

    destroy(ledger);
    fixture.end();
}

/// A cached 30 MIST crosses the write-off limit after rewards. Recover the native payout.
#[test]
fun retirement_never_writes_off_stale_dust() {
    let mut fixture = start();
    let mut ledger = option::none();
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI)));
    fixture.advance_epoch();
    let cached;
    fixture.next_tx!(USER, |f| {
        let pool = f.pool();
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);
        cached = f.current_rates()[&pool];
        let mut rest = custody::new();
        rest.add_position(pool);
        let tokens = ledger.active_pool_tokens(&pool);
        ledger.transfer_active_tokens(&mut rest, &pool, tokens - 30, cached, f.ctx!());
        assert_eq!(ledger.assets(), 30);
        destroy(rest);
    });
    fixture.advance_epoch_with_rewards(130);
    fixture.next_tx!(USER, |f| {
        let pool = f.pool();
        let ledger = ledger.borrow_mut();
        let epoch = f.ctx!().epoch();
        let rate = &f.system!().pool_exchange_rates(&pool)[epoch];
        assert!(30u64.mul_div(rate.sui_amount(), rate.pool_token_amount()) > 30);
        ledger.retire_position(f.system!(), &pool, &cached, f.ctx!());
        assert!(ledger.liquid_sui() > 30);
    });
    destroy(ledger);
    fixture.end();
}

/// A pending-only withdrawal leaves the active stake untouched, even at the native event layer.
#[test]
fun pending_only_withdrawal_skips_native_active_redemption() {
    let mut fixture = start();
    let mut ledger = option::none();
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI)));
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let pool = f.pool();
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);
        let tokens = ledger.active_pool_tokens(&pool);
        assert!(tokens > 0);
        let rate = f.current_rates()[&pool];
        ledger.withdraw_departed(f.system!(), &pool, 0, rate, f.ctx!());
        assert_eq!(ledger.active_pool_tokens(&pool), tokens);
        assert!(event::events_by_type<RedeemingFungibleStakedSuiEvent>().is_empty());
    });
    destroy(ledger);
    fixture.end();
}

/// Retirement destroys the position, so it realizes every receipt whatever its activation epoch.
#[test]
fun retirement_realizes_every_pending_receipt() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.stake_more(ledger, 3 * MIST_PER_SUI);

        let pool_id = f.pool();
        let rate = f.current_rates()[&pool_id];
        ledger.retire_position(f.system!(), &pool_id, &rate, f.ctx!());

        assert!(ledger.liquid_sui() >= 5 * MIST_PER_SUI);
        assert_eq!(ledger.assets(), ledger.liquid_sui());
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun withdrawing_more_than_principal_is_funded_by_an_activated_receipts_rewards() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_with_rewards(130);
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();

        // One MIST above principal forces the whole-receipt native
        // withdrawal, whose realized rewards over-deliver: the saturating
        // remainder stops at zero, the caller gets the exact amount, and the
        // excess stays liquid.
        let rates = f.rates_at(1, 1);
        let sui_out = ledger.withdraw_exact(f.system!(), 2 * MIST_PER_SUI + 1, &rates, f.ctx!());

        assert_eq!(sui_out.value(), 2 * MIST_PER_SUI + 1);
        assert_eq!(f.pending(ledger), 0);
        assert!(ledger.liquid_sui() > 0);
        destroy(sui_out);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun activating_at_a_rewarded_rate_books_the_conversion_floor_immediately() {
    let mut fixture = start();
    let mut ledger = option::none();
    let principal = 2 * MIST_PER_SUI + 1;
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(principal)));
    fixture.advance_epoch_with_rewards(130);
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        let pool_id = f.pool();
        let epoch = f.ctx!().epoch();
        let entry = &f.system!().pool_exchange_rates(&pool_id)[epoch];
        let (sui, tokens) = (entry.sui_amount(), entry.pool_token_amount());
        assert!(sui > tokens);
        let rate = custody::new_rate(epoch, sui, tokens);
        let mut reserve = balance::zero();
        let supply = principal - sui.div_ceil(tokens);
        ledger.activate_pending(f.system!(), &pool_id, rate, supply, &mut reserve, f.ctx!());
        reserve.destroy_zero();

        let held = ledger.active_pool_tokens(&pool_id);
        assert_eq!(held, principal.mul_div(tokens, sui));
        assert_eq!(ledger.assets(), held.mul_div(sui, tokens));
        assert!(ledger.assets() < principal);
        assert!(principal - ledger.assets() <= sui.div_ceil(tokens));
    });

    destroy(ledger);
    fixture.end();
}

/// One pool token is worth one MIST more than a conversion may lose. The ample budget changes
/// nothing: the receipt waits through its activation epoch, then returns its whole principal.
#[test]
fun a_receipt_never_converts_when_one_token_is_worth_too_much() {
    let mut fixture = start();
    let mut ledger = option::none();
    let limit = constants::max_conversion_loss_mist!();
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(MIST_PER_SUI)));
    fixture.advance_epoch();
    2u64.do!(|epochs_waited| {
        fixture.next_tx!(USER, |f| {
            let ledger = ledger.borrow_mut();
            let pool_id = f.pool();
            let rate = custody::new_rate(f.ctx!().epoch(), limit + 1, 1);
            let mut reserve = coin::mint_for_testing<SUI>(MIST_PER_SUI, f.ctx!()).into_balance();
            ledger.activate_pending(f.system!(), &pool_id, rate, 0, &mut reserve, f.ctx!());
            assert_eq!(f.pending(ledger), MIST_PER_SUI * (1 - epochs_waited));
            assert_eq!(ledger.active_pool_tokens(&pool_id), 0);
            assert_eq!(ledger.assets(), MIST_PER_SUI);
            assert_eq!(ledger.liquid_sui(), MIST_PER_SUI * epochs_waited);
            destroy(reserve);
        });
        fixture.advance_epoch();
    });

    destroy(ledger);
    fixture.end();
}

/// The receipt converts at par, its activation rate, but one token is now worth a tenth less. The
/// loss passes the budget, so the draw takes the whole reserve and does not abort.
#[test]
fun a_fallen_rate_draws_no_more_than_the_reserve() {
    let mut fixture = start();
    let mut ledger = option::none();
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(MIST_PER_SUI)));
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        let pool_id = f.pool();
        let rate = custody::new_rate(f.ctx!().epoch(), 9, 10);
        let mut reserve = coin::mint_for_testing<SUI>(1, f.ctx!()).into_balance();
        ledger.activate_pending(f.system!(), &pool_id, rate, MIST_PER_SUI, &mut reserve, f.ctx!());
        reserve.destroy_zero();
        assert_eq!(ledger.assets(), 9 * MIST_PER_SUI / 10 + 1);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun stake_goes_only_to_pools_that_limit_the_conversion_loss() {
    let mut fixture = start();
    let limit = constants::max_conversion_loss_mist!();
    fixture.next_tx!(USER, |f| {
        let mut ledger = new_funded_ledger(2 * MIST_PER_SUI, f.ctx!());
        let pool_id = f.pool();
        let epoch = f.ctx!().epoch();
        ledger.add_position(pool_id);

        let above = custody::new_rate(epoch, limit + 1, 1);
        let mut rates = vec_map::empty();
        rates.insert(pool_id, above);
        ledger.stake_idle(f.system!(), &rates, 0, f.ctx!());
        let picked = ledger.stake_pick(f.system!(), &pool_id, above, MIST_PER_SUI, 0, f.ctx!());
        assert_eq!(picked, 0);
        assert_eq!(ledger.liquid_sui(), 2 * MIST_PER_SUI);

        let at = custody::new_rate(epoch, limit, 1);
        let picked = ledger.stake_pick(f.system!(), &pool_id, at, MIST_PER_SUI, 0, f.ctx!());
        assert_eq!(picked, MIST_PER_SUI);
        destroy(ledger);
    });
    fixture.end();
}

/// A native redemption can leave backing below supply. An otherwise
/// affordable conversion must wait instead of drawing down the reserve.
#[test]
fun blast_conversion_cannot_charge_the_reserve_for_a_prior_deficit() {
    let mut fixture = start();
    let mut ledger = option::none();
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(MIST_PER_SUI)));
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        let pool_id = f.pool();
        let rate = custody::new_rate(f.ctx!().epoch(), 1, 1);
        let mut reserve = coin::mint_for_testing<SUI>(2, f.ctx!()).into_balance();
        let supply = MIST_PER_SUI + 1;
        ledger.activate_pending(f.system!(), &pool_id, rate, supply, &mut reserve, f.ctx!());
        assert_eq!(f.pending(ledger), MIST_PER_SUI);
        assert_eq!(reserve.value(), 2);

        ledger.deposit(coin::mint_for_testing<SUI>(1, f.ctx!()).into_balance());
        ledger.activate_pending(f.system!(), &pool_id, rate, supply, &mut reserve, f.ctx!());
        assert_eq!(f.pending(ledger), 0);
        assert_eq!(ledger.assets(), supply);
        assert_eq!(reserve.value(), 2);
        destroy(reserve);
    });
    destroy(ledger);
    fixture.end();
}

/// A three-MIST budget permits the first conversion. Its one-MIST loss
/// leaves too little for the next receipt, even in the same refresh.
#[test]
fun blast_rechecks_the_budget_and_recovers_deferred_stake_after_a_full_epoch() {
    let mut runner = test_runner::new()
        .validators(vector[
            validator_builder::new().initial_stake(100),
            validator_builder::new().initial_stake(100),
        ])
        .build();
    runner.advance_epoch(option::none()).destroy_for_testing();
    let mut fixture = CustodyFixture { runner, system_state: option::none(), pool_id: option::none() };
    let mut ledger = option::none();
    let principal = MIST_PER_SUI + 1;
    let supply = 2 * principal;
    fixture.next_tx!(USER, |f| ledger.fill(f.new_staked_ledger(principal)));
    fixture.advance_epoch_with_rewards(200);
    fixture.next_tx!(USER, |f| f.stake_more(ledger.borrow_mut(), principal));
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        let pool_id = f.pool();
        let epoch = f.ctx!().epoch();
        let entry = &f.system!().pool_exchange_rates(&pool_id)[epoch];
        assert_eq!(entry.sui_amount().div_ceil(entry.pool_token_amount()), 3);
        let rate = custody::new_rate(epoch, entry.sui_amount(), entry.pool_token_amount());
        let mut reserve = coin::mint_for_testing<SUI>(3, f.ctx!()).into_balance();
        ledger.activate_pending(f.system!(), &pool_id, rate, supply, &mut reserve, f.ctx!());
        assert_eq!(reserve.value(), 2);
        assert_eq!(f.pending(ledger), principal);
        assert_eq!(ledger.assets(), supply);
        assert_eq!(ledger.active_pool_tokens(&pool_id), 500_000_000);
        destroy(reserve);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        let pool_id = f.pool();
        let epoch = f.ctx!().epoch();
        let entry = &f.system!().pool_exchange_rates(&pool_id)[epoch];
        let rate = custody::new_rate(epoch, entry.sui_amount(), entry.pool_token_amount());
        let mut reserve = balance::zero();
        ledger.activate_pending(f.system!(), &pool_id, rate, supply, &mut reserve, f.ctx!());
        assert_eq!(f.pending(ledger), 0);
        assert_eq!(ledger.active_pool_tokens(&pool_id), 500_000_000);
        assert!(ledger.liquid_sui() >= principal + 1);
        assert!(ledger.assets() >= supply);
        reserve.destroy_zero();
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun activate_pending_converts_every_arrived_receipt() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.stake_more(ledger.borrow_mut(), 3 * MIST_PER_SUI);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);

        assert_eq!(f.pending(ledger), 0);
        assert_eq!(ledger.active_pool_tokens(&f.pool()), 5 * MIST_PER_SUI);
        assert_eq!(ledger.assets(), 5 * MIST_PER_SUI);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun withdraw_exact_spans_both_pending_receipts_and_active_stake() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.activate_at_par(ledger);
        f.stake_more(ledger, 3 * MIST_PER_SUI);
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        f.stake_more(ledger, 4 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger), 7 * MIST_PER_SUI);
        assert_eq!(ledger.active_pool_tokens(&f.pool()), 2 * MIST_PER_SUI);

        let rates = f.rates_at(1, 1);
        let sui_out = ledger.withdraw_exact(f.system!(), 8 * MIST_PER_SUI, &rates, f.ctx!());

        // Both pending receipts drain whole and the active position funds the
        // final SUI, so one exact withdrawal serves from every custody tier.
        assert_eq!(sui_out.value(), 8 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger), 0);
        assert!(ledger.active_pool_tokens(&f.pool()) < 2 * MIST_PER_SUI);
        destroy(sui_out);
    });

    destroy(ledger);
    fixture.end();
}

#[test]
fun withdraw_exact_drains_the_newest_receipt_first() {
    let mut fixture = start();
    let mut ledger = option::none();

    fixture.next_tx!(USER, |f| {
        ledger.fill(f.new_staked_ledger(2 * MIST_PER_SUI));
    });
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.stake_more(ledger.borrow_mut(), 3 * MIST_PER_SUI);
    });
    fixture.next_tx!(USER, |f| {
        let ledger = ledger.borrow_mut();
        let oldest_epoch = ledger.oldest_pending_activation_epoch(&f.pool());

        let rates = f.rates_at(1, 1);
        let sui_out = ledger.withdraw_exact(f.system!(), 4 * MIST_PER_SUI, &rates, f.ctx!());

        // The newest three-SUI receipt is consumed whole and the oldest only
        // splits for the remainder, so the oldest receipt stays delegated.
        assert_eq!(sui_out.value(), 4 * MIST_PER_SUI);
        assert_eq!(f.pending(ledger), MIST_PER_SUI);
        assert_eq!(ledger.oldest_pending_activation_epoch(&f.pool()), oldest_epoch);
        destroy(sui_out);
    });

    destroy(ledger);
    fixture.end();
}

/// A pool whose validator address now runs a different pool cannot receive delegation.
#[test]
#[expected_failure(abort_code = errors::EWrongDelegationPool, location = blast_sui::custody)]
fun delegation_rejects_a_pool_whose_address_now_runs_a_different_pool() {
    let mut fixture = start();
    let validator = fixture.runner.genesis_validator_addresses()[1];
    let pool_id;
    fixture.next_tx!(USER, |f| pool_id = f.pool());

    fixture.runner.set_sender(validator);
    fixture.runner.remove_validator();
    fixture.advance_epoch();
    let replacement = validator_builder::preset(2)
        .sui_address(validator)
        .build(fixture.runner.ctx());
    fixture.runner.add_validator_candidate(replacement);
    fixture.runner.set_sender(USER).stake_with(validator, 100);
    fixture.runner.set_sender(validator).add_validator();
    fixture.advance_epoch();

    fixture.next_tx!(USER, |f| {
        let mut ledger = new_funded_ledger(2 * MIST_PER_SUI, f.ctx!());
        ledger.add_position(pool_id);
        let rate = custody::new_rate(f.ctx!().epoch(), 1, 1);
        ledger.stake_pick(f.system!(), &pool_id, rate, 2 * MIST_PER_SUI, 0, f.ctx!());
        destroy(ledger);
    });

    fixture.end();
}

/// Proves that the fixture's pool cannot pay a full redemption.
#[test]
#[expected_failure(abort_code = sui::balance::ENotEnough, location = sui::balance)]
fun a_full_redemption_of_the_short_pool_aborts() {
    let (mut fixture, mut ledger) = start_with_short_pool();
    fixture.next_tx!(USER, |f| {
        let (pool, rate) = (f.pool(), f.native_rates()[&f.pool()]);
        ledger.withdraw_departed(f.system!(), &pool, std::u64::max_value!(), rate, f.ctx!());
    });
    destroy(ledger);
    fixture.end();
}

/// The exit is worth more than the larger position, whose pool cannot pay its last rewards. It
/// leaves a remainder there and takes the rest from the other one, whether or not both departed.
#[test]
fun an_exit_passes_over_the_last_rewards_of_a_live_pool() {
    assert_exit_passes_over_last_rewards(false);
}

#[test]
fun an_exit_passes_over_the_last_rewards_of_a_departed_pool() {
    assert_exit_passes_over_last_rewards(true);
}

/// The unwind runs inside every refresh, so a pool that cannot pay its last rewards must not stop it.
#[test]
fun a_protective_unwind_passes_over_the_last_rewards_of_a_pool() {
    let (mut fixture, mut ledger) = start_with_short_pool();
    fixture.next_tx!(USER, |f| {
        let rates = f.native_rates();
        ledger.unwind_current(f.system!(), &rates, f.ctx!());
        rates.keys().do!(|pool_id| {
            let (_, _, left) = ledger.position_custody(&pool_id).position_custody_fields();
            assert!(left > 0 && left <= constants::min_active_stake_mist!());
        });
    });
    destroy(ledger);
    fixture.end();
}

// === Test Helpers ===

fun assert_exit_passes_over_last_rewards(departed: bool) {
    let (mut fixture, mut ledger) = start_with_short_pool();
    fixture.next_tx!(USER, |f| {
        let epoch = f.ctx!().epoch();
        let mut rates = f.native_rates();
        rates.keys().do!(|pool_id| (&mut rates[&pool_id]).record_refresh(epoch, departed));
        let (_, _, short_sui) = ledger.position_custody(&f.pool()).position_custody_fields();
        let amount = ledger.liquid_sui() + short_sui;
        let sui_out = ledger.withdraw_exact(f.system!(), amount, &rates, f.ctx!());
        assert_eq!(sui_out.value(), amount);
        let (_, _, left) = ledger.position_custody(&f.pool()).position_custody_fields();
        assert!(left > 0 && left <= constants::min_active_stake_mist!());
        destroy(sui_out);
    });
    destroy(ledger);
    fixture.end();
}

/// Runs `$fn` as one transaction with the shared system state borrowed.
macro fun custody_next_tx(
    $fixture: &mut CustodyFixture,
    $sender: address,
    $fn: |&mut CustodyFixture|,
) {
    let fixture = $fixture;

    fixture.runner.set_sender($sender);
    fixture.system_state.fill(fixture.runner.scenario_mut().take_shared<SuiSystemState>());
    $fn(fixture);
    test_scenario::return_shared(fixture.system_state.extract());
}

macro fun custody_ctx($fixture: &mut CustodyFixture): &mut TxContext {
    let fixture = $fixture;

    fixture.runner.ctx()
}

macro fun custody_system($fixture: &mut CustodyFixture): &mut SuiSystemState {
    let fixture = $fixture;

    fixture.system_state.borrow_mut()
}

fun start(): CustodyFixture {
    let mut runner = test_runner::new().validators_count(2).build();
    runner.advance_epoch(option::none()).destroy_for_testing();

    CustodyFixture { runner, system_state: option::none(), pool_id: option::none() }
}

fun custody_end(self: CustodyFixture) {
    let CustodyFixture { runner, system_state, pool_id: _ } = self;

    system_state.destroy_none();
    runner.finish();
}

/// A ledger with active stake at the first two pools and liquid SUI. Every other staker left the
/// fixture's pool, the larger position, which holds less than the last rewards claim of that stake.
fun start_with_short_pool(): (CustodyFixture, Custody) {
    let builders = vector::tabulate!(4, |_| validator_builder::new().initial_stake(100));
    let mut runner = test_runner::new().validators(builders).build();
    runner.advance_epoch(option::none()).destroy_for_testing();
    let mut fixture = CustodyFixture { runner, system_state: option::none(), pool_id: option::none() };
    let mut ledger = custody::new();
    fixture.next_tx!(USER, |f| f.native_rates().keys().do!(|pool_id| ledger.add_position(pool_id)));
    fixture.next_tx!(USER, |f| f.stake_in_order(&mut ledger, vector[3 * MIST_PER_SUI, 3_333_333_337]));
    fixture.advance_epoch_with_rewards(1_001);
    fixture.next_tx!(USER, |f| {
        let rates = f.native_rates();
        rates.keys().do!(|pool_id| {
            let mut reserve = balance::zero();
            let rate = rates[&pool_id];
            ledger.activate_pending(f.system!(), &pool_id, rate, 0, &mut reserve, f.ctx!());
            reserve.destroy_zero();
        });
        f.stake_in_order(&mut ledger, vector[0, 3_333_333_337]);
    });
    fixture.advance_epoch_with_rewards(1_001);

    let validator = fixture.runner.genesis_validator_addresses()[1];
    fixture.runner.set_sender(validator).unstake(0);
    while (fixture.runner.scenario_mut().has_most_recent_for_sender<StakedSui>()) {
        fixture.runner.unstake(0);
    };
    fixture.next_tx!(USER, |f| {
        let rates = f.native_rates();
        rates.keys().do!(|pool_id| ledger.revalue(&pool_id, rates[&pool_id]));
        let pool = f.pool();
        ledger.realize_every_pending(f.system!(), &pool, f.ctx!());
    });

    (fixture, ledger)
}

/// Deposits and stakes one amount for each of the first two pools.
fun stake_in_order(self: &mut CustodyFixture, ledger: &mut Custody, amounts: vector<u64>) {
    let rates = self.native_rates();
    rates.keys().zip_do!(amounts, |pool_id, amount| {
        ledger.deposit(coin::mint_for_testing<SUI>(amount, self.ctx!()).into_balance());
        ledger.stake_pick(self.system!(), &pool_id, rates[&pool_id], amount, 0, self.ctx!());
    });
}

/// The current native rates of the first two pools.
fun native_rates(self: &mut CustodyFixture): VecMap<ID, PoolRate> {
    let epoch = self.ctx!().epoch();
    let first = self.runner.genesis_validator_addresses()[0];
    let mut rates = vec_map::empty();
    vector[self.system!().validator_staking_pool_id(first), self.pool()].do!(|pool_id| {
        let entry = &self.system!().pool_exchange_rates(&pool_id)[epoch];
        let rate = custody::new_rate(epoch, entry.sui_amount(), entry.pool_token_amount());
        rates.insert(pool_id, rate);
    });

    rates
}

fun new_funded_ledger(amount: u64, ctx: &mut TxContext): Custody {
    let mut ledger = custody::new();
    ledger.deposit(coin::mint_for_testing<SUI>(amount, ctx).into_balance());

    ledger
}

/// The second genesis validator's pool, read once.
fun pool(self: &mut CustodyFixture): ID {
    if (self.pool_id.is_none()) {
        let validator = self.runner.genesis_validator_addresses()[1];
        let pool_id = self.system!().validator_staking_pool_id(validator);
        self.pool_id.fill(pool_id);
    };

    *self.pool_id.borrow()
}

/// A rate map holding the fixture's pool at a one-to-one rate for this epoch.
fun current_rates(self: &mut CustodyFixture): VecMap<ID, PoolRate> {
    let epoch = self.ctx!().epoch();
    let mut rates = vec_map::empty();
    rates.insert(self.pool(), custody::new_rate(epoch, 1, 1));

    rates
}

/// A ledger with `amount` delegated to the second genesis validator's pool.
fun new_staked_ledger(self: &mut CustodyFixture, amount: u64): Custody {
    let mut ledger = new_funded_ledger(amount, self.ctx!());
    ledger.add_position(self.pool());
    let rates = self.current_rates();
    ledger.stake_idle(self.system!(), &rates, 0, self.ctx!());
    assert_eq!(self.pending(&ledger), amount);

    ledger
}

fun activate_at_par(self: &mut CustodyFixture, ledger: &mut Custody) {
    let pool_id = self.pool();
    let mut reserve = balance::zero();
    ledger.activate_pending(
        self.system!(),
        &pool_id,
        custody::new_rate(0, 1, 1),
        0,
        &mut reserve,
        self.ctx!(),
    );
    reserve.destroy_zero();
}

/// Deposits `amount` and delegates the ledger's idle SUI to the fixed pool.
fun stake_more(self: &mut CustodyFixture, ledger: &mut Custody, amount: u64) {
    ledger.deposit(coin::mint_for_testing<SUI>(amount, self.ctx!()).into_balance());
    let rates = self.current_rates();
    ledger.stake_idle(self.system!(), &rates, 0, self.ctx!());
}

/// The fixed pool's pending principal in `ledger`.
fun pending(self: &mut CustodyFixture, ledger: &Custody): u64 {
    let (pending_sui, _, _) = ledger.position_custody(&self.pool()).position_custody_fields();

    pending_sui
}

/// A rate map holding the fixture's pool at the given rate.
fun rates_at(self: &mut CustodyFixture, rate_sui: u64, rate_pool_tokens: u64): VecMap<ID, PoolRate> {
    let mut rates = vec_map::empty();
    rates.insert(self.pool(), custody::new_rate(0, rate_sui, rate_pool_tokens));

    rates
}

fun advance_epoch(self: &mut CustodyFixture) {
    self.runner.advance_epoch(option::none()).destroy_for_testing();
}

fun advance_epoch_with_rewards(self: &mut CustodyFixture, computation_charge: u64) {
    let options = self.runner.advance_epoch_opts().computation_charge(computation_charge);
    self.runner.advance_epoch(option::some(options)).destroy_for_testing();
}

// === Imports ===

use blast_sui::{constants, custody::{Self, Custody, PoolRate}, errors};

use std::unit_test::{assert_eq, destroy};

use sui::{balance, coin, event, test_scenario, sui::SUI, vec_map::{Self, VecMap}};

use sui_system::{staking_pool::StakedSui, sui_system::SuiSystemState, test_runner::{Self, TestRunner}, validator::RedeemingFungibleStakedSuiEvent, validator_builder};

use fun custody_ctx as CustodyFixture.ctx;

use fun custody_end as CustodyFixture.end;

use fun custody_next_tx as CustodyFixture.next_tx;

use fun custody_system as CustodyFixture.system;
