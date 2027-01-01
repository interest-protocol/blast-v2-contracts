// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::validators_tests;

// === Constants ===

const OWNER: address = @0xAD;

const USER: address = @0xA11CE;

const MIST_PER_SUI: u64 = 1_000_000_000;

/// OWNER's blast bootstrap, staked to the first listed pool.
const BOOTSTRAP: u64 = 10 * MIST_PER_SUI;

/// The 48-hour delay the runbook sets before deposits are released.
const DELAY_MS: u64 = 172_800_000;

// === Test-Only Types ===

/// A live vault over several genesis validators. `next_tx!` borrows the shared vault and
/// system state for exactly one transaction.
public struct Fixture {
    runner: TestRunner,
    version: PackageVersion<BLAST_SUI_PACKAGE>,
    vault: Option<Vault>,
    system_state: Option<SuiSystemState>,
}

// === Tests ===

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun permissionless_retirement_cannot_remove_a_current_validator() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    fixture.retire_departed(pool);
    fixture.end();
}


// List

#[test]
fun a_new_vault_lists_only_its_bootstrap_pool() {
    let mut fixture = start(2, 1);

    assert_eq!(fixture.pools().length(), 1);

    fixture.end();
}

#[test]
fun the_list_fills_to_the_cap() {
    let max = constants::max_validators!();
    let mut fixture = start(max, max);

    assert_eq!(fixture.pools().length(), max);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EMaxValidatorsReached, location = blast_sui::vault)]
fun the_first_validator_over_the_cap_is_rejected() {
    let max = constants::max_validators!();
    let mut fixture = start(max + 1, max);
    let extra = fixture.pool_of(max);

    fixture.schedule(extra);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EMaxValidatorsReached, location = blast_sui::vault)]
fun pending_admissions_count_against_the_cap() {
    let max = constants::max_validators!();
    let mut fixture = start(max + 1, max - 1);
    let pending = fixture.pool_of(max - 1);
    let extra = fixture.pool_of(max);

    fixture.schedule(pending);
    fixture.schedule(extra);

    fixture.end();
}

#[test]
fun rescheduling_a_pending_admission_at_the_cap_takes_no_new_slot() {
    let max = constants::max_validators!();
    let mut fixture = start(max, max - 1);
    let pending = fixture.pool_of(max - 1);

    fixture.schedule(pending);
    fixture.schedule(pending);
    fixture.apply(pending);
    assert_eq!(fixture.pools().length(), max);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EUnchanged, location = blast_admin::delayed_set)]
fun a_listed_validator_cannot_be_scheduled_again() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    fixture.schedule(pools[1]);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EUnchanged, location = blast_admin::delayed_set)]
fun a_listed_validator_at_the_cap_reports_unchanged_before_the_cap() {
    let max = constants::max_validators!();
    let mut fixture = start(max, max);
    let pools = fixture.pools();

    fixture.schedule(pools[0]);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
fun applying_an_unknown_pool_reports_no_pending_before_any_native_read() {
    let mut fixture = start(1, 1);

    fixture.apply(object::id_from_address(@0xDEAD));

    fixture.end();
}

#[test]
fun an_admission_records_the_new_pool_in_a_final_snapshot() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.admit(pool);
    let custody = events::collect_one<events::VaultSynced>(0).vault_synced_custody();
    assert_position(&custody.fun_position(pool), 0, 0, 0);
    assert_eq!(custody, fixture.snapshot());

    fixture.end();
}

#[test]
fun a_removed_validator_can_be_admitted_again_with_empty_positions() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    fixture.mint(pools[1], 2 * MIST_PER_SUI);

    fixture.remove(pools[1]);
    assert_eq!(fixture.pools(), vector[pools[0]]);

    fixture.admit(pools[1]);
    assert_eq!(fixture.pools(), pools);
    let custody = fixture.snapshot();
    assert_position(&custody.fun_position(pools[1]), 0, 0, 0);
    assert_position(&custody.blast_position(pools[1]), 0, 0, 0);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotActive, location = blast_sui::vault)]
fun a_pending_admission_whose_validator_departs_cannot_apply() {
    let mut fixture = start(3, 1);
    let departing = fixture.pool_of(2);

    fixture.schedule(departing);
    fixture.depart(2);
    fixture.advance_epoch();
    fixture.apply(departing);

    fixture.end();
}

#[test]
fun a_pending_admission_whose_validator_departed_can_be_removed() {
    let mut fixture = start(3, 1);
    let departing = fixture.pool_of(2);

    fixture.schedule(departing);
    fixture.depart(2);
    fixture.advance_epoch();
    fixture.remove(departing);
    fixture.next_tx!(USER, |f| {
        assert_eq!(f.vault!().validators_for_testing().pending_count(), 0);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun admission_during_safe_mode_is_rejected_for_lack_of_a_current_rate() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.schedule(pool);
    fixture.advance_epoch_safe_mode();
    fixture.apply(pool);

    fixture.end();
}

// Delays

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed_set)]
fun an_admission_cannot_apply_before_its_delay() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.set_validator_delay(DELAY_MS);
    fixture.schedule(pool);
    fixture.apply_at(pool, DELAY_MS - 1);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed_set)]
fun an_early_admission_reports_not_ready_before_its_validator_departure() {
    let mut fixture = start(3, 1);
    let departing = fixture.pool_of(2);

    fixture.set_validator_delay(DELAY_MS);
    fixture.schedule(departing);
    fixture.depart(2);
    fixture.advance_epoch();
    fixture.apply_at(departing, DELAY_MS - 1);

    fixture.end();
}

#[test]
fun anyone_can_apply_an_admission_once_its_delay_elapses() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.set_validator_delay(DELAY_MS);
    fixture.schedule(pool);
    fixture.apply_at(pool, DELAY_MS);
    assert_eq!(fixture.pools().length(), 2);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
fun a_cancelled_admission_cannot_apply() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.schedule(pool);
    fixture.next_tx!(OWNER, |f| {
        f.vault!().cancel_validator(&f.version, &cancel_admin(), pool);
    });
    fixture.apply(pool);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed_set)]
fun a_cancelled_validator_delay_cannot_apply() {
    let mut fixture = start(1, 1);

    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_validator_delay(&f.version, &validator_admin(), DELAY_MS, &clock);
        f.vault!().cancel_validator_delay(&f.version, &cancel_admin());
        f.vault!().apply_validator_delay(&f.version, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EUnchanged, location = blast_admin::delayed_set)]
fun an_unchanged_validator_delay_is_rejected() {
    let mut fixture = start(1, 1);

    fixture.set_validator_delay(DELAY_MS);
    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_validator_delay(&f.version, &validator_admin(), DELAY_MS, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed)]
fun a_validator_delay_change_waits_the_applied_delay() {
    let mut fixture = start(1, 1);

    fixture.set_validator_delay(DELAY_MS);
    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_validator_delay(&f.version, &validator_admin(), 2 * DELAY_MS, &clock);
        f.vault!().apply_validator_delay(&f.version, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EUnguardedDelay, location = blast_sui::vault)]
fun unpause_refuses_while_the_validator_delay_is_zero() {
    let mut fixture = start(1, 1);

    fixture.unpause();

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EUnguardedDelay, location = blast_sui::vault)]
fun unpause_refuses_while_an_admission_is_pending() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.schedule(pool);
    fixture.set_validator_delay(DELAY_MS);
    fixture.unpause();

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EDelayBelowMinimum, location = blast_sui::vault)]
fun a_raised_validator_delay_cannot_return_to_zero() {
    let mut fixture = start(1, 1);

    fixture.set_validator_delay(DELAY_MS);
    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_validator_delay(&f.version, &validator_admin(), 0, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EDelayBelowMinimum, location = blast_sui::vault)]
fun setup_cannot_raise_the_validator_delay_to_less_than_the_minimum() {
    let mut fixture = start(1, 1);

    fixture.set_validator_delay(DELAY_MS - 1);

    fixture.end();
}

#[test]
fun unpause_succeeds_once_the_validator_delay_is_guarded_and_nothing_is_pending() {
    let mut fixture = start(1, 1);

    fixture.set_validator_delay(DELAY_MS);
    fixture.unpause();

    fixture.end();
}

// Removal

#[test]
fun removal_leaves_proceeds_liquid_until_sync_splits_them_across_the_rest() {
    let mut fixture = start(4, 4);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();

    let custody = fixture.remove(pools[0]);
    let unwound = events::collect_one<events::PoolUnwound>(0);
    let (unwound_pool, after_removal) = unwound.pool_unwound_fields();
    assert_eq!(unwound_pool, pools[0]);
    assert_eq!(after_removal, custody);
    let (_, liquid) = custody.vault_custody_liquid();
    let proceeds = BOOTSTRAP - constants::native_redemption_rounding_margin!();
    assert_eq!(liquid, proceeds);

    let custody = fixture.sync();
    let share = proceeds / 3;
    assert_position(&custody.blast_position(pools[1]), share, 0, 0);
    assert_position(&custody.blast_position(pools[2]), share, 0, 0);
    assert_position(&custody.blast_position(pools[3]), proceeds - 2 * share, 0, 0);
    let (_, blast_liquid) = custody.vault_custody_liquid();
    assert_eq!(blast_liquid, 0);

    fixture.end();
}

#[test]
fun removal_of_a_pending_admission_touches_no_position() {
    let mut fixture = start(2, 1);
    let pending = fixture.pool_of(1);

    fixture.schedule(pending);
    let before = fixture.snapshot();
    fixture.advance_epoch();
    let custody = fixture.remove(pending);
    assert_eq!(custody, before);
    assert_eq!(events::collect<events::PoolUnwound>().length(), 0);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun removal_of_an_unlisted_pool_is_rejected() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);

    fixture.remove(unlisted);

    fixture.end();
}

#[test]
fun removal_of_a_departed_member_leaves_other_positions_untouched() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    fixture.mint(pools[1], 3 * MIST_PER_SUI);
    let before = fixture.snapshot();

    fixture.depart(1);
    fixture.advance_epoch();
    let after = fixture.remove(pools[1]);
    assert_eq!(fixture.pools(), vector[pools[0], pools[2]]);
    assert_eq!(after.snapshot_of(pools[0]), before.snapshot_of(pools[0]));
    assert_eq!(after.snapshot_of(pools[2]), before.snapshot_of(pools[2]));
    let (liquid, _) = after.vault_custody_liquid();
    assert_eq!(liquid, constants::fun_rounding_reserve_mist!() + 3 * MIST_PER_SUI);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun removal_during_safe_mode_is_rejected_while_rewards_are_deferred() {
    let mut fixture = start(2, 2);
    let pool = fixture.pools()[0];
    fixture.advance_epoch_safe_mode();
    fixture.remove(pool);
    fixture.end();
}

/// A sync completes the rate search without giving the pool a rate for this epoch.
#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_sync_during_safe_mode_does_not_reopen_removal() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    fixture.advance_epoch();
    let (_, active, _) = fixture.sync().blast_position(pool).position_custody_fields();
    assert!(active > 0);
    fixture.advance_epoch_safe_mode();
    fixture.sync();
    fixture.remove(pool);
    fixture.end();
}

/// Safe mode defers no reward for a pool that already left or was never admitted.
#[test]
fun a_departed_or_pending_pool_can_be_removed_during_safe_mode() {
    let mut fixture = start(4, 2);
    let pools = fixture.pools();
    let pending = fixture.pool_of(2);
    fixture.schedule(pending);
    fixture.depart(0);
    fixture.advance_epoch();
    fixture.advance_epoch_safe_mode();

    fixture.remove(pending);
    fixture.remove(pools[0]);
    assert_eq!(fixture.pools(), vector[pools[1]]);
    fixture.end();
}

/// Urgent removal keeps the principal and gives up what the epoch would have paid.
#[test]
fun urgent_removal_during_safe_mode_keeps_only_the_principal() {
    let assets = backing_after_safe_mode_removal(true);
    assert!(assets <= BOOTSTRAP);
    assert!(assets + constants::native_redemption_rounding_margin!() >= BOOTSTRAP);
}

/// Waiting for the normal epoch reopens removal and keeps the posted rewards.
#[test]
fun removal_after_safe_mode_keeps_the_posted_rewards() {
    assert!(backing_after_safe_mode_removal(false) > BOOTSTRAP + MIST_PER_SUI / 100);
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun urgent_removal_of_a_pending_admission_is_rejected() {
    let mut fixture = start(2, 1);
    let pending = fixture.pool_of(1);
    fixture.schedule(pending);
    fixture.remove_and_forfeit(pending);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun urgent_removal_during_safe_mode_runs_but_readmission_waits_for_a_current_rate() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_safe_mode();

    fixture.remove_and_forfeit(pools[0]);
    assert_eq!(fixture.pools(), vector[pools[1]]);
    fixture.admit(pools[0]);

    fixture.end();
}

#[test]
fun a_pool_removed_during_safe_mode_returns_after_a_normal_epoch() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_safe_mode();
    fixture.remove_and_forfeit(pools[0]);

    fixture.advance_epoch();
    fixture.admit(pools[0]);
    assert_eq!(fixture.pools(), vector[pools[1], pools[0]]);

    fixture.end();
}

#[test]
fun removal_of_a_stale_pool_at_a_reused_address_unwinds_it() {
    let mut fixture = start(2, 1);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.rejoin_at_same_address(0);

    let custody = fixture.remove_and_forfeit(pools[0]);
    assert!(custody.vault_custody_pools().is_empty());
    let (_, blast_liquid) = custody.vault_custody_liquid();
    assert_eq!(blast_liquid, BOOTSTRAP - constants::native_redemption_rounding_margin!());

    fixture.end();
}

/// Every small withdrawal can lose a MIST to native rounding. With the buffer spent, the caller
/// cannot push that loss into the funSUI claim.
#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_departed_withdrawal_cannot_create_a_fun_shortfall() {
    let (mut fixture, pool) = start_departed_with_spent_fun_buffer(0);
    fixture.withdraw_with_rounding_loss(pool);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_departed_retirement_cannot_create_a_fun_shortfall() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(77);
    let (_, tokens, _) = fixture.sync().fun_position(pool).position_custody_fields();
    // Retirement writes this remainder off.
    fixture.withdraw_departed(pool, tokens - 10);
    fixture.spend_fun_buffer(0);
    fixture.retire_departed(pool);
    fixture.end();
}

/// Admin removal writes the same remainder off. The blast reserve pays for what that took, so funSUI
/// stays redeemable through the next refresh.
#[test]
fun admin_removal_covers_a_fun_shortfall_from_the_blast_reserve() {
    let (mut fixture, pool) = start_with_dust_and_spent_fun_buffer(0);
    let before = fixture.snapshot();
    let custody = fixture.remove(pool);
    let low_water = constants::fun_exit_low_water_mist!();
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    assert_eq!(custody.fun_totals().pool_assets(), supply + low_water + 1);
    let paid = before.blast_reserve_sui() - custody.blast_reserve_sui();
    assert!(paid > low_water + 1 && paid <= low_water + 31);

    let custody = fixture.redeem_fun(MIST_PER_SUI);
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    assert!(custody.fun_totals().pool_assets() >= supply);
    fixture.end();
}

#[test]
fun admin_removal_covers_a_fun_shortfall_from_the_standby_first() {
    let (mut fixture, pool) = start_with_dust_and_spent_fun_buffer(1);
    let standby = constants::fun_exit_low_water_mist!();
    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(standby, f.ctx!()));
    });
    let before = fixture.snapshot();
    let custody = fixture.remove(pool);
    assert_eq!(custody.fun_standby_sui(), 0);
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    assert_eq!(custody.fun_totals().pool_assets(), supply + standby + 1);
    let paid = before.blast_reserve_sui() - custody.blast_reserve_sui();
    assert!(paid > 0 && paid <= 32);
    fixture.end();
}

#[test]
fun a_sufficient_standby_covers_an_admin_removal_alone() {
    let (mut fixture, pool) = start_with_dust_and_spent_fun_buffer(1);
    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(MIST_PER_SUI, f.ctx!()));
    });
    let before = fixture.snapshot();
    let custody = fixture.remove(pool);
    assert_eq!(custody.blast_reserve_sui(), before.blast_reserve_sui());
    assert!(custody.fun_standby_sui() < before.fun_standby_sui());
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    assert_eq!(
        custody.fun_totals().pool_assets(),
        supply + constants::fun_exit_low_water_mist!() + 1,
    );
    fixture.end();
}

/// An urgent removal in safe mode also covers an older shortfall. Both reserves together are too
/// small here, and the removal still goes through.
#[test]
fun an_urgent_removal_goes_through_when_the_reserves_cannot_cover_the_shortfall() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint(pools[0], 20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.remove(pools[0]);
    fixture.advance_epoch_safe_mode();
    fixture.next_tx!(USER, |f| {
        f.vault!().simulate_native_loss_for_testing(
            constants::fun_rounding_reserve_mist!() + 11 * MIST_PER_SUI,
        );
    });

    let custody = fixture.remove_and_forfeit(pools[1]);
    assert!(!fixture.pools().contains(&pools[1]));
    assert_eq!(custody.blast_reserve_sui(), 0);
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    let assets = custody.fun_totals().pool_assets();
    assert!(assets < supply && assets + MIST_PER_SUI + 31 >= supply);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_departed_recovery_cannot_create_a_fun_shortfall() {
    let (mut fixture, pool) = start_departed_with_spent_fun_buffer(0);
    let half = fixture.half_of(pool);
    fixture.recover(pool, half);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_departed_withdrawal_cannot_deepen_a_fun_shortfall() {
    let (mut fixture, pool) = start_departed_with_spent_fun_buffer(1);
    fixture.withdraw_with_rounding_loss(pool);
    fixture.end();
}

/// A few donated MIST pay for the rounding, so the same withdrawal goes through.
#[test]
fun a_small_top_up_reopens_a_withdrawal_that_rounds() {
    let (mut fixture, pool) = start_departed_with_spent_fun_buffer(1);
    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(3, f.ctx!()));
    });
    fixture.withdraw_with_rounding_loss(pool);
    fixture.end();
}

/// The shortfall is reported before an unlisted pool.
#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_fun_mint_checks_the_shortfall_before_the_pool() {
    let mut fixture = start(3, 2);
    let pool = fixture.pools()[0];
    let unlisted = fixture.pool_of(2);
    fixture.mint(pool, MIST_PER_SUI / 2);
    fixture.next_tx!(USER, |f| {
        f.vault!().simulate_native_loss_for_testing(constants::fun_rounding_reserve_mist!() + 1);
    });
    fixture.mint(unlisted, MIST_PER_SUI);
    fixture.end();
}

/// With active stake at the departed pool, an existing shortfall stops none of the three.
#[test]
fun an_existing_fun_shortfall_does_not_stop_recovery_of_active_stake() {
    let (mut fixture, pool) = start_departed_with_spent_fun_buffer(1);
    fixture.withdraw_half(pool);
    let half = fixture.half_of(pool);
    fixture.recover(pool, half);
    fixture.retire_departed(pool);
    assert!(!fixture.pools().contains(&pool));
    fixture.end();
}

/// A funSUI shortfall blocks neither the removal of a live pool nor any way out of a departed one.
#[test]
fun a_fun_shortfall_leaves_removal_and_recovery_open() {
    let mut fixture = start(6, 5);
    let pools = fixture.pools();
    fixture.mint(pools[0], MIST_PER_SUI / 2);
    fixture.next_tx!(USER, |f| {
        f.vault!().simulate_native_loss_for_testing(constants::fun_rounding_reserve_mist!() + 1);
    });
    let short = fixture.sync().fun_totals();
    assert_eq!(short.pool_assets(), MIST_PER_SUI / 2 - 1);

    fixture.depart(1);
    fixture.depart(2);
    fixture.advance_epoch();
    fixture.withdraw_departed(pools[1], 0);
    fixture.retire_departed(pools[1]);
    let custody = fixture.recover(pools[2], std::u64::max_value!());
    assert_eq!(custody.fun_totals(), short);

    fixture.remove(pools[0]);
    assert_eq!(fixture.pools().length(), 2);
    fixture.end();
}

#[test]
fun after_the_last_validator_leaves_exits_and_recovery_still_work() {
    let mut fixture = start(2, 1);
    let pools = fixture.pools();
    let (shares, _) = fixture.mint_blast(pools[0], 4 * MIST_PER_SUI);
    fixture.mint(pools[0], 3 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();

    let custody = fixture.remove(pools[0]);
    assert!(custody.vault_custody_pools().is_empty());

    let (_, blast_liquid) = custody.vault_custody_liquid();
    let written_off = constants::native_redemption_rounding_margin!();
    assert!(blast_liquid >= BOOTSTRAP + 4 * MIST_PER_SUI - written_off);

    fixture.next_tx!(OWNER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
    });
    fixture.redeem_fun(3 * MIST_PER_SUI);
    let (net, _) = fixture.redeem_blast(shares);
    assert!(net > 0);

    fixture.end();
}

// Picks

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun a_mint_picking_an_unlisted_pool_is_rejected() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);

    fixture.mint(unlisted, 2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun a_request_picking_an_unlisted_pool_is_rejected() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);

    fixture.request(unlisted, 2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun a_pick_of_a_pending_admission_is_rejected() {
    let mut fixture = start(2, 1);
    let pending = fixture.pool_of(1);

    fixture.schedule(pending);
    fixture.mint(pending, 2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun a_mint_delegates_only_to_its_picked_pool() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();

    let (delegated, custody) = fixture.mint(pools[1], 2 * MIST_PER_SUI);
    assert_eq!(delegated, 2 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[0]), 0, 0, 0);
    assert_position(&custody.fun_position(pools[1]), 2 * MIST_PER_SUI, 0, 0);
    assert_position(&custody.fun_position(pools[2]), 0, 0, 0);

    fixture.end();
}

#[test]
fun a_sub_minimum_mint_stays_liquid() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();

    let (delegated, custody) = fixture.mint(pools[1], MIST_PER_SUI - 1);
    assert_eq!(delegated, 0);
    let (fun_liquid, _) = custody.vault_custody_liquid();
    assert_eq!(fun_liquid, reserve + MIST_PER_SUI - 1);

    fixture.end();
}

#[test]
fun a_pick_never_moves_sui_that_was_already_idle() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let idle = MIST_PER_SUI / 2;
    fixture.mint(pools[0], idle);

    let (delegated, custody) = fixture.mint(pools[1], MIST_PER_SUI);
    assert_eq!(delegated, MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[1]), MIST_PER_SUI, 0, 0);
    let (fun_liquid, _) = custody.vault_custody_liquid();
    assert_eq!(fun_liquid, reserve + idle);

    fixture.end();
}

#[test]
fun the_reserve_refills_before_a_pick_delegates() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let gap = 1_000;
    fixture.next_tx!(USER, |f| f.vault!().consume_fun_buffer_for_testing(gap));

    let (delegated, custody) = fixture.mint(pools[1], 2 * MIST_PER_SUI);
    assert_eq!(delegated, 2 * MIST_PER_SUI - gap);
    let (fun_liquid, _) = custody.vault_custody_liquid();
    assert_eq!(fun_liquid, reserve);

    fixture.end();
}

#[test]
fun a_pick_during_safe_mode_stays_liquid() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.advance_epoch_safe_mode();

    let (delegated, custody) = fixture.mint(pools[1], 2 * MIST_PER_SUI);
    assert_eq!(delegated, 0);
    let (fun_liquid, _) = custody.vault_custody_liquid();
    assert_eq!(fun_liquid, reserve + 2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun a_mint_picking_a_pool_in_its_departure_epoch_is_rejected() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();

    fixture.depart(1);
    fixture.advance_epoch();
    fixture.mint(pools[1], 2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun sync_keeps_an_empty_departed_pool_until_explicit_retirement() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();

    fixture.depart(1);
    fixture.advance_epoch();
    fixture.sync();
    assert_eq!(fixture.pools(), pools);
    assert!(events::collect<events::PoolUnwound>().is_empty());
    fixture.retire_departed(pools[1]);
    assert_eq!(fixture.pools(), vector[pools[0], pools[2]]);

    fixture.end();
}

// Idle Rule

#[test]
fun idle_sui_splits_evenly_at_exactly_the_per_member_minimum() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    let custody = fixture.sync_with_idle_blast(2 * MIST_PER_SUI);
    assert_position(&custody.blast_position(pools[0]), BOOTSTRAP + MIST_PER_SUI, 0, 0);
    assert_position(&custody.blast_position(pools[1]), MIST_PER_SUI, 0, 0);

    fixture.end();
}

#[test]
fun idle_sui_just_below_the_per_member_minimum_goes_to_the_smallest_position() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    let custody = fixture.sync_with_idle_blast(2 * MIST_PER_SUI - 1);
    assert_position(&custody.blast_position(pools[0]), BOOTSTRAP, 0, 0);
    assert_position(&custody.blast_position(pools[1]), 2 * MIST_PER_SUI - 1, 0, 0);

    fixture.end();
}

#[test]
fun the_last_listed_member_takes_the_even_split_remainder() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    let half = 3 * MIST_PER_SUI / 2;

    let custody = fixture.sync_with_idle_blast(3 * MIST_PER_SUI + 1);
    assert_position(&custody.blast_position(pools[0]), BOOTSTRAP + half, 0, 0);
    assert_position(&custody.blast_position(pools[1]), half + 1, 0, 0);

    fixture.end();
}

#[test]
fun smallest_first_breaks_ties_by_list_order() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();

    let custody = fixture.sync_with_idle_blast(MIST_PER_SUI);
    assert_position(&custody.blast_position(pools[1]), MIST_PER_SUI, 0, 0);
    assert_position(&custody.blast_position(pools[2]), 0, 0, 0);

    let custody = fixture.sync_with_idle_blast(MIST_PER_SUI);
    assert_position(&custody.blast_position(pools[1]), MIST_PER_SUI, 0, 0);
    assert_position(&custody.blast_position(pools[2]), MIST_PER_SUI, 0, 0);

    let custody = fixture.sync_with_idle_blast(MIST_PER_SUI);
    assert_position(&custody.blast_position(pools[1]), 2 * MIST_PER_SUI, 0, 0);
    assert_position(&custody.blast_position(pools[2]), MIST_PER_SUI, 0, 0);

    fixture.end();
}

// Refresh

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun mint_rejects_a_departed_pool_still_holding_active_tokens() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch();
    fixture.mint(pool, 2 * MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun request_rejects_a_departed_pool_still_holding_active_tokens() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch();
    fixture.request(pool, 2 * MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun safe_mode_gap_alone_cannot_authorize_retirement() {
    let mut fixture = start(2, 2);
    let pool = fixture.pools()[0];
    fixture.advance_epoch_safe_mode();
    fixture.retire_departed(pool);
    fixture.end();
}

#[test]
fun safe_mode_finds_the_latest_rate_across_skipped_syncs() {
    let mut fixture = start(1, 1);
    let pool = fixture.pools()[0];
    fixture.advance_epoch_with_rewards(1_000);
    let last_normal;
    fixture.next_tx!(USER, |f| last_normal = f.ctx!().epoch());
    fixture.advance_epoch_safe_mode();
    fixture.advance_epoch_safe_mode();
    let (observed, _, _) = fixture.sync().rate_of(pool).exchange_rate_fields();
    assert_eq!(observed, last_normal);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun redemption_rejects_an_unobserved_reward_beyond_the_rate_window() {
    let mut fixture = start(2, 2);
    let pool = fixture.pools()[0];
    fixture.mint_blast(pool, 50 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(1_000);
    constants::rate_lookback_epochs!().do!(|_| fixture.advance_epoch_safe_mode());
    fixture.redeem_blast(MIST_PER_SUI);
    fixture.end();
}

#[test]
fun sync_closes_a_long_rate_gap_without_activating_a_stale_pool() {
    let mut fixture = start(2, 2);
    let pool = fixture.pools()[0];
    fixture.mint_blast(pool, 50 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(1_000);
    constants::rate_lookback_epochs!().do!(|_| fixture.advance_epoch_safe_mode());
    fixture.sync();
    let (net, _) = fixture.redeem_blast(MIST_PER_SUI);
    assert!(net > 0);
    fixture.end();
}

#[test]
fun a_withdrawal_reaches_a_departed_position_only_after_every_other_source() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch();

    let custody = fixture.redeem_fun(10 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pool), 0, 5 * MIST_PER_SUI, 5 * MIST_PER_SUI);

    // The other pools are nearly empty, so only the departed stake can pay this.
    let custody = fixture.redeem_fun(4 * MIST_PER_SUI);
    let (_, tokens, _) = custody.fun_position(pool).position_custody_fields();
    assert!(tokens < 5 * MIST_PER_SUI);
    assert!(custody.fun_totals().pool_assets() >= MIST_PER_SUI);
    fixture.end();
}

#[test]
fun address_reuse_followed_by_safe_mode_still_pays_from_the_departed_stake() {
    let mut fixture = start_with_active_fun(3);
    fixture.rejoin_at_same_address(1);
    fixture.sync();
    fixture.advance_epoch_safe_mode();
    let custody = fixture.redeem_fun(14 * MIST_PER_SUI);
    assert!(custody.fun_totals().pool_assets() >= MIST_PER_SUI);
    fixture.end();
}

/// The only listed pool leaves and someone takes part of its stake. Its validator then returns at
/// the same address with a new pool. No other listed pool has a rate to compare, but the first
/// call recorded the departure, so anyone can still take the rest and retire the pool.
#[test]
fun a_partial_withdrawal_remembers_the_departure() {
    let mut fixture = start(5, 1);
    let pool = fixture.pools()[0];
    fixture.advance_epoch();
    fixture.sync();
    fixture.depart(0);
    fixture.advance_epoch();
    fixture.withdraw_half(pool);
    assert!(fixture.half_of(pool) > 0);
    fixture.rejoin_departed(0);

    fixture.withdraw_half(pool);
    fixture.retire_departed(pool);
    assert!(fixture.pools().is_empty());
    fixture.end();
}

/// Nobody touches the vault between the departure and the return, so the listed pools alone cannot
/// tell the only one from a live pool without a rate. Removal by the admin reopens redemptions.
#[test]
fun an_unseen_departure_of_the_only_pool_ends_with_its_removal() {
    let mut fixture = start(5, 1);
    let pool = fixture.pools()[0];
    fixture.mint_blast(pool, 10 * MIST_PER_SUI);
    fixture.mint(pool, 5 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.rejoin_at_same_address(0);

    fixture.remove_and_forfeit(pool);
    let (net, _) = fixture.redeem_blast(MIST_PER_SUI);
    assert!(net > 0);
    fixture.end();
}

/// Without an admin, a pool that was never listed proves the same departure. The mark moves no
/// stake and survives safe mode, then anyone can retire the pool.
#[test]
fun an_unlisted_pool_proves_an_unseen_departure_of_the_only_pool() {
    let mut fixture = start_with_unseen_departure();
    let pool = fixture.pools()[0];
    let witness = fixture.pool_of(1);
    let before = fixture.sync();

    let after = fixture.record_departure(pool, witness);
    assert_eq!(after, before);
    assert_eq!(fixture.pools(), vector[pool]);

    fixture.advance_epoch_safe_mode();
    fixture.retire_departed(pool);
    assert!(fixture.pools().is_empty());
    let (net, _) = fixture.redeem_blast(MIST_PER_SUI);
    assert!(net > 0);
    fixture.redeem_fun(5 * MIST_PER_SUI);
    fixture.end();
}

/// The last reward landed after the vault was last touched. Recording alone finds the final rate
/// and values both ledgers at it, so nothing depends on an earlier sync.
#[test]
fun recording_a_departure_values_both_ledgers_at_the_final_rate() {
    let mut fixture = start(5, 1);
    let pool = fixture.pools()[0];
    fixture.mint(pool, 5 * MIST_PER_SUI);
    fixture.advance_epoch();
    let before = fixture.sync();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(1_000);
    let final_epoch;
    fixture.next_tx!(USER, |f| final_epoch = f.ctx!().epoch());
    fixture.rejoin_departed(0);

    let witness = fixture.pool_of(1);
    let custody = fixture.record_departure(pool, witness);
    let (epoch, sui, tokens) = custody.rate_of(pool).exchange_rate_fields();
    fixture.next_tx!(USER, |f| {
        let final_rate = &f.system!().pool_exchange_rates(&pool)[final_epoch];
        assert_eq!(epoch, final_epoch);
        assert_eq!(sui, final_rate.sui_amount());
        assert_eq!(tokens, final_rate.pool_token_amount());
    });
    let positions = vector[custody.fun_position(pool), custody.blast_position(pool)];
    let earlier = vector[before.fun_position(pool), before.blast_position(pool)];
    positions.zip_do!(earlier, |position, old| {
        let (_, held, value) = position.position_custody_fields();
        let (_, old_held, old_value) = old.position_custody_fields();
        assert_eq!(held, old_held);
        assert_eq!(value, math::sui_at_rate_down(held, sui, tokens));
        assert!(value > old_value);
    });
    fixture.end();
}

#[test]
fun one_transaction_can_record_a_departure_and_retire_the_pool() {
    let mut fixture = start_with_unseen_departure();
    let pool = fixture.pools()[0];
    let witness = fixture.pool_of(1);
    fixture.next_tx!(USER, |f| {
        f.vault!().record_departure(&f.version, f.system!(), pool, witness, f.ctx!());
        f.vault!().retire_departed_validator(&f.version, f.system!(), pool, f.ctx!());
    });
    assert!(fixture.pools().is_empty());
    fixture.end();
}

/// A new pool gets its first entry at the end of its first epoch, so it is a witness after that.
#[test]
fun the_rejoined_validators_new_pool_proves_that_its_old_pool_departed() {
    let mut fixture = start_with_unseen_departure();
    fixture.advance_epoch();
    let pool = fixture.pools()[0];
    let witness = fixture.pool_of(0);
    assert!(witness != pool);

    fixture.record_departure(pool, witness);
    fixture.record_departure(pool, witness);
    fixture.withdraw_half(pool);
    fixture.retire_departed(pool);
    assert!(fixture.pools().is_empty());
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun an_unseen_departure_cannot_be_retired_before_it_is_recorded() {
    let mut fixture = start_with_unseen_departure();
    let pool = fixture.pools()[0];
    fixture.retire_departed(pool);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun a_live_pool_with_a_current_entry_cannot_be_recorded_as_departed() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    let witness = fixture.pool_of(1);
    fixture.advance_epoch();
    fixture.record_departure(pool, witness);
    fixture.end();
}

/// Safe mode writes no entry for any pool, so there is no witness against a live one.
#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun safe_mode_offers_no_proof_of_a_departure() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    let witness = fixture.pool_of(1);
    fixture.advance_epoch_safe_mode();
    fixture.record_departure(pool, witness);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun a_pool_in_its_first_epoch_proves_nothing() {
    let mut fixture = start_with_unseen_departure();
    let pool = fixture.pools()[0];
    let witness = fixture.pool_of(0);
    fixture.record_departure(pool, witness);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun a_departed_pool_cannot_prove_its_own_departure() {
    let mut fixture = start_with_unseen_departure();
    let pool = fixture.pools()[0];
    fixture.record_departure(pool, pool);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun an_unlisted_pool_cannot_be_recorded_as_departed() {
    let mut fixture = start(2, 1);
    let listed = fixture.pools()[0];
    let unlisted = fixture.pool_of(1);
    fixture.record_departure(unlisted, listed);
    fixture.end();
}

/// The version check comes before the membership check.
#[test]
#[expected_failure(abort_code = 9, location = blast_admin::package_version)]
fun recording_a_departure_requires_the_current_version() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);
    fixture.version.set_version_for_testing(2);
    fixture.record_departure(unlisted, unlisted);
    fixture.end();
}

#[test]
fun departure_prices_the_final_reward_without_activating_or_delegating_stake() {
    let mut fixture = start(3, 2);
    let pool = fixture.pools()[0];
    fixture.advance_epoch();
    fixture.sync();
    fixture.mint(pool, 2 * MIST_PER_SUI);
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(1_000);

    let custody = fixture.sync_with_idle_blast(2 * MIST_PER_SUI);
    let (epoch, sui, tokens) = custody.rate_of(pool).exchange_rate_fields();
    fixture.next_tx!(USER, |f| {
        let now = f.ctx!().epoch();
        let final_rate = &f.system!().pool_exchange_rates(&pool)[now];
        assert_eq!(epoch, now);
        assert_eq!(sui, final_rate.sui_amount());
        assert_eq!(tokens, final_rate.pool_token_amount());
    });
    let (pending, _, active) = custody.blast_position(pool).position_custody_fields();
    assert_eq!(pending, 0);
    assert!(active > BOOTSTRAP);
    assert_position(&custody.fun_position(pool), 2 * MIST_PER_SUI, 0, 0);
    fixture.end();
}

/// A departed pool's pending principal hides rewards from the valuation. A redemption settles the
/// receipt first, so the holder who leaves shares in them.
#[test]
fun a_redemption_shares_fun_rewards_hidden_at_a_departed_pool() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[1], 10 * MIST_PER_SUI);
    fixture.mint(pools[0], 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);
    fixture.sync();
    let (_, unsettled, _, _, supply) = fixture.sync().vault_custody_fields();
    let unsettled_gross = MIST_PER_SUI.mul_div(unsettled.pool_assets(), supply);

    let (net, custody) = fixture.redeem_blast(MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[0]), 0, 0, 0);
    assert!(net > unsettled_gross + MIST_PER_SUI / 100);
    // Nothing was left behind for the next holder, beyond the first one's fee.
    let (next_net, _) = fixture.redeem_blast(MIST_PER_SUI);
    assert!(next_net >= net && next_net < net + MIST_PER_SUI / 1_000);
    fixture.end();
}

#[test]
fun a_redemption_shares_blast_rewards_hidden_at_a_departed_pool() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[1], 10 * MIST_PER_SUI);
    fixture.sync_with_idle_blast(2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);
    let (_, unsettled, _, _, supply) = fixture.sync().vault_custody_fields();
    let unsettled_gross = MIST_PER_SUI.mul_div(unsettled.pool_assets(), supply);

    let (net, custody) = fixture.redeem_blast(MIST_PER_SUI);
    let (pending, _, _) = custody.blast_position(pools[0]).position_custody_fields();
    assert_eq!(pending, 0);
    assert!(net > unsettled_gross);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun redemption_checks_a_rate_gap_with_only_active_fun_stake() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint(pools[1], 4 * MIST_PER_SUI);
    let (_, custody) = fixture.mint_blast(pools[0], 10 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[1]), 0, 4 * MIST_PER_SUI, 4 * MIST_PER_SUI);
    assert_position(&custody.blast_position(pools[1]), 0, 0, 0);
    fixture.remove(pools[0]);
    (constants::rate_lookback_epochs!() + 1).do!(|_| fixture.advance_epoch_safe_mode());
    fixture.redeem_blast(MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun redemption_checks_a_rate_gap_even_with_only_pending_stake() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[0], 10 * MIST_PER_SUI);
    fixture.mint(pools[1], 4 * MIST_PER_SUI);
    fixture.remove(pools[0]);
    (constants::rate_lookback_epochs!() + 1).do!(|_| fixture.advance_epoch_safe_mode());
    fixture.redeem_blast(MIST_PER_SUI);
    fixture.end();
}

/// The live pool pays all it has and native rounding leaves it short of the quote. The payout drops
/// by that loss, so the departed pool is not touched for the difference.
#[test]
fun a_native_loss_does_not_reach_into_departed_stake() {
    let mut fixture = start(4, 2);
    let pools = fixture.pools();
    fixture.waive_redeem_fee();
    fixture.advance_epoch_with_rewards(13);
    fixture.mint_blast(pools[0], 3_000_000_007);
    fixture.mint_blast(pools[1], 30_000_000_007);
    // Fun stake at the same pool splits its principal, which gives the redemption a remainder.
    fixture.mint(pools[0], 5_000_000_003);
    fixture.advance_epoch_with_rewards(13);
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(13);
    let before = fixture.sync();
    let (_, blast, _, _, supply) = before.vault_custody_fields();
    let assets = blast.pool_assets();
    let (_, _, departed_sui) = before.blast_position(pools[1]).position_custody_fields();
    let live_sui = assets - departed_sui;
    let shares = live_sui.mul_div_ceil(supply, assets);
    assert_eq!(math::blast_gross_sui_out_down(shares, assets, supply), live_sui);

    let (net, after) = fixture.redeem_blast(shares);
    assert!(net < live_sui);
    assert_eq!(after.blast_position(pools[1]), before.blast_position(pools[1]));
    assert_eq!(after.blast_totals().pool_assets(), departed_sui);
    fixture.end();
}

/// Nobody synced after the departure. The redemption finds it, completes the search for the final
/// rate and settles the receipt before it prices.
#[test]
fun the_first_redemption_after_a_departure_settles_its_receipts() {
    let mut fixture = start(3, 2);
    let pool = fixture.pools()[1];
    fixture.mint_blast(pool, 10 * MIST_PER_SUI);
    fixture.mint(pool, 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.mint(pool, 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(240);
    3u64.do!(|_| fixture.advance_epoch());

    let (net, custody) = fixture.redeem_blast(MIST_PER_SUI);
    let (pending, active, _) = custody.fun_position(pool).position_custody_fields();
    assert_eq!(pending, 0);
    assert!(active > 0);
    // The payout is the exact share of everything that blast custody holds once rewards are booked.
    let (_, blast, _, _, supply) = custody.vault_custody_fields();
    let (_, _, quoted_net) = math::blast_redemption_quote(
        MIST_PER_SUI,
        blast.pool_assets() + net,
        supply + MIST_PER_SUI,
        constants::default_redeem_fee_bps!(),
    );
    assert!(net.diff(quoted_net) <= constants::native_redemption_rounding_margin!());
    assert_eq!(
        custody.fun_totals().pool_assets(),
        8 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!(),
    );
    fixture.end();
}

/// The search for a departed pool's final rate is one epoch short, yet the exit goes through,
/// because the pool held only a receipt and no active stake depends on that rate.
#[test]
fun a_departed_pools_rate_gap_does_not_block_redemption_without_active_stake() {
    let mut fixture = start_with_pending_rate_gap();
    let (net, _) = fixture.redeem_blast(MIST_PER_SUI);
    assert_eq!(net, 999_800_000);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun redemption_waits_for_the_final_rate_of_departed_active_stake() {
    let (mut fixture, _) = start_with_active_rate_gap();
    fixture.redeem_blast(MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_fun_mint_waits_for_the_final_rate_of_departed_active_stake() {
    let (mut fixture, live) = start_with_active_rate_gap();
    fixture.mint(live, MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_fun_redemption_waits_for_the_final_rate_of_departed_active_stake() {
    let (mut fixture, _) = start_with_active_rate_gap();
    fixture.redeem_fun(MIST_PER_SUI);
    fixture.end();
}

/// Only blastSUI depends on the unchecked rate, so its redemption waits while funSUI stays open.
#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_gap_without_active_fun_stake_stops_only_blast_redemption() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[1], 10 * MIST_PER_SUI);
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(240);
    // Each of the three calls checks one window, and one more epoch stays unchecked.
    (3 * constants::rate_lookback_epochs!() + 1).do!(|_| fixture.advance_epoch());

    fixture.mint(pools[0], 2 * MIST_PER_SUI);
    let custody = fixture.redeem_fun(MIST_PER_SUI);
    assert_eq!(
        custody.fun_totals().pool_assets(),
        MIST_PER_SUI + constants::fun_rounding_reserve_mist!(),
    );
    fixture.redeem_blast(MIST_PER_SUI);
    fixture.end();
}

/// The first sync finds rewards but has not checked every epoch, so it keeps them in fun custody.
/// The second completes the search, sweeps them and reopens every exit.
#[test]
fun fun_yield_waits_for_the_final_rate_and_two_syncs_reopen_every_exit() {
    let (mut fixture, live) = start_with_active_rate_gap();
    let custody = fixture.sync();
    let retained = 4 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!();
    assert!(custody.fun_totals().pool_assets() > retained);
    assert!(events::collect<events::FunYieldSwept>().is_empty());

    fixture.sync();
    assert_eq!(events::collect<events::FunYieldSwept>().length(), 1);
    let (net, _) = fixture.redeem_blast(MIST_PER_SUI);
    assert!(net > 0);
    fixture.mint(live, MIST_PER_SUI);
    fixture.redeem_fun(MIST_PER_SUI);
    fixture.end();
}

/// Extreme rewards make one pool token worth over 1,000 MIST. A fun receipt that arrives then waits
/// through its activation epoch, returns as SUI and is never delegated there again.
#[test]
fun a_fun_receipt_at_an_extreme_rate_returns_as_sui_and_stays_liquid() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    let deposit = 5 * MIST_PER_SUI;
    fixture.mint(pool, deposit);
    fixture.advance_epoch_with_rewards(1_000_000);
    let arrived = fixture.sync();
    assert_position(&arrived.fun_position(pool), deposit, 0, 0);
    let (_, sui, tokens) = arrived.rate_of(pool).exchange_rate_fields();
    let loss_bound = math::conversion_loss_bound_up(sui, tokens);
    assert!(loss_bound > constants::max_conversion_loss_mist!());

    fixture.advance_epoch();
    let returned = fixture.sync();
    assert_position(&returned.fun_position(pool), 0, 0, 0);
    let (fun_liquid, _) = returned.vault_custody_liquid();
    assert_eq!(fun_liquid, deposit + constants::fun_rounding_reserve_mist!());
    fixture.redeem_fun(deposit);
    fixture.end();
}

#[test]
fun recovery_redelegates_both_ledgers_and_prices_the_settled_yield_once() {
    let mut fixture = start(4, 3);
    let pools = fixture.pools();
    let (shares, _) = fixture.mint_blast(pools[1], BOOTSTRAP);
    fixture.mint(pools[0], 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);

    let after = fixture.recover(pools[0], std::u64::max_value!());
    let (removed, settled) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    assert_eq!(removed, pools[0]);
    let retained = 4 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!();
    let surplus = settled.fun_totals().pool_assets() - retained;
    assert!(surplus > 0);
    let backing = settled.blast_totals().pool_assets() + surplus;
    let (fun_ledger, blast_ledger, _, fun_supply, blast_supply) = after.vault_custody_fields();
    assert_eq!(fun_supply, 4 * MIST_PER_SUI);
    assert_eq!(blast_supply, BOOTSTRAP + shares);
    assert_eq!(fun_ledger.pool_assets(), retained);
    assert_eq!(blast_ledger.pool_assets(), backing);
    let (fun_liquid, blast_liquid) = after.vault_custody_liquid();
    assert_eq!(fun_liquid, constants::fun_rounding_reserve_mist!());
    assert_eq!(blast_liquid, 0);
    assert_eq!(after.vault_custody_pools().length(), 2);
    vector[pools[1], pools[2]].do!(|id| {
        assert_position(&after.fun_position(id), 2 * MIST_PER_SUI, 0, 0);
        let (pending, _, _) = after.blast_position(id).position_custody_fields();
        assert!(pending >= BOOTSTRAP / 2);
    });
    assert_eq!(after, fixture.snapshot());
    assert_eq!(after, fixture.sync());
    assert!(events::collect<events::FunYieldSwept>().is_empty());

    let (net, _) = fixture.redeem_blast(shares);
    let gross = backing.mul_div(shares, blast_supply);
    assert_eq!(net, gross - (gross + 4_999) / 5_000);
    fixture.end();
}

/// Settlement after retirement draws on the standby, and the live pool's rewards replace that draw.
#[test]
fun recovery_returns_a_standby_draw_that_live_rewards_replace() {
    let (mut fixture, pools, standby) = start_with_funded_standby();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);

    let custody = fixture.recover(pools[0], std::u64::max_value!());
    assert_eq!(events::collect<events::FunYieldSwept>().length(), 1);
    assert_eq!(custody.fun_standby_sui(), standby);
    fixture.end();
}

/// Taking a pool out draws nothing for an empty buffer, so the live pool's rewards, booked by the
/// next sync, cannot sweep the donation to blastSUI.
#[test]
fun a_removal_leaves_the_standby_for_the_next_settlement() {
    let (mut fixture, pools, standby) = start_with_funded_standby();
    fixture.advance_epoch_with_rewards(240);

    assert_eq!(fixture.remove(pools[0]).fun_standby_sui(), standby);
    assert_standby_survives_a_sweep(fixture, standby);
}

#[test]
fun an_urgent_removal_leaves_the_standby_for_the_next_settlement() {
    let (mut fixture, pools, standby) = start_with_funded_standby();
    fixture.advance_epoch_with_rewards(240);

    assert_eq!(fixture.remove_and_forfeit(pools[0]).fun_standby_sui(), standby);
    assert_standby_survives_a_sweep(fixture, standby);
}

#[test]
fun a_departed_retirement_leaves_the_standby_for_the_next_settlement() {
    let (mut fixture, pools, standby) = start_with_funded_standby();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);

    fixture.retire_departed(pools[0]);
    assert_eq!(fixture.snapshot().fun_standby_sui(), standby);
    assert_standby_survives_a_sweep(fixture, standby);
}

/// A sync draws the standby while a departed pool's receipt still counts at principal. The rewards
/// that settle later repay it before the rest is swept.
#[test]
fun rewards_of_a_departed_receipt_repay_an_earlier_standby_draw() {
    let (mut fixture, pools, standby) = start_with_funded_standby();
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(240);
    assert_eq!(fixture.sync().fun_standby_sui(), 0);
    fixture.withdraw_departed(pools[1], 0);
    assert_standby_survives_a_sweep(fixture, standby);
}

/// In safe mode the live receipt counts at principal. The next normal epoch books its rewards.
#[test]
fun rewards_hidden_by_safe_mode_repay_an_earlier_standby_draw() {
    let (mut fixture, _, standby) = start_with_funded_standby();
    fixture.advance_epoch_safe_mode();
    assert_eq!(fixture.sync().fun_standby_sui(), 0);
    fixture.advance_epoch_with_rewards(240);
    assert_standby_survives_a_sweep(fixture, standby);
}

/// The standby pays what a retirement writes off, and the event shows the vault after that.
#[test]
fun a_departed_retirement_reports_the_backing_it_restored() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(77);
    let (_, tokens, _) = fixture.sync().fun_position(pool).position_custody_fields();
    // Retirement writes off this remainder.
    fixture.withdraw_departed(pool, tokens - 10);
    fixture.spend_fun_buffer(0);
    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(100, f.ctx!()));
    });

    fixture.retire_departed(pool);
    let (_, unwound) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    let after = fixture.snapshot();
    let (_, _, _, supply, _) = after.vault_custody_fields();
    assert!(after.fun_standby_sui() < 100);
    assert_eq!(after.fun_totals().pool_assets(), supply);
    assert_eq!(unwound, after);
    fixture.end();
}

#[test]
fun a_departed_withdrawal_leaves_the_standby_for_the_next_settlement() {
    let (mut fixture, pools, standby) = start_with_funded_standby();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);

    fixture.withdraw_departed(pools[0], 0);
    assert_eq!(fixture.snapshot().fun_standby_sui(), standby);
    assert_standby_survives_a_sweep(fixture, standby);
}

#[test]
fun recovery_retries_in_parts_and_retires_dust_without_another_native_claim() {
    let (mut fixture, pool) = start_with_stuck_departure();
    let before = fixture.sync();
    let (_, tokens, _) = before.blast_position(pool).position_custody_fields();
    let half = fixture.half_of(pool);
    let first = fixture.recover(pool, half);
    assert!(events::collect<events::PoolUnwound>().is_empty());
    let (_, left, _) = first.blast_position(pool).position_custody_fields();
    assert_eq!(left, tokens - half);
    let (_, pending, _, _) = first.blast_totals().ledger_totals_fields();
    assert!(pending >= MIST_PER_SUI);
    assert_eq!(first, fixture.snapshot());

    let after = fixture.recover(pool, left - 2);
    let (removed, _) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    assert_eq!(removed, pool);
    assert!(!fixture.pools().contains(&pool));
    let margin = constants::native_redemption_rounding_margin!();
    assert!(after.blast_totals().pool_assets() + 2 * margin >= before.blast_totals().pool_assets());
    assert!(after.fun_totals().pool_assets() + 2 * margin >= before.fun_totals().pool_assets());
    assert_eq!(after, fixture.snapshot());
    fixture.redeem_blast(300 * MIST_PER_SUI);
    fixture.end();
}

#[test]
fun partial_recovery_remembers_the_old_pool_and_defers_delegation_in_safe_mode() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch();

    let partial = fixture.recover(pool, 3 * MIST_PER_SUI);
    assert_position(&partial.fun_position(pool), 0, 2 * MIST_PER_SUI, 2 * MIST_PER_SUI);
    assert_position(&partial.blast_position(pool), 0, 0, 0);
    fixture.rejoin_departed(1);
    fixture.advance_epoch_safe_mode();

    let after = fixture.recover(pool, std::u64::max_value!());
    assert!(!fixture.pools().contains(&pool));
    let (liquid, _) = after.vault_custody_liquid();
    assert_eq!(liquid, 2 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!());
    fixture.advance_epoch();
    let normal = fixture.sync();
    let (rest, _) = normal.vault_custody_liquid();
    assert_eq!(rest, constants::fun_rounding_reserve_mist!());
    assert_eq!(after.fun_totals().pool_assets(), normal.fun_totals().pool_assets());
    fixture.end();
}

#[test]
fun recovery_keeps_backing_liquid_when_the_last_validator_leaves() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    fixture.mint(pool, 3 * MIST_PER_SUI);
    fixture.depart(0);
    fixture.advance_epoch();

    let after = fixture.recover(pool, std::u64::max_value!());
    assert!(after.vault_custody_pools().is_empty());
    let (fun_liquid, blast_liquid) = after.vault_custody_liquid();
    assert_eq!(fun_liquid, 3 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!());
    assert_eq!(blast_liquid, BOOTSTRAP);
    fixture.redeem_fun(3 * MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = sui::balance::ENotEnough, location = sui::balance)]
fun full_recovery_propagates_a_native_reward_shortfall() {
    let (mut fixture, pool) = start_with_stuck_departure();
    fixture.recover(pool, std::u64::max_value!());
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun recovery_rejects_a_live_validator() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    fixture.recover(pool, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun recovery_rejects_zero_before_checking_membership() {
    let mut fixture = start(2, 1);
    fixture.recover(object::id_from_address(@0xDEAD), 0);
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun recovery_checks_the_package_before_the_amount() {
    let mut fixture = start(2, 1);
    fixture.version.set_version_for_testing(2);
    fixture.recover(object::id_from_address(@0xDEAD), 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun recovery_waits_for_the_final_rate_search_before_writing_off_dust() {
    let mut fixture = start_with_pending_rate_gap();
    let pool = fixture.pools()[1];
    fixture.recover(pool, std::u64::max_value!());
    fixture.end();
}

/// The framework cannot pay this pool's last rewards, so a full withdrawal always aborts.
#[test]
#[expected_failure(abort_code = sui::balance::ENotEnough, location = sui::balance)]
fun a_pool_short_of_rewards_cannot_be_retired_at_once() {
    let (mut fixture, pool) = start_with_stuck_departure();
    fixture.retire_departed(pool);
    fixture.end();
}

/// Nobody synced after the rewards, so the cached rate is far too low. Removal refreshes it before
/// it sizes the write-off, which stays within the margin at the rate that native pays.
#[test]
fun removal_sizes_its_write_off_at_the_current_rate() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    fixture.advance_epoch();
    let (_, tokens, _) = fixture.sync().blast_position(pool).position_custody_fields();
    fixture.advance_epoch_with_rewards(1_000);

    let value;
    fixture.next_tx!(USER, |f| {
        let epoch = f.ctx!().epoch();
        let entry = &f.system!().pool_exchange_rates(&pool)[epoch];
        assert!(entry.sui_amount() > 2 * entry.pool_token_amount());
        value = tokens.mul_div(entry.sui_amount(), entry.pool_token_amount());
    });
    let (_, liquid) = fixture.remove(pool).vault_custody_liquid();
    let native_floors = 3;
    assert!(value - liquid <= constants::native_redemption_rounding_margin!() + native_floors);
    fixture.end();
}

#[test]
fun a_live_pool_short_of_rewards_can_still_be_removed() {
    assert_short_pool_is_removable(false);
}

/// No refresh can convert the pool's activated receipt during safe mode.
#[test]
fun a_live_pool_short_of_rewards_can_still_be_removed_in_safe_mode() {
    assert_short_pool_is_removable(true);
}

/// Two equal holders exit in turn while a third of the backing sits in a pool that cannot be
/// retired. Exit order must not decide who is left holding it: both receive the same price.
#[test]
fun exit_order_does_not_strand_the_last_holder_behind_a_stuck_pool() {
    let (mut fixture, pool) = start_with_stuck_departure();
    let before = fixture.sync();
    let stuck = before.blast_position(pool);
    let shares = 150 * MIST_PER_SUI;

    let (first_net, custody) = fixture.redeem_blast(shares);
    assert_eq!(custody.blast_position(pool), stuck);
    let (second_net, custody) = fixture.redeem_blast(shares - MIST_PER_SUI);
    let (_, tokens, _) = custody.blast_position(pool).position_custody_fields();
    let (_, stuck_tokens, _) = stuck.position_custody_fields();
    assert!(tokens < stuck_tokens);
    // Only the retained fees separate the two prices.
    assert!(second_net.mul_div(shares, shares - MIST_PER_SUI) >= first_net);

    fixture.end();
}

/// Every native redemption can lose a few MIST, so nobody can recover a position in endless tiny
/// steps.
#[test]
#[expected_failure(abort_code = errors::EPartialWithdrawalTooSmall, location = blast_sui::custody)]
fun a_withdrawal_of_less_than_half_aborts() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch();
    let half = fixture.half_of(pool);
    fixture.withdraw_departed(pool, half + 1);
    // An odd number of tokens is left, so half of it rounds up.
    let half = fixture.half_of(pool);
    fixture.withdraw_departed(pool, half - 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EPartialWithdrawalTooSmall, location = blast_sui::custody)]
fun a_recovery_of_less_than_half_of_the_larger_ledger_aborts() {
    let (mut fixture, pool) = start_with_stuck_departure();
    let half = fixture.half_of(pool);
    fixture.recover(pool, half - 1);
    fixture.end();
}

/// The pool cannot pay the last rewards, and half of a tiny remainder can need them too.
#[test]
fun a_remainder_worth_a_thousandth_of_a_sui_goes_in_small_steps() {
    let (mut fixture, pool) = start_with_stuck_departure();
    let (_, tokens, _) = fixture.sync().blast_position(pool).position_custody_fields();
    let custody = fixture.withdraw_departed(pool, tokens - 1_000);
    let (_, _, value) = custody.blast_position(pool).position_custody_fields();
    assert!(value > 0 && value <= constants::min_active_stake_mist!());

    let custody = fixture.withdraw_departed(pool, 1);
    let (_, left, _) = custody.blast_position(pool).position_custody_fields();
    assert_eq!(left, 999);
    fixture.end();
}

/// A single token rounds up to itself, so halving always ends.
#[test]
fun halving_empties_a_departed_position() {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch();
    let mut steps = 0u64;
    while (fixture.half_of(pool) > 0) {
        fixture.withdraw_half(pool);
        steps = steps + 1;
    };
    assert_eq!(steps, 33);
    fixture.end();
}

/// Partial withdrawals release everything but dust. Retirement then writes the dust off without
/// a native redemption and frees the list slot.
#[test]
fun a_stuck_pool_is_drained_in_parts_and_then_retired() {
    let (mut fixture, pool) = start_with_stuck_departure();
    let before = fixture.sync();
    let margin = constants::native_redemption_rounding_margin!();
    let (_, tokens, _) = before.blast_position(pool).position_custody_fields();

    let custody = fixture.withdraw_departed(pool, tokens - 2);
    assert!(fixture.pools().contains(&pool));
    let (_, left, dust) = custody.blast_position(pool).position_custody_fields();
    assert_eq!(left, 2);
    assert!(dust > 0 && dust <= margin);
    let (liquid, _, _, _) = custody.blast_totals().ledger_totals_fields();

    fixture.retire_departed(pool);
    assert!(!fixture.pools().contains(&pool));
    fixture.next_tx!(USER, |f| {
        let (after_liquid, _, _, _) = f.vault!().blast_custody_for_testing().ledger_totals_fields();
        assert_eq!(after_liquid, liquid);
    });

    let after = fixture.sync();
    assert!(after.blast_totals().pool_assets() + 2 * margin >= before.blast_totals().pool_assets());
    assert!(after.fun_totals().pool_assets() + 2 * margin >= before.fun_totals().pool_assets());
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorStillActive, location = blast_sui::vault)]
fun stake_of_a_live_pool_cannot_be_withdrawn_by_anyone() {
    let mut fixture = start(2, 2);
    let pool = fixture.pools()[0];
    fixture.withdraw_departed(pool, 1);
    fixture.end();
}

/// Pools with commissions from 0 to 90% post different growth. Over random rewards, missed
/// epochs and batch sizes, the record always equals a full read of the native tables.
#[test]
fun random_batches_match_a_full_read_of_every_pool() {
    let mut fixture = start_with_commission(vector[9_000, 0, 5_000]);
    let mut seed = 7;
    60u64.do!(|_| {
        seed = next_random(seed);
        match ((seed >> 32) % 8) {
            0 => fixture.advance_epoch(),
            1 => fixture.advance_epoch_safe_mode(),
            reward => fixture.advance_epoch_with_rewards(reward * 3),
        };
        seed = next_random(seed);
        // Sometimes the keeper misses an epoch, and it catches up in batches of one to four.
        let keeper_calls = (seed >> 32) % 3 != 0;
        if (keeper_calls) {
            let batch = 1 + (seed >> 40) % 4;
            while (!fixture.record(batch).is_empty()) {};
        };
        if (keeper_calls) fixture.assert_growth_matches_native();
    });
    while (!fixture.record(1).is_empty()) {};
    fixture.assert_growth_matches_native();
    fixture.end();
}

/// At every allowed lookback, the kept postings give what a full read would.
#[test]
fun every_lookback_matches_a_full_read_of_every_pool() {
    let mut fixture = start_with_commission(vector[2_000, 0]);
    fixture.record(30);
    let mut seed = 11;
    95u64.do!(|_| {
        seed = next_random(seed);
        fixture.advance_epoch_with_rewards((seed >> 32) % 40);
        fixture.record(1);
    });
    // The record began at epoch one, so it already covers the longest lookback.
    vector[7, 8, 13, 29, 30, 31, 60, 89, 90].do!(|lookback| {
        fixture.set_lookback(lookback);
        assert!(fixture.record(90).is_empty());
        fixture.assert_growth_over_matches_native(lookback);
    });
    fixture.end();
}

/// The keeper starts after rewards, safe mode and commissions have mixed. Whatever batches it
/// uses, each longer lookback then matches a full read, also when it begins inside a gap.
#[test]
fun a_growing_lookback_matches_a_full_read_of_every_pool() {
    let mut fixture = start_with_commission(vector[9_000, 0, 5_000]);
    let mut seed = 23;
    55u64.do!(|_| {
        seed = next_random(seed);
        // Gaps of one to eight epochs.
        match ((seed >> 32) % 4) {
            0 => (1 + (seed >> 40) % 8).do!(|_| fixture.advance_epoch_safe_mode()),
            reward => fixture.advance_epoch_with_rewards(reward * 5),
        };
    });
    // A lookback with no posting at all keeps the route shut, so end on one.
    fixture.advance_epoch_with_rewards(10);
    vector[7, 31, 38, 52, 71, 90].do!(|lookback| {
        fixture.set_lookback(lookback);
        while (!fixture.record(1 + lookback % 4).is_empty()) {};
        fixture.assert_growth_over_matches_native(lookback);
    });
    fixture.end();
}

/// The lookback begins inside a safe-mode gap. The rewards that post when it ends are measured
/// from the rate before the gap, and quiet epochs after them cannot hide that.
#[test]
fun a_record_that_begins_inside_a_gap_keeps_the_posting_after_it() {
    let mut fixture = start_with_commission(vector[0, 5_000]);
    fixture.advance_epoch_with_rewards(20);
    10u64.do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch_with_rewards(20);
    25u64.do!(|_| fixture.advance_epoch());

    while (!fixture.record(10).is_empty()) {};
    assert!(fixture.recorded_growth() > 0);
    fixture.assert_growth_matches_native();
    fixture.end();
}

/// A longer gap needs more than two calls. A quiet rate after it must not hide the peak.
#[test]
fun reward_backfill_resumes_across_a_long_gap_even_when_the_batch_size_changes() {
    let mut fixture = start_with_commission(vector[0, 5_000]);
    fixture.advance_epoch_with_rewards(20);
    75u64.do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch_with_rewards(20);
    25u64.do!(|_| fixture.advance_epoch());

    let first = fixture.record(10);
    let second = fixture.record(30);
    let (first_through, _) = first[0].reward_growth_recorded_fields();
    let (second_through, _) = second[0].reward_growth_recorded_fields();
    assert_eq!(first_through, second_through);
    assert!(second_through < second[0].reward_growth_recorded_from());
    fixture.record(30);
    assert!(fixture.record(30).is_empty());
    assert!(fixture.recorded_growth() > 0);
    fixture.assert_growth_matches_native();
    let pool = fixture.pools()[1];
    fixture.remove(pool);
    fixture.end();
}

/// A wider window can introduce a posting with a missing base behind a complete recent record.
#[test]
fun an_older_reward_batch_waits_for_the_rate_before_a_long_gap() {
    let mut fixture = start_with_commission(vector[0, 5_000]);
    fixture.advance_epoch_with_rewards(20);
    65u64.do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch_with_rewards(20);
    10u64.do!(|_| fixture.advance_epoch());

    fixture.set_lookback(7);
    let recent = fixture.record(7)[0].reward_growth_recorded_from();
    fixture.set_lookback(30);
    assert_eq!(fixture.record(30)[0].reward_growth_recorded_from(), recent);
    assert!(fixture.record(30)[0].reward_growth_recorded_from() < recent);
    fixture.assert_growth_matches_native();
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EMissingRewardHistory, location = blast_sui::vault)]
fun quiet_rates_after_an_unresolved_gap_cannot_open_instant_minting() {
    let mut fixture = start_with_commission(vector[0, 5_000]);
    50u64.do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch_with_rewards(20);
    25u64.do!(|_| fixture.advance_epoch());
    fixture.record(30);
    fixture.recorded_growth();
    fixture.end();
}

/// The cap of fifteen pools, ten epochs a call. Daily calls then add one epoch each.
#[test]
fun fifteen_pools_record_in_three_batches_and_then_daily() {
    let max = constants::max_validators!();
    let mut fixture = start(max, max);
    35u64.do!(|i| fixture.advance_epoch_with_rewards(i % 7));
    3u64.do!(|_| assert_eq!(fixture.record(10).length(), 1));
    assert!(fixture.record(10).is_empty());
    fixture.assert_growth_matches_native();

    3u64.do!(|i| {
        fixture.advance_epoch_with_rewards(20 + i);
        assert_eq!(fixture.record(1).length(), 1);
        fixture.assert_growth_matches_native();
    });
    fixture.end();
}

/// A pool listed later joins from the next recorded epoch, with the entry before it as its base.
#[test]
fun a_newly_listed_pool_counts_from_the_next_epoch() {
    let mut fixture = start_listing_with_commission(vector[10_000, 0], 1);
    fixture.advance_epoch_with_rewards(20);
    fixture.record(30);
    // The only listed pool gives all its rewards to its validator.
    assert_eq!(fixture.recorded_growth(), 0);

    let added = fixture.pool_of(1);
    fixture.admit(added);
    assert!(fixture.record(30).is_empty());
    assert_eq!(fixture.recorded_growth(), 0);

    fixture.advance_epoch_with_rewards(20);
    fixture.record(1);
    assert!(fixture.recorded_growth() > 0);
    fixture.end();
}

/// Retiring before the keeper records the departure cannot erase the best posting.
#[test]
fun retirement_before_recording_keeps_the_same_peak() {
    check_retirement_peak(false);
}

#[test]
fun recovery_before_recording_keeps_the_same_peak() {
    check_retirement_peak(true);
}

/// Aggregation keeps the higher peak even when the lower-earning pool leaves last.
/// A longer lookback must see that peak until its original epoch ages out.
#[test]
fun retirement_preserves_unrecorded_older_peaks_and_expires_them() {
    let mut fixture = start_with_commission(vector[10_000, 0, 5_000]);
    let pools = fixture.pools();
    fixture.advance_epoch_with_rewards(20);
    9u64.do!(|_| fixture.advance_epoch());
    let expected = fixture.native_growth(30);
    assert!(expected > 0);
    fixture.set_lookback(7);
    fixture.record(7);
    fixture.remove(pools[1]);
    fixture.remove(pools[2]);
    fixture.set_lookback(30);
    fixture.record(30);
    assert_eq!(fixture.recorded_growth(), expected);
    91u64.do!(|_| fixture.advance_epoch());
    fixture.remove(pools[0]);
    fixture.record(30);
    assert_eq!(fixture.recorded_growth(), 0);
    fixture.end();
}

/// An unmeasurable gap may delay instant issuance but never pins a validator in the vault.
#[test]
#[expected_failure(abort_code = errors::EMissingRewardHistory, location = blast_sui::vault)]
fun retirement_with_an_unverified_baseline_keeps_instant_mints_closed() {
    let mut fixture = start_with_commission(vector[10_000, 0]);
    125u64.do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch_with_rewards(20);
    let best = fixture.pools()[1];
    fixture.remove(best);
    assert!(!fixture.pools().contains(&best));
    while (!fixture.record(30).is_empty()) {};
    fixture.recorded_growth();
    fixture.end();
}

/// A missed week resets a seven-epoch record. Extending it must still find a retired peak.
#[test]
fun retirement_keeps_a_recorded_peak_across_a_short_window_restart() {
    let mut fixture = start_with_commission(vector[10_000, 0]);
    fixture.advance_epoch_with_rewards(20);
    fixture.record(30);
    let peak = fixture.recorded_growth();
    assert!(peak > 0);
    let best = fixture.pools()[1];
    fixture.remove(best);
    fixture.set_lookback(7);
    9u64.do!(|_| fixture.advance_epoch());
    fixture.record(7);
    assert_eq!(fixture.recorded_growth(), 0);
    fixture.set_lookback(30);
    fixture.record(30);
    assert_eq!(fixture.recorded_growth(), peak);
    fixture.end();
}

/// Removing the best pool never lowers the charge before its postings leave the lookback.
#[test]
fun a_removed_pool_keeps_its_recorded_postings() {
    let mut fixture = start_with_commission(vector[10_000, 0]);
    fixture.advance_epoch_with_rewards(20);
    fixture.record(30);
    let growth = fixture.recorded_growth();
    assert!(growth > 0);

    let best = fixture.pools()[1];
    fixture.remove(best);
    fixture.advance_epoch_with_rewards(20);
    fixture.record(1);
    assert_eq!(fixture.recorded_growth(), growth);
    fixture.end();
}

/// A longer lookback extends the record instead of reading it again, so it cannot forget what a
/// removed pool posted inside the shorter one.
#[test]
fun a_longer_lookback_keeps_the_postings_of_a_removed_pool() {
    let mut fixture = start_with_commission(vector[10_000, 0]);
    40u64.do!(|_| fixture.advance_epoch());
    fixture.advance_epoch_with_rewards(20);
    fixture.record(30);
    let growth = fixture.recorded_growth();
    assert!(growth > 0);

    let best = fixture.pools()[1];
    fixture.remove(best);
    fixture.set_lookback(40);
    while (!fixture.record(10).is_empty()) {};
    assert_eq!(fixture.recorded_growth(), growth);
    fixture.end();
}

/// A posting too large for the scale is recorded as the largest growth. It blocks neither the
/// removal of the pool that posted it nor the record. The pool left charges full commission, so
/// its rate never grows and the peak can only come from the removed pool.
#[test]
fun a_posting_past_the_largest_growth_blocks_neither_removal_nor_the_record() {
    let mut fixture = start_with_commission(vector[10_000, 0]);
    let pools = fixture.pools();
    while (!fixture.record(30).is_empty()) {};
    fixture.advance_epoch_with_rewards(1_000_000);

    fixture.remove(pools[1]);
    assert_eq!(fixture.pools(), vector[pools[0]]);
    fixture.record(1);
    assert_eq!(fixture.recorded_growth(), std::u64::max_value!());
    fixture.end();
}

/// The capped growth is smaller than the posting it stands for, so it would price a deposit too low.
/// The estimate itself still fits, because little stake earns at the pool that remains.
#[test]
#[expected_failure(abort_code = errors::ERewardGrowthCapped, location = blast_sui::vault)]
fun a_capped_growth_closes_instant_mints() {
    let (mut fixture, pool) = start_with_capped_growth();
    fixture.mint_instant(pool);
    fixture.end();
}

#[test]
fun instant_mints_reopen_once_a_capped_growth_leaves_the_lookback() {
    let (mut fixture, pool) = start_with_capped_growth();
    fixture.set_lookback(7);
    7u64.do!(|_| fixture.advance_epoch());
    while (!fixture.record(30).is_empty()) {};
    assert!(fixture.recorded_growth() < std::u64::max_value!());
    fixture.mint_instant(pool);
    fixture.end();
}

/// A listed pool with no usable rate yet adds nothing and has no base for its next posting.
#[test]
fun a_pool_without_a_rate_does_not_stop_the_record() {
    let mut fixture = start_with_pending_rate_gap();
    while (!fixture.record(30).is_empty()) {};
    fixture.assert_growth_matches_native();
    3u64.do!(|_| {
        fixture.advance_epoch_with_rewards(20);
        assert_eq!(fixture.record(1).length(), 1);
        fixture.assert_growth_matches_native();
    });
    fixture.end();
}

/// A departed pool writes no more entries. It must not stop the record of the others.
#[test]
fun a_departed_pool_does_not_stop_the_record() {
    let mut fixture = start(5, 3);
    fixture.advance_epoch_with_rewards(20);
    fixture.record(30);
    fixture.depart(2);
    3u64.do!(|_| {
        fixture.advance_epoch_with_rewards(20);
        assert_eq!(fixture.record(1).length(), 1);
        assert!(fixture.recorded_growth() > 0);
    });
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_departed_withdrawal_before_its_membership_check() {
    let mut fixture = start(2, 2);
    let unlisted = object::id_from_address(@0xDEAD);
    fixture.version.set_version_for_testing(2);
    fixture.withdraw_departed(unlisted, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun redemption_waits_for_pending_rewards_found_during_safe_mode() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[0], 10 * MIST_PER_SUI);
    fixture.mint(pools[1], 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.advance_epoch_with_rewards(240);
    fixture.advance_epoch_safe_mode();
    fixture.redeem_blast(MIST_PER_SUI);
    fixture.end();
}

#[test]
fun redemption_settles_pending_principal_activated_at_the_final_rate() {
    let mut fixture = start_with_pending_rate_gap();
    let pool = fixture.pools()[1];
    // The sync and redemption together cover the gap. No rate followed activation.
    fixture.sync();
    let (net, custody) = fixture.redeem_blast(MIST_PER_SUI);
    assert_eq!(net, 999_800_000);
    assert_position(&custody.fun_position(pool), 0, 0, 0);
    fixture.end();
}

#[test]
fun redemption_after_retirement_pays_the_holder_their_share_of_settled_rewards_once() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    let (shares, _) = fixture.mint_blast(pools[1], 10 * MIST_PER_SUI);
    fixture.mint(pools[0], 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(240);
    fixture.sync();
    fixture.retire_departed(pools[0]);

    // Value the two equal share positions from the actual retirement balances.
    let (_, settled) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    let retained = 4 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!();
    let surplus = settled.fun_totals().pool_assets() - retained;
    assert!(surplus > 0);
    let backing = settled.blast_totals().pool_assets() + surplus;
    let expected_gross = backing / 2;
    let expected_fee = (expected_gross + 4_999) / 5_000;
    assert_eq!(shares, BOOTSTRAP);
    let (net, custody) = fixture.redeem_blast(shares);
    let swept = events::collect_one<events::FunYieldSwept>(0);
    let (_, _, yield_sui, _) = swept.fun_yield_swept_fields();
    assert_eq!(yield_sui, surplus);
    let redeemed = events::collect_one<events::BlastSuiRedeemed>(0);
    let (burned, gross, fee, paid, _) = redeemed.blast_sui_redeemed_fields();
    assert_eq!(burned, 10 * MIST_PER_SUI);
    assert_eq!(gross, expected_gross);
    assert_eq!(fee, expected_fee);
    assert_eq!(net, expected_gross - expected_fee);
    assert_eq!(paid, net);
    let (fun_custody, blast_custody, _, fun_supply, blast_supply) = custody.vault_custody_fields();
    assert_eq!(fun_supply, 4 * MIST_PER_SUI);
    assert_eq!(fun_custody.pool_assets(), fun_supply + constants::fun_rounding_reserve_mist!());
    assert_eq!(blast_supply, BOOTSTRAP);
    assert_eq!(blast_custody.pool_assets() + net, backing);
    let again = fixture.sync();
    assert!(events::collect<events::FunYieldSwept>().is_empty());
    assert_eq!(again, custody);
    fixture.end();
}

#[test]
fun an_idle_pool_beyond_the_rate_window_does_not_block_liquid_redemption() {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    let (shares, _) = fixture.mint_blast(pool, 4 * MIST_PER_SUI);
    fixture.remove(pool);
    fixture.admit(pool);
    (constants::rate_lookback_epochs!() + 1).do!(|_| fixture.advance_epoch_safe_mode());
    let (net, _) = fixture.redeem_blast(shares);
    assert!(net > 0);
    fixture.end();
}

#[test]
fun safe_mode_keeps_every_pool_at_its_cached_rate() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    fixture.advance_epoch();
    let before = fixture.sync();
    fixture.advance_epoch_safe_mode();

    let after = fixture.sync();
    assert_eq!(fixture.pools(), pools);
    pools.do!(|pool_id| assert_eq!(before.rate_of(pool_id), after.rate_of(pool_id)));

    fixture.end();
}

#[test]
fun one_departure_of_many_leaves_the_others_current() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    fixture.depart(1);
    fixture.advance_epoch();

    let custody = fixture.sync();
    assert_eq!(fixture.pools(), pools);
    let (rate_epoch, _, _) = custody.rate_of(pools[0]).exchange_rate_fields();
    let current_epoch;
    fixture.next_tx!(USER, |f| current_epoch = f.ctx!().epoch());
    assert_eq!(rate_epoch, current_epoch);

    fixture.end();
}

#[test]
fun every_listed_pool_departing_at_once_leaves_an_empty_solvent_vault() {
    let mut fixture = start(4, 3);
    let pools = fixture.pools();
    fixture.mint(pools[1], 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();

    fixture.depart(0);
    fixture.depart(1);
    fixture.depart(2);
    fixture.advance_epoch();
    pools.do_ref!(|id| fixture.retire_departed(*id));
    let custody = fixture.sync();

    assert!(custody.vault_custody_pools().is_empty());
    assert_eq!(events::collect<events::PoolUnwound>().length(), 0);
    fixture.redeem_fun(2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun address_reuse_allows_isolated_retirement_when_another_pool_has_an_entry() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.rejoin_at_same_address(1);

    fixture.sync();
    assert_eq!(fixture.pools(), pools);
    fixture.advance_epoch_safe_mode();
    fixture.sync();
    fixture.retire_departed(pools[1]);
    assert_eq!(fixture.pools(), vector[pools[0]]);

    fixture.end();
}

#[test]
fun address_reuse_retires_the_old_pool_when_the_new_pool_is_itself_listed() {
    let mut fixture = start(2, 1);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.rejoin_at_same_address(0);
    fixture.advance_epoch();
    let new_pool = fixture.pool_of(0);
    assert!(new_pool != pools[0]);

    fixture.admit(new_pool);
    fixture.retire_departed(pools[0]);
    fixture.sync();
    assert_eq!(fixture.pools(), vector[new_pool]);

    fixture.end();
}

#[test]
fun address_reuse_with_a_single_pool_leaves_it_stale_rather_than_retired() {
    let mut fixture = start(2, 1);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.rejoin_at_same_address(0);

    fixture.sync();
    assert_eq!(fixture.pools(), pools);

    fixture.end();
}

/// Genesis entries are present but zero, so a refresh read in that epoch sees a usable-less
/// table: the pool keeps its cached rate and stays listed.
#[test]
fun a_zero_entry_is_not_a_departure() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    let before = fixture.snapshot();

    fixture.next_tx!(USER, |f| {
        let mut genesis_ctx = tx_context::new_from_hint(USER, 7, 0, 0, 0);
        f.vault!().sync(&f.version, f.system!(), &mut genesis_ctx);
    });

    assert_eq!(fixture.pools(), pools);
    let after = fixture.snapshot();
    pools.do!(|pool_id| assert_eq!(before.rate_of(pool_id), after.rate_of(pool_id)));

    fixture.end();
}

// Claim

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_claim_waits_for_unsettled_fun_yield_at_a_departed_pool() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint(pools[1], 2 * MIST_PER_SUI);
    fixture.request(pools[0], 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(1_000);
    fixture.claim(0);
    fixture.end();
}

#[test]
fun retirement_settles_pending_rewards_before_a_healthy_claim() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.request(pools[1], 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(1_000);
    fixture.sync();
    fixture.retire_departed(pools[0]);
    let (_, after) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    let (_, recovered) = after.vault_custody_liquid();
    assert!(recovered > BOOTSTRAP);
    let (shares, _) = fixture.claim(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, _, contributed, _, _, _) = claimed.blast_sui_deposit_claimed_fields();
    assert_eq!(shares, math::blast_shares_out_down(contributed, recovered, BOOTSTRAP));
    fixture.end();
}

#[test]
fun healthy_claim_uses_departed_final_value_and_leaves_its_pending_stake_alone() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.mint(pools[0], 2 * MIST_PER_SUI);
    fixture.request(pools[1], 3 * MIST_PER_SUI);
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(1_000);
    let synced = fixture.sync();
    let (_, _, value) = synced.blast_position(pools[0]).position_custody_fields();
    assert!(value > BOOTSTRAP);
    fixture.advance_epoch();

    let (shares, custody) = fixture.claim(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, _, contributed, _, _, _) = claimed.blast_sui_deposit_claimed_fields();
    assert_eq!(shares, math::blast_shares_out_down(contributed, value, BOOTSTRAP));
    assert_eq!(custody.snapshot_of(pools[0]), synced.snapshot_of(pools[0]));
    assert_position(&custody.fun_position(pools[0]), 2 * MIST_PER_SUI, 0, 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun a_departed_pools_final_rate_cannot_activate_its_own_receipt() {
    let mut fixture = start(3, 2);
    let pool = fixture.pools()[1];
    fixture.request(pool, 2 * MIST_PER_SUI);
    fixture.depart(1);
    fixture.advance_epoch();
    fixture.claim(0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_claim_waits_for_unsettled_pending_rewards_at_a_departed_pool() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.request(pools[1], 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(1_000);
    fixture.claim(0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_claim_waits_for_a_departed_pools_unchecked_rate_gap() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();
    fixture.request(pools[1], 2 * MIST_PER_SUI);
    fixture.depart(0);
    fixture.advance_epoch_with_rewards(1_000);
    constants::rate_lookback_epochs!().do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch();
    fixture.claim(0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_claim_is_blocked_while_any_pool_is_stale() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    fixture.request(pools[1], 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.advance_epoch_safe_mode();
    fixture.claim(0);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun a_claim_is_blocked_by_a_stale_pool_holding_only_arrived_pending_stake() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    fixture.sync_with_idle_blast(2 * MIST_PER_SUI);
    fixture.request(pools[0], 2 * MIST_PER_SUI);
    fixture.advance_epoch_safe_mode();
    fixture.advance_epoch_safe_mode();
    fixture.claim(0);

    fixture.end();
}

#[test]
fun a_claim_values_stake_at_its_own_pools_rate() {
    let mut fixture = start_with_commission(vector[0, 5_000]);
    let pools = fixture.pools();
    fixture.mint_blast(pools[0], 50 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(1_000);
    fixture.advance_epoch_with_rewards(1_000);
    fixture.sync();

    fixture.request(pools[1], 3 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(1_000);
    fixture.claim(0);

    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, _, contributed, pool_tokens, _, custody) = claimed.blast_sui_deposit_claimed_fields();
    let (_, picked_sui, picked_tokens) = custody.rate_of(pools[1]).exchange_rate_fields();
    let (_, other_sui, other_tokens) = custody.rate_of(pools[0]).exchange_rate_fields();
    assert_eq!(contributed, math::sui_at_rate_down(pool_tokens, picked_sui, picked_tokens));
    assert!(contributed != math::sui_at_rate_down(pool_tokens, other_sui, other_tokens));

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun a_receipt_from_a_removed_pool_cannot_be_claimed() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    fixture.request(pools[1], 2 * MIST_PER_SUI);
    fixture.remove(pools[1]);
    fixture.advance_epoch();
    fixture.claim(0);

    fixture.end();
}

#[test]
fun a_receipt_from_a_removed_pool_can_still_be_cancelled() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    fixture.request(pools[1], 2 * MIST_PER_SUI);
    fixture.remove(pools[1]);
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        let receipt = f.runner.scenario_mut().take_from_sender<BlastSuiDepositReceipt>();
        let sui_out = receipt.cancel(f.system!(), f.ctx!());
        assert!(sui_out.value() >= 2 * MIST_PER_SUI);
        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

// Exit Order

#[test]
fun a_withdrawal_takes_pending_stake_from_a_departed_pool_last() {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint(pools[0], 2 * MIST_PER_SUI);
    fixture.mint(pools[1], 3 * MIST_PER_SUI);
    fixture.depart(1);
    fixture.advance_epoch();

    let custody = fixture.redeem_fun(MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[1]), 3 * MIST_PER_SUI, 0, 0);
    let custody = fixture.redeem_fun(4 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[1]), 0, 0, 0);
    assert_eq!(custody.fun_totals().pool_assets(), constants::fun_rounding_reserve_mist!());
    fixture.end();
}

#[test]
fun exits_draw_pending_stake_from_the_largest_position_first() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint(pools[0], 5 * MIST_PER_SUI);
    fixture.mint(pools[1], 7 * MIST_PER_SUI);
    fixture.mint(pools[2], 3 * MIST_PER_SUI);

    let custody = fixture.redeem_fun(2 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[0]), 5 * MIST_PER_SUI, 0, 0);
    assert_position(&custody.fun_position(pools[1]), 5 * MIST_PER_SUI + reserve, 0, 0);
    assert_position(&custody.fun_position(pools[2]), 3 * MIST_PER_SUI, 0, 0);

    fixture.end();
}

#[test]
fun an_exit_visits_pending_positions_in_order_of_principal() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint(pools[0], 5 * MIST_PER_SUI);
    fixture.mint(pools[1], 7 * MIST_PER_SUI);
    fixture.mint(pools[2], 3 * MIST_PER_SUI);

    let custody = fixture.redeem_fun(14 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[0]), 0, 0, 0);
    assert_position(&custody.fun_position(pools[1]), 0, 0, 0);
    assert_position(&custody.fun_position(pools[2]), MIST_PER_SUI + reserve, 0, 0);

    fixture.end();
}

#[test]
fun exits_redeem_active_stake_from_the_largest_position_first() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    fixture.mint_blast(pools[1], 8 * MIST_PER_SUI);
    fixture.advance_epoch();
    let before = fixture.sync();
    assert_position(&before.blast_position(pools[0]), 0, BOOTSTRAP, BOOTSTRAP);
    assert_position(&before.blast_position(pools[1]), 0, 8 * MIST_PER_SUI, 8 * MIST_PER_SUI);

    let (_, custody) = fixture.redeem_blast(MIST_PER_SUI);
    let (_, tokens_first, _) = custody.blast_position(pools[0]).position_custody_fields();
    assert!(tokens_first < BOOTSTRAP);
    assert_position(&custody.blast_position(pools[1]), 0, 8 * MIST_PER_SUI, 8 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun a_redemption_spans_every_position_breaking_ties_by_list_order() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    let per_pool = 12 * MIST_PER_SUI;
    fixture.request(pools[0], per_pool - BOOTSTRAP);
    fixture.request(pools[1], per_pool);
    fixture.request(pools[2], per_pool);
    fixture.advance_epoch();
    let (first, _) = fixture.claim(0);
    let (second, _) = fixture.claim(0);
    let (third, _) = fixture.claim(0);

    let (net, custody) = fixture.redeem_blast(first + second + third);
    assert!(net > 2 * per_pool);
    let kept = constants::min_active_stake_mist!();
    assert_position(&custody.blast_position(pools[0]), 0, kept, kept);
    assert_position(&custody.blast_position(pools[1]), 0, kept, kept);
    let (_, tokens_last, _) = custody.blast_position(pools[2]).position_custody_fields();
    assert!(tokens_last > 0);

    fixture.end();
}

// Fun Math

#[test]
fun one_mist_above_the_low_water_mark_keeps_every_active_position() {
    let mut fixture = start_with_active_fun(3);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water - 1);
    });
    let custody = fixture.sync();
    pools.do!(|pool_id| {
        let (_, tokens, _) = custody.fun_position(pool_id).position_custody_fields();
        assert!(tokens > 0);
    });

    fixture.end();
}

#[test]
fun the_low_water_mark_unwinds_every_active_position() {
    let mut fixture = start_with_active_fun(3);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water);
    });
    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    pools.do!(|pool_id| {
        let kept = constants::min_active_stake_mist!();
        let (_, tokens, active_sui) = custody.fun_position(pool_id).position_custody_fields();
        assert_eq!(tokens, kept);
        assert_eq!(active_sui, kept);
    });
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.end();
}

#[test]
fun a_redemption_across_every_position_at_the_cap_keeps_backing() {
    let max = constants::max_validators!();
    let mut fixture = start_with_active_fun(max);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();
    let supply = max * 5 * MIST_PER_SUI;

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water - 1);
    });
    let custody = fixture.redeem_fun(supply - MIST_PER_SUI);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert_eq!(fun_supply, MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);
    let drained = pools.count!(|pool_id| {
        let (_, _, active_sui) = custody.fun_position(*pool_id).position_custody_fields();
        active_sui <= constants::min_active_stake_mist!()
    });
    assert!(drained >= max - 1);
    fixture.redeem_fun(MIST_PER_SUI);

    fixture.end();
}

#[test]
fun isolated_retirement_at_the_validator_cap_keeps_exits_whole() {
    let max = constants::max_validators!();
    let mut fixture = start(max + 1, max);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();
    pools.do!(|pool_id| {
        fixture.mint(pool_id, 5 * MIST_PER_SUI);
    });
    fixture.advance_epoch();
    fixture.sync();
    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water - 1);
    });

    max.do!(|index| fixture.depart(index));
    fixture.advance_epoch();
    pools.do_ref!(|id| fixture.retire_departed(*id));
    let custody = fixture.sync();

    assert!(custody.vault_custody_pools().is_empty());
    assert_eq!(events::collect<events::PoolUnwound>().length(), 0);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert!(fun_custody.pool_assets() >= fun_supply);
    fixture.redeem_fun(max * 5 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun low_water_is_three_times_the_cap_times_the_native_margin() {
    assert_eq!(
        constants::fun_exit_low_water_mist!(),
        3 * constants::max_validators!() * constants::native_redemption_rounding_margin!(),
    );
}

#[test]
fun a_redemption_at_the_low_water_mark_never_breaks_backing_across_positions() {
    let mut fixture = start_with_active_fun(3);
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water - 1);
    });
    let custody = fixture.redeem_fun(14 * MIST_PER_SUI);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.end();
}

#[test]
fun healthy_positions_fund_a_redemption_before_isolated_retirement() {
    let mut fixture = start_with_active_fun(3);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water - 1);
    });
    fixture.depart(1);
    fixture.advance_epoch();

    let custody = fixture.redeem_fun(10 * MIST_PER_SUI);
    assert_eq!(fixture.pools(), pools);
    fixture.retire_departed(pools[1]);
    assert_eq!(fixture.pools(), vector[pools[0], pools[2]]);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.end();
}

#[test]
fun sweeping_across_pools_keeps_the_supply_plus_reserve_and_moves_only_yield() {
    let mut fixture = start_with_active_fun(3);
    let pools = fixture.pools();
    let reserve = constants::fun_rounding_reserve_mist!();

    fixture.advance_epoch_with_rewards(77);
    fixture.sync();

    let swept = events::collect_one<events::FunYieldSwept>(0);
    let (liquid_sui, active_sui, total_sui, custody) = swept.fun_yield_swept_fields();
    assert_eq!(total_sui, liquid_sui + active_sui);
    assert!(total_sui > 0);

    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let retained = fun_supply + reserve;
    assert!(fun_custody.pool_assets() >= retained);
    // Each pool can leave at most one rate unit of flooring behind.
    let mut residual_bound = 0;
    pools.do!(|pool_id| {
        let (_, rate_sui, rate_tokens) = custody.rate_of(pool_id).exchange_rate_fields();
        residual_bound = residual_bound + math::conversion_loss_bound_up(rate_sui, rate_tokens);
    });
    assert!(fun_custody.pool_assets() - retained <= residual_bound);

    fixture.end();
}

// Properties

/// Random operations across three pools, with churn, reconcile both ledgers and supplies.
#[test]
fun random_sequences_across_pools_reconcile_every_ledger_and_supply() {
    let mut fixture = start(8, 6);
    let spare = fixture.pool_of(7);
    let mut seed = 0x5EED_u64;
    let mut next_departure = 1;
    let mut reused = false;
    let mut safe_modes = 0u64;
    let mut fun_supply = 0;
    let mut blast_supply = BOOTSTRAP;
    let mut user_fun = 0;
    let mut user_blast = 0;

    48u64.do!(|_| {
        seed = next_random(seed);
        let pools = fixture.pools();
        let pick = pools[(seed >> 8) % pools.length()];
        let amount = MIST_PER_SUI / 2 + (seed >> 16) % (3 * MIST_PER_SUI);

        match ((seed >> 56) % 10) {
            0 => {
                fixture.mint(pick, amount);
                fun_supply = fun_supply + amount;
                user_fun = user_fun + amount;
            },
            1 => {
                if (user_fun > 0) {
                    let burned = user_fun.min(amount);
                    fixture.redeem_fun(burned);
                    fun_supply = fun_supply - burned;
                    user_fun = user_fun - burned;
                };
            },
            2 => {
                let (shares, _) = fixture.mint_blast(pick, MIST_PER_SUI + amount);
                blast_supply = blast_supply + shares;
                user_blast = user_blast + shares;
            },
            3 => {
                if (user_blast > 0) {
                    let burned = user_blast.min(amount);
                    fixture.redeem_blast(burned);
                    blast_supply = blast_supply - burned;
                    user_blast = user_blast - burned;
                };
            },
            4 => {
                fixture.next_tx!(USER, |f| {
                    f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(amount, f.ctx!()));
                });
            },
            5 => {
                fixture.advance_epoch_with_rewards((seed >> 20) % 200);
                fixture.sync();
            },
            6 => {
                if (next_departure < 5) {
                    let departed = fixture.pool_of(next_departure);
                    fixture.depart(next_departure);
                    next_departure = next_departure + 1;
                    fixture.advance_epoch();
                    fixture.retire_departed(departed);
                    fixture.sync();
                };
            },
            7 => {
                fixture.advance_epoch_safe_mode();
                fixture.sync();
                safe_modes = safe_modes + 1;
            },
            8 => {
                if (!reused && next_departure < 5) {
                    let old = fixture.pool_of(next_departure);
                    fixture.rejoin_at_same_address(next_departure);
                    fixture.retire_departed(old);
                    next_departure = next_departure + 1;
                    reused = true;
                    fixture.sync();
                };
            },
            _ => {
                // Removal and admission need a current rate, which a safe-mode epoch lacks.
                fixture.advance_epoch();
                if (fixture.pools().contains(&spare)) {
                    fixture.remove(spare);
                } else {
                    fixture.admit(spare);
                };
            },
        };

        fixture.next_tx!(USER, |f| {
            let custody = f.vault!().custody_for_testing();
            let (fun_custody, blast_custody, _, snapshot_fun, snapshot_blast) =
                custody.vault_custody_fields();
            assert_eq!(snapshot_fun, fun_supply);
            assert_eq!(snapshot_blast, blast_supply);
            assert_eq!(fun_custody.pool_assets(), f.vault!().fun_assets_for_testing());
            assert_eq!(blast_custody.pool_assets(), f.vault!().blast_assets_for_testing());
            assert!(fun_custody.pool_assets() >= fun_supply);
            assert!(blast_custody.pool_assets() >= blast_supply);
            assert_eq!(custody.vault_custody_pools().length(), f.vault!().pools_for_testing().length());
            assert_eq!(
                f.vault!().validators_for_testing().members().into_keys(),
                f.vault!().pools_for_testing(),
            );
        });
    });

    assert!(next_departure > 1);
    assert!(safe_modes > 0);
    assert!(reused);

    fixture.end();
}

// Events

#[test]
fun a_mint_records_its_pick_and_the_delegated_amount() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();

    fixture.next_tx!(USER, |f| {
        let fun_coin = f.vault!().mint_fun_sui(
            &f.version,
            f.system!(),
            pools[1],
            coin::mint_for_testing(3 * MIST_PER_SUI, f.ctx!()),
            f.ctx!(),
        );
        transfer::public_transfer(fun_coin, USER);
    });

    let minted = events::collect_one<events::FunSuiMinted>(0);
    let (pool_id, sui_in, delegated, custody) = minted.fun_sui_minted_fields();
    assert_eq!(pool_id, pools[1]);
    assert_eq!(sui_in, 3 * MIST_PER_SUI);
    assert_eq!(delegated, 3 * MIST_PER_SUI);
    assert_position(&custody.fun_position(pools[1]), 3 * MIST_PER_SUI, 0, 0);

    fixture.end();
}

#[test]
fun a_pool_unwound_event_records_the_pool_and_the_custody_after_it() {
    let mut fixture = start(2, 2);
    let pools = fixture.pools();
    fixture.advance_epoch();
    fixture.sync();

    fixture.remove(pools[0]);
    let unwound = events::collect_one<events::PoolUnwound>(0);
    let (pool_id, custody) = unwound.pool_unwound_fields();
    assert_eq!(pool_id, pools[0]);
    assert_eq!(custody.vault_custody_pools().length(), 1);
    let (_, blast_liquid) = custody.vault_custody_liquid();
    assert_eq!(blast_liquid, BOOTSTRAP - constants::native_redemption_rounding_margin!());

    fixture.end();
}

#[test]
fun event_replay_reconciles_per_pool_custody_and_both_supplies() {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    let mut fun_supply = 0;
    let mut blast_supply = BOOTSTRAP;

    fixture.mint(pools[0], 4 * MIST_PER_SUI);
    let minted = events::collect_one<events::FunSuiMinted>(0);
    let (_, sui_in, _, _) = minted.fun_sui_minted_fields();
    fun_supply = fun_supply + sui_in;

    fixture.request(pools[1], 6 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.claim(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, _, _, _, blast_out, _) = claimed.blast_sui_deposit_claimed_fields();
    blast_supply = blast_supply + blast_out;

    fixture.redeem_fun(MIST_PER_SUI);
    let redeemed = events::collect_one<events::FunSuiRedeemed>(0);
    let (fun_in, _) = redeemed.fun_sui_redeemed_fields();
    fun_supply = fun_supply - fun_in;

    fixture.redeem_blast(2 * MIST_PER_SUI);
    let redeemed = events::collect_one<events::BlastSuiRedeemed>(0);
    let (blast_in, _, _, _, last_snapshot) = redeemed.blast_sui_redeemed_fields();
    blast_supply = blast_supply - blast_in;

    let (fun_custody, blast_custody, _, snapshot_fun, snapshot_blast) =
        last_snapshot.vault_custody_fields();
    assert_eq!(snapshot_fun, fun_supply);
    assert_eq!(snapshot_blast, blast_supply);
    fixture.next_tx!(USER, |f| {
        assert_eq!(last_snapshot, f.vault!().custody_for_testing());
        assert_eq!(f.vault!().fun_supply_for_testing(), fun_supply);
        assert_eq!(f.vault!().blast_supply_for_testing(), blast_supply);
        assert_eq!(f.vault!().fun_assets_for_testing(), fun_custody.pool_assets());
        assert_eq!(f.vault!().blast_assets_for_testing(), blast_custody.pool_assets());
    });

    fixture.end();
}

#[test]
fun snapshots_replay_admission_departure_and_removal() {
    let mut fixture = start(4, 2);
    let pools = fixture.pools();
    let third = fixture.pool_of(2);
    fixture.mint(pools[1], 3 * MIST_PER_SUI);

    fixture.admit(third);
    let admitted = events::collect_one<events::VaultSynced>(0).vault_synced_custody();
    assert_eq!(admitted.vault_custody_pools().length(), 3);
    assert_eq!(admitted, fixture.snapshot());

    fixture.depart(1);
    fixture.advance_epoch();
    let synced = fixture.sync();
    assert_eq!(synced, fixture.snapshot());
    assert_position(&synced.fun_position(pools[1]), 3 * MIST_PER_SUI, 0, 0);
    assert!(events::collect<events::PoolUnwound>().is_empty());

    fixture.retire_departed(pools[1]);
    let unwound = events::collect_one<events::PoolUnwound>(0);
    let (departed, after_departure) = unwound.pool_unwound_fields();
    assert_eq!(departed, pools[1]);
    assert_eq!(after_departure.vault_custody_pools().length(), 2);
    assert_eq!(after_departure, fixture.snapshot());

    let removed = fixture.remove(third);
    let (removed_pool, after_removal) =
        events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    assert_eq!(removed_pool, third);
    assert_eq!(after_removal.vault_custody_pools().length(), 1);
    assert_eq!(removed, fixture.snapshot());

    fixture.end();
}

// Upgrade Seam

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_scheduling_before_the_cap_check() {
    let max = constants::max_validators!();
    let mut fixture = start(max + 1, max);
    let extra = fixture.pool_of(max);

    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().schedule_validator(&f.version, &validator_admin(), extra, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_application() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.next_tx!(USER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().apply_validator(&f.version, f.system!(), pool, &clock, f.ctx!());
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_cancellation() {
    let mut fixture = start(2, 1);
    let pool = fixture.pool_of(1);

    fixture.next_tx!(OWNER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().cancel_validator(&f.version, &cancel_admin(), pool);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_removal_before_its_membership_check() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);

    fixture.next_tx!(OWNER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().remove_validator(
            &f.version,
            &validator_admin(),
            f.system!(),
            unlisted,
            f.ctx!(),
        );
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_urgent_removal_before_its_membership_check() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);

    fixture.version.set_version_for_testing(2);
    fixture.remove_and_forfeit(unlisted);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_retirement_before_its_membership_check() {
    let mut fixture = start(2, 1);
    let unlisted = fixture.pool_of(1);

    fixture.version.set_version_for_testing(2);
    fixture.retire_departed(unlisted);

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_delay_scheduling() {
    let mut fixture = start(1, 1);

    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().schedule_validator_delay(&f.version, &validator_admin(), DELAY_MS, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_delay_application() {
    let mut fixture = start(1, 1);

    fixture.next_tx!(USER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().apply_validator_delay(&f.version, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_validator_delay_cancellation() {
    let mut fixture = start(1, 1);

    fixture.next_tx!(OWNER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().cancel_validator_delay(&f.version, &cancel_admin());
    });

    fixture.end();
}

// === Test Helpers ===

/// Runs `$fn` as one transaction with the shared vault and system state borrowed.
macro fun next_tx($fixture: &mut Fixture, $sender: address, $fn: |&mut Fixture|) {
    let fixture = $fixture;

    fixture.runner.set_sender($sender);
    fixture.system_state.fill(fixture.runner.scenario_mut().take_shared<SuiSystemState>());
    fixture.vault.fill(fixture.runner.scenario_mut().take_shared<Vault>());
    $fn(fixture);
    test_scenario::return_shared(fixture.vault.extract());
    test_scenario::return_shared(fixture.system_state.extract());
}

macro fun ctx($fixture: &mut Fixture): &mut TxContext {
    let fixture = $fixture;

    fixture.runner.ctx()
}

macro fun vault($fixture: &mut Fixture): &mut Vault {
    let fixture = $fixture;

    fixture.vault.borrow_mut()
}

macro fun system($fixture: &mut Fixture): &mut SuiSystemState {
    let fixture = $fixture;

    fixture.system_state.borrow_mut()
}

/// `validators` genesis validators with the first `members` listed, in an epoch with rates.
fun start(validators: u64, members: u64): Fixture {
    let builders = vector::tabulate!(validators, |_| {
        validator_builder::new().initial_stake(100)
    });

    start_from(builders, members)
}

/// The only listed pool holds stake on both ledgers. Its validator left and returned at the same
/// address with a new pool, and nobody touched the vault in between.
fun start_with_unseen_departure(): Fixture {
    let mut fixture = start(5, 1);
    let pool = fixture.pools()[0];
    fixture.mint_blast(pool, 10 * MIST_PER_SUI);
    fixture.mint(pool, 5 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.rejoin_at_same_address(0);

    fixture
}

/// The second pool has only pending stake. Its final rate is the activation rate,
/// but the first search stops one epoch short of proving that no later rate exists.
fun start_with_pending_rate_gap(): Fixture {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[0], 10 * MIST_PER_SUI);
    fixture.mint(pools[1], 4 * MIST_PER_SUI);
    fixture.depart(1);
    fixture.advance_epoch();
    constants::rate_lookback_epochs!().do!(|_| fixture.advance_epoch());
    fixture
}

/// Both ledgers hold active stake at the second pool, which earned a last reward and departed. The
/// first search finds that reward but stops short of the current epoch. Returns the live pool.
fun start_with_active_rate_gap(): (Fixture, ID) {
    let mut fixture = start(3, 2);
    let pools = fixture.pools();
    fixture.mint_blast(pools[1], 10 * MIST_PER_SUI);
    fixture.mint(pools[1], 4 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(240);
    (constants::rate_lookback_epochs!() + 1).do!(|_| fixture.advance_epoch());

    (fixture, pools[0])
}

/// Every other staker left the pool, which holds less than the last rewards claim of fun stake that
/// is half active and half in an activated receipt.
fun assert_short_pool_is_removable(safe_mode: bool) {
    let stake = 3_333_333_337;
    let mut fixture = start(3, 3);
    let pool = fixture.pools()[1];
    fixture.mint(pool, stake);
    fixture.advance_epoch_with_rewards(1_001);
    fixture.sync();
    fixture.mint(pool, stake);
    fixture.advance_epoch_with_rewards(1_001);
    let validator = fixture.runner.genesis_validator_addresses()[1];
    fixture.runner.set_sender(validator).unstake(0);
    while (fixture.runner.scenario_mut().has_most_recent_for_sender<StakedSui>()) {
        fixture.runner.unstake(0);
    };

    if (safe_mode) {
        fixture.advance_epoch_safe_mode();
        fixture.remove_and_forfeit(pool);
    } else {
        fixture.remove(pool);
    };
    assert!(!fixture.pools().contains(&pool));
    fixture.end();
}

/// USER holds 300 blastSUI over three pools. The second departed and every other staker left it,
/// so the framework holds a few MIST less than its last rewards claim.
fun start_with_stuck_departure(): (Fixture, ID) {
    let mut fixture = start(3, 3);
    let pools = fixture.pools();
    pools.do_ref!(|pool_id| fixture.request(*pool_id, 100 * MIST_PER_SUI));
    fixture.advance_epoch();
    pools.length().do!(|_| { fixture.claim(0); });
    fixture.mint(pools[1], 3_333_333_337);
    fixture.advance_epoch_with_rewards(1_001);
    fixture.sync();
    fixture.mint(pools[1], 3_333_333_337);
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(1_001);

    let validator = fixture.runner.genesis_validator_addresses()[1];
    fixture.runner.set_sender(validator).unstake(0);
    while (fixture.runner.scenario_mut().has_most_recent_for_sender<StakedSui>()) {
        fixture.runner.unstake(0);
    };

    (fixture, pools[1])
}

/// Every validator listed, each charging its given commission in basis points.
fun start_with_commission(commissions: vector<u64>): Fixture {
    let members = commissions.length();

    start_listing_with_commission(commissions, members)
}

/// The first `members` validators listed, each charging its given commission in basis points.
fun start_listing_with_commission(commissions: vector<u64>, members: u64): Fixture {
    let builders = commissions.map!(|commission| {
        validator_builder::new().initial_stake(100).commission_rate(commission)
    });

    start_from(builders, members)
}

/// `count` listed pools, each holding five SUI of activated fun stake.
fun start_with_active_fun(count: u64): Fixture {
    let mut fixture = start(count, count);
    let pools = fixture.pools();

    pools.do!(|pool_id| {
        fixture.mint(pool_id, 5 * MIST_PER_SUI);
    });
    fixture.advance_epoch();
    fixture.sync();

    fixture
}

/// A funSUI receipt at the second pool, an empty buffer, and a standby that covers part of it.
fun start_with_funded_standby(): (Fixture, vector<ID>, u64) {
    let mut fixture = start(4, 2);
    let pools = fixture.pools();
    let standby = constants::fun_exit_low_water_mist!() / 2;
    fixture.mint(pools[1], 40 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(constants::fun_rounding_reserve_mist!());
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(standby, f.ctx!()));
    });

    (fixture, pools, standby)
}

fun assert_standby_survives_a_sweep(mut fixture: Fixture, standby: u64) {
    let custody = fixture.sync();
    assert_eq!(events::collect<events::FunYieldSwept>().length(), 1);
    assert_eq!(custody.fun_standby_sui(), standby);
    fixture.end();
}

/// Retirement writes off the few tokens left at the departed pool, with no buffer to absorb it.
fun start_with_dust_and_spent_fun_buffer(shortfall: u64): (Fixture, ID) {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(77);
    let (_, tokens, _) = fixture.sync().fun_position(pool).position_custody_fields();
    fixture.withdraw_departed(pool, tokens - 10);
    fixture.spend_fun_buffer(shortfall);

    (fixture, pool)
}

/// Three pools with active fun stake at a rate above one, the second departed. Fun custody holds
/// exactly the funSUI supply less `shortfall`.
fun start_departed_with_spent_fun_buffer(shortfall: u64): (Fixture, ID) {
    let mut fixture = start_with_active_fun(3);
    let pool = fixture.pools()[1];
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(77);
    fixture.sync();
    fixture.spend_fun_buffer(shortfall);

    (fixture, pool)
}

/// Leaves fun custody with the funSUI supply less `shortfall`. The deposit is below the delegation
/// minimum, so it stays liquid and the shortfall can come out of it.
fun spend_fun_buffer(self: &mut Fixture, shortfall: u64) {
    let live = self.pools()[0];
    let (_, custody) = self.mint(live, MIST_PER_SUI / 2);
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    let buffer = custody.fun_totals().pool_assets() - supply;
    self.next_tx!(USER, |f| {
        f.vault!().simulate_native_loss_for_testing(buffer + shortfall);
    });
}

fun start_from(builders: vector<ValidatorBuilder>, members: u64): Fixture {
    let mut runner = test_runner::new().validators(builders).build();
    runner.scenario_mut().create_system_objects();
    runner.advance_runner_epoch();
    let version = blast_sui_package::version_for_testing(runner.ctx());
    let first = runner.genesis_validator_addresses()[0];

    runner.set_sender(OWNER);
    let mut system_state = runner.scenario_mut().take_shared<SuiSystemState>();
    let pool_id = system_state.validator_staking_pool_id(first);
    let (fun_cap, fun_metadata_cap) = fun_sui::new_for_testing(runner.ctx());
    let (blast_cap, blast_metadata_cap) = blast_coin::new_for_testing(runner.ctx());
    let mut display_registry = runner.scenario_mut().take_shared<DisplayRegistry>();
    let clock = clock::create_for_testing(runner.ctx());
    let seed = coin::mint_for_testing(
        BOOTSTRAP + constants::fun_rounding_reserve_mist!() + constants::blast_rounding_reserve_mist!(),
        runner.ctx(),
    );
    vault::create(
        &version,
        &mut system_state,
        &mut display_registry,
        fun_cap,
        blast_cap,
        fun_metadata_cap,
        blast_metadata_cap,
        seed,
        pool_id,
        &clock,
        runner.ctx(),
    );
    clock.destroy_for_testing();
    test_scenario::return_shared(display_registry);
    test_scenario::return_shared(system_state);
    runner.set_sender(OWNER);

    let mut fixture = Fixture {
        runner,
        version,
        vault: option::none(),
        system_state: option::none(),
    };
    (members - 1).do!(|index| {
        let pool_id = fixture.pool_of(index + 1);
        fixture.admit(pool_id);
    });

    fixture
}

fun end(self: Fixture) {
    let Fixture { runner, version, vault, system_state } = self;

    destroy(version);
    vault.destroy_none();
    system_state.destroy_none();
    runner.finish();
}

/// The listed pools, in list order.
fun pools(self: &mut Fixture): vector<ID> {
    let pools;
    self.next_tx!(USER, |f| pools = f.vault!().pools_for_testing());
    pools
}

/// The current pool of the genesis validator at `index`.
fun pool_of(self: &mut Fixture, index: u64): ID {
    let pool_id;
    self.next_tx!(USER, |f| {
        let validator = f.runner.genesis_validator_addresses()[index];
        pool_id = f.system!().validator_staking_pool_id(validator);
    });
    pool_id
}

fun snapshot(self: &mut Fixture): events::VaultCustody {
    let custody;
    self.next_tx!(USER, |f| custody = f.vault!().custody_for_testing());
    custody
}

/// Schedules `pool_id` at time zero; a zero applied delay makes it ready at once.
fun schedule(self: &mut Fixture, pool_id: ID) {
    self.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_validator(&f.version, &validator_admin(), pool_id, &clock);
        clock.destroy_for_testing();
    });
}

fun apply(self: &mut Fixture, pool_id: ID) {
    self.apply_at(pool_id, 0);
}

/// USER applies the admission at `now_ms`: application is permissionless.
fun apply_at(self: &mut Fixture, pool_id: ID, now_ms: u64) {
    self.next_tx!(USER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        clock.set_for_testing(now_ms);
        f.vault!().apply_validator(&f.version, f.system!(), pool_id, &clock, f.ctx!());
        clock.destroy_for_testing();
    });
}

fun admit(self: &mut Fixture, pool_id: ID) {
    self.schedule(pool_id);
    self.apply(pool_id);
}

/// `ValidatorAdmin` removes `pool_id` and returns the final snapshot.
fun remove(self: &mut Fixture, pool_id: ID): events::VaultCustody {
    self.next_tx!(OWNER, |f| {
        f.vault!().remove_validator(
            &f.version,
            &validator_admin(),
            f.system!(),
            pool_id,
            f.ctx!(),
        );
    });

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

/// The blast backing once the only pool is removed, in safe mode or after the next epoch change.
fun backing_after_safe_mode_removal(urgent: bool): u64 {
    let mut fixture = start(2, 1);
    let pool = fixture.pools()[0];
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_safe_mode();
    let custody = if (urgent) {
        fixture.remove_and_forfeit(pool)
    } else {
        fixture.advance_epoch_with_rewards(1_000);
        fixture.remove(pool)
    };
    fixture.end();

    custody.blast_totals().pool_assets()
}

/// `EmergencyRemovalAdmin` removes `pool_id` whatever it forfeits and returns the final snapshot.
fun remove_and_forfeit(self: &mut Fixture, pool_id: ID): events::VaultCustody {
    self.next_tx!(OWNER, |f| {
        f.vault!().remove_validator_and_forfeit_rewards(
            &f.version, &blast_acl::witness_for_testing<EmergencyRemovalAdmin>(), f.system!(),
            pool_id, f.ctx!(),
        );
    });

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

fun recover(self: &mut Fixture, id: ID, limit: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        f.vault!().recover_departed_validator(&f.version, f.system!(), id, limit, f.ctx!());
    });

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

fun retire_departed(self: &mut Fixture, id: ID) {
    self.next_tx!(USER, |f| {
        f.vault!().retire_departed_validator(&f.version, f.system!(), id, f.ctx!());
    });
}

/// Anyone withdraws up to `pool_tokens` per ledger from a departed pool.
/// The smallest partial recovery allowed: half of the larger active position, rounded up.
fun half_of(self: &mut Fixture, pool: ID): u64 {
    let custody = self.snapshot();
    let (_, fun_tokens, _) = custody.fun_position(pool).position_custody_fields();
    let (_, blast_tokens, _) = custody.blast_position(pool).position_custody_fields();

    let tokens = fun_tokens.max(blast_tokens);

    tokens - tokens / 2
}

/// One token past half, which loses a MIST to native rounding at the spent-buffer fixture's rate.
fun withdraw_with_rounding_loss(self: &mut Fixture, pool: ID) {
    let half = self.half_of(pool);
    self.withdraw_departed(pool, half + 1);
}

fun withdraw_half(self: &mut Fixture, pool: ID) {
    let half = self.half_of(pool);
    self.withdraw_departed(pool, half);
}

fun withdraw_departed(self: &mut Fixture, id: ID, pool_tokens: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        f.vault!().withdraw_departed_stake(&f.version, f.system!(), id, pool_tokens, f.ctx!());
    });

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

/// Anyone proves with `witness` that `id` departed.
fun record_departure(self: &mut Fixture, id: ID, witness: ID): events::VaultCustody {
    self.next_tx!(USER, |f| {
        f.vault!().record_departure(&f.version, f.system!(), id, witness, f.ctx!());
    });

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

/// The genesis validator at `index` requests removal, effective at the next epoch change.
fun depart(self: &mut Fixture, index: u64) {
    let validator = self.runner.genesis_validator_addresses()[index];
    self.runner.set_sender(validator);
    self.runner.remove_validator();
}

/// Removes the genesis validator at `index`, then returns its address with a fresh pool.
fun rejoin_at_same_address(self: &mut Fixture, index: u64) {
    self.depart(index);
    self.advance_epoch();
    self.rejoin_departed(index);
}

/// Returns a departed genesis validator's address with a fresh pool.
fun rejoin_departed(self: &mut Fixture, index: u64) {
    let validator = self.runner.genesis_validator_addresses()[index];
    self.runner.set_sender(validator);
    let replacement = validator_builder::preset(0).sui_address(validator).build(self.runner.ctx());
    self.runner.add_validator_candidate(replacement);
    self.runner.set_sender(USER).stake_with(validator, 100);
    self.runner.set_sender(validator).add_validator();
    self.advance_epoch();
}

fun advance_epoch(self: &mut Fixture) {
    self.runner.advance_runner_epoch();
}

fun advance_epoch_with_rewards(self: &mut Fixture, computation_charge: u64) {
    let options = self.runner.advance_epoch_opts().computation_charge(computation_charge);
    self.runner.advance_epoch(option::some(options)).destroy_for_testing();
}

fun advance_epoch_safe_mode(self: &mut Fixture) {
    self.runner.advance_epoch_safe_mode();
}

/// USER makes the keeper's call for at most `max_epochs` epochs.
fun record(self: &mut Fixture, max_epochs: u64): vector<events::RewardGrowthRecorded> {
    self.next_tx!(USER, |f| {
        f.vault!().record_reward_growth(&f.version, f.system!(), max_epochs, f.ctx!());
    });

    events::collect()
}

/// A removed pool posted more than the largest growth, and the pool left charges full commission.
fun start_with_capped_growth(): (Fixture, ID) {
    let mut fixture = start_with_commission(vector[10_000, 0]);
    let pools = fixture.pools();
    while (!fixture.record(30).is_empty()) {};
    fixture.advance_epoch_with_rewards(1_000_000);
    fixture.remove(pools[1]);
    fixture.record(1);

    (fixture, pools[0])
}

fun mint_instant(self: &mut Fixture, pool: ID) {
    self.next_tx!(USER, |f| {
        let sui = coin::mint_for_testing(MIST_PER_SUI, f.ctx!());
        destroy(f.vault!().mint_blast_sui_instant(&f.version, f.system!(), pool, sui, 0, f.ctx!()));
    });
}

/// The growth an instant deposit would use in this epoch.
fun recorded_growth(self: &mut Fixture): u64 {
    let growth;
    self.next_tx!(USER, |f| {
        let epoch = f.ctx!().epoch();
        growth = f.vault!().recorded_reward_growth_for_testing(epoch);
    });

    growth
}

fun assert_growth_matches_native(self: &mut Fixture) {
    self.assert_growth_over_matches_native(constants::default_reward_lookback_epochs!());
}

/// Recomputes the largest posting from every entry of every listed pool, from epoch zero, so a
/// safe-mode gap before the lookback is measured from the entry before the gap.
fun assert_growth_over_matches_native(self: &mut Fixture, lookback: u64) {
    let expected = self.native_growth(lookback);
    assert_eq!(self.recorded_growth(), expected);
}

fun check_retirement_peak(recover: bool) {
    let mut fixture = start_with_commission(vector[10_000, 0, 10_000]);
    let best = fixture.pools()[1];
    fixture.record(30);
    fixture.depart(1);
    fixture.advance_epoch_with_rewards(20);
    let expected = fixture.native_growth(30);
    assert!(expected > 0);
    if (recover) {
        fixture.recover(best, std::u64::max_value!());
    } else fixture.retire_departed(best);
    assert!(!fixture.pools().contains(&best));
    fixture.record(30);
    assert_eq!(fixture.recorded_growth(), expected);
    fixture.end();
}

fun native_growth(self: &mut Fixture, lookback: u64): u64 {
    let pools = self.pools();
    let mut largest: u64 = 0;
    self.next_tx!(USER, |f| {
        let now = f.ctx!().epoch();
        pools.do!(|pool_id| {
            let rates = f.system!().pool_exchange_rates(&pool_id);
            let mut earlier = option::none<u64>();
            now.do_eq!(|epoch| {
                if (rates.contains(epoch) && rates[epoch].sui_amount() > 0) {
                    earlier.do!(|base| if (epoch + lookback > now) {
                        largest = largest.max(math::reward_growth_up(
                            rates[base].sui_amount(),
                            rates[base].pool_token_amount(),
                            rates[epoch].sui_amount(),
                            rates[epoch].pool_token_amount(),
                        ));
                    });
                    earlier = option::some(epoch);
                };
            });
        });
    });
    largest
}

/// Applies the default instant terms with another lookback.
fun set_lookback(self: &mut Fixture, reward_lookback_epochs: u64) {
    self.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(
            &f.version, &fee_admin(), 20, 1_000, 10_500, reward_lookback_epochs, &clock,
        );
        clock.set_for_testing(DELAY_MS);
        f.vault!().apply_instant_terms(&f.version, &clock);
        clock.destroy_for_testing();
    });
}

fun set_validator_delay(self: &mut Fixture, delay_ms: u64) {
    self.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_validator_delay(&f.version, &validator_admin(), delay_ms, &clock);
        f.vault!().apply_validator_delay(&f.version, &clock);
        clock.destroy_for_testing();
    });
}

fun unpause(self: &mut Fixture) {
    self.next_tx!(OWNER, |f| {
        let package_admin = blast_sui_package::package_admin_for_testing(f.ctx!());
        let pause_admin = blast_acl::witness_for_testing<PauseAdmin<BLAST_SUI_PACKAGE>>();
        let admin = blast_acl::witness_for_testing<UnpauseAdmin<BLAST_SUI_PACKAGE>>();
        let bit = constants::fun_mint_pause_bit!();
        package_admin::pause(&mut f.version, &pause_admin, bit);
        f.vault!().unpause(&mut f.version, &admin, &package_admin, bit);
        destroy(package_admin);
    });
}

fun validator_admin(): AdminWitness<ValidatorAdmin> {
    blast_acl::witness_for_testing()
}

fun fee_admin(): AdminWitness<FeeAdmin> {
    blast_acl::witness_for_testing()
}

fun cancel_admin(): AdminWitness<CancelAdmin> {
    blast_acl::witness_for_testing()
}

/// USER mints funSUI picking `pool_id`; returns `(delegated, custody)`.
fun mint(self: &mut Fixture, pool_id: ID, amount: u64): (u64, events::VaultCustody) {
    self.next_tx!(USER, |f| {
        let fun_coin = f.vault!().mint_fun_sui(
            &f.version,
            f.system!(),
            pool_id,
            coin::mint_for_testing(amount, f.ctx!()),
            f.ctx!(),
        );
        transfer::public_transfer(fun_coin, USER);
    });

    let minted = events::collect_one<events::FunSuiMinted>(0);
    let (_, _, delegated, custody) = minted.fun_sui_minted_fields();
    (delegated, custody)
}

/// USER delegates to `pool_id` and keeps the receipt.
fun request(self: &mut Fixture, pool_id: ID, amount: u64) {
    self.next_tx!(USER, |f| {
        let receipt = f.vault!().request_blast_sui(
            &f.version,
            f.system!(),
            pool_id,
            coin::mint_for_testing(amount, f.ctx!()),
            f.ctx!(),
        );
        receipt.keep(f.ctx!());
    });
}

/// USER claims its most recent receipt; returns `(shares, custody)`.
fun claim(self: &mut Fixture, min_blast_out: u64): (u64, events::VaultCustody) {
    let shares;
    self.next_tx!(USER, |f| {
        let receipt = f.runner.scenario_mut().take_from_sender<BlastSuiDepositReceipt>();
        let blast_coin = f.vault!().claim_blast_sui(
            &f.version,
            f.system!(),
            receipt,
            min_blast_out,
            f.ctx!(),
        );
        shares = blast_coin.value();
        transfer::public_transfer(blast_coin, USER);
    });

    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, _, _, _, _, custody) = claimed.blast_sui_deposit_claimed_fields();
    (shares, custody)
}

fun mint_blast(self: &mut Fixture, pool_id: ID, amount: u64): (u64, events::VaultCustody) {
    self.request(pool_id, amount);
    self.advance_epoch();
    self.claim(0)
}

/// Seed idle proceeds and let sync select the eligible destinations.
fun sync_with_idle_blast(self: &mut Fixture, amount: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        f.vault!().add_blast_layers_for_testing(
            f.system!(),
            coin::zero(f.ctx!()),
            coin::mint_for_testing(amount, f.ctx!()),
            f.ctx!(),
        );
    });
    self.sync()
}

/// USER redeems `amount` funSUI across its received coins, merged first.
fun redeem_fun(self: &mut Fixture, amount: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        let mut fun_coin = f.merged_coin<FUN_SUI>();
        let redeem_coin = fun_coin.split(amount, f.ctx!());
        let sui_out = f.vault!().redeem_fun_sui(&f.version, f.system!(), redeem_coin, f.ctx!());

        assert_eq!(sui_out.value(), amount);
        return_or_destroy_zero(fun_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    let redeemed = events::collect_one<events::FunSuiRedeemed>(0);
    let (_, custody) = redeemed.fun_sui_redeemed_fields();
    custody
}

/// Applies a zero redemption fee after its delay.
fun waive_redeem_fee(self: &mut Fixture) {
    self.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        let admin = blast_acl::witness_for_testing<FeeAdmin>();
        let delay_ms = f.vault!().redeem_fee_delay_ms_for_testing();
        f.vault!().schedule_redeem_fee(&f.version, &admin, 0, delay_ms, &clock);
        clock.set_for_testing(delay_ms);
        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();
    });
}

/// USER redeems `shares` blastSUI across its received coins, merged first.
fun redeem_blast(self: &mut Fixture, shares: u64): (u64, events::VaultCustody) {
    let net;
    self.next_tx!(USER, |f| {
        let mut blast_coin = f.merged_coin<BLAST_SUI>();
        let redeem_coin = blast_coin.split(shares, f.ctx!());
        let sui_out = f.vault!().redeem_blast_sui(
            &f.version,
            f.system!(),
            redeem_coin,
            0,
            f.ctx!(),
        );
        net = sui_out.value();

        return_or_destroy_zero(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    let redeemed = events::collect_one<events::BlastSuiRedeemed>(0);
    let (_, _, _, _, custody) = redeemed.blast_sui_redeemed_fields();
    (net, custody)
}

fun sync(self: &mut Fixture): events::VaultCustody {
    self.next_tx!(USER, |f| f.vault!().sync(&f.version, f.system!(), f.ctx!()));

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

/// Takes every coin of `CoinType` the sender owns and merges them into one.
fun merged_coin<CoinType>(self: &mut Fixture): Coin<CoinType> {
    let scenario = self.runner.scenario_mut();
    let mut merged = scenario.take_from_sender<Coin<CoinType>>();
    while (scenario.has_most_recent_for_sender<Coin<CoinType>>()) {
        merged.join(scenario.take_from_sender<Coin<CoinType>>());
    };

    merged
}

fun advance_runner_epoch(runner: &mut TestRunner) {
    runner.advance_epoch(option::none()).destroy_for_testing();
}

/// Deterministic 64-bit linear congruential step for the seeded sequence test.
fun next_random(seed: u64): u64 {
    (((seed as u128) * 6364136223846793005 + 1442695040888963407) % 18446744073709551616) as u64
}

fun return_or_destroy_zero<T>(coin: Coin<T>, recipient: address) {
    if (coin.value() == 0) {
        coin.destroy_zero();
    } else {
        transfer::public_transfer(coin, recipient);
    };
}

/// The snapshot of `pool_id` in `custody`.
fun snapshot_of(custody: &events::VaultCustody, pool_id: ID): events::PoolSnapshot {
    let pools = custody.vault_custody_pools();
    let index = pools.find_index!(|snapshot| {
        let (id, _, _, _) = snapshot.pool_snapshot_fields();
        id == pool_id
    });

    pools[index.destroy_some()]
}

fun fun_position(custody: &events::VaultCustody, pool_id: ID): events::PositionCustody {
    let (_, _, fun_position, _) = custody.snapshot_of(pool_id).pool_snapshot_fields();

    fun_position
}

fun blast_position(custody: &events::VaultCustody, pool_id: ID): events::PositionCustody {
    let (_, _, _, blast_position) = custody.snapshot_of(pool_id).pool_snapshot_fields();

    blast_position
}

fun rate_of(custody: &events::VaultCustody, pool_id: ID): events::ExchangeRate {
    let (_, rate, _, _) = custody.snapshot_of(pool_id).pool_snapshot_fields();

    rate
}

fun assert_position(
    position: &events::PositionCustody,
    pending: u64,
    tokens: u64,
    active_sui: u64,
) {
    let (actual_pending, actual_tokens, actual_active_sui) = position.position_custody_fields();
    assert_eq!(actual_pending, pending);
    assert_eq!(actual_tokens, tokens);
    assert_eq!(actual_active_sui, active_sui);
}

// === Imports ===

use blast_admin::{
    blast_acl::{Self, AdminWitness},
    package_admin::{Self, PauseAdmin, UnpauseAdmin},
    package_version::PackageVersion,
};

use blast_sui::{
    blast_sui::{Self as blast_coin, BLAST_SUI},
    blast_sui_domain::{CancelAdmin, EmergencyRemovalAdmin, FeeAdmin, ValidatorAdmin},
    blast_sui_package::{Self, BLAST_SUI_PACKAGE},
    constants,
    deposit_receipt::BlastSuiDepositReceipt,
    errors,
    events,
    fun_sui::{Self, FUN_SUI},
    math,
    vault::{Self, Vault},
};

use std::unit_test::{assert_eq, destroy};

use sui::{clock, coin::{Self, Coin}, display_registry::DisplayRegistry, test_scenario};

use sui_system::{
    staking_pool::StakedSui,
    sui_system::SuiSystemState,
    test_runner::{Self, TestRunner},
    validator_builder::{Self, ValidatorBuilder},
};

use fun advance_runner_epoch as TestRunner.advance_runner_epoch;

use fun snapshot_of as events::VaultCustody.snapshot_of;

use fun fun_position as events::VaultCustody.fun_position;

use fun blast_position as events::VaultCustody.blast_position;

use fun rate_of as events::VaultCustody.rate_of;
