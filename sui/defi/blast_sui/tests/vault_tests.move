// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::vault_tests;

// === Constants ===

const OWNER: address = @0xAD;

/// One transparent pixel.
const INLINE_PNG: vector<u8> = b"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII=";

const USER: address = @0xA11CE;

/// OTW initialization sends the currencies here before registry finalization.
const COIN_REGISTRY: address = @0xc;

/// Holder of the seed shares `vault::create` locks forever.
const ZERO_ADDRESS: address = @0x0;

const MIST_PER_SUI: u64 = 1_000_000_000;

/// OWNER's blast bootstrap: locked blastSUI supply and its permanent backing.
const BOOTSTRAP: u64 = 10 * MIST_PER_SUI;

/// Enough backing with `DEPOSIT` for a ten-SUI instant limit.
const DEEP_BOOTSTRAP: u64 = 92 * MIST_PER_SUI;

/// Computation charge, in SUI, that a rewarded vault's epochs post.
const EPOCH_REWARD: u64 = 2;

/// USER's ordinary blast deposit: the only redeemable shares in a funded vault.
const DEPOSIT: u64 = 8 * MIST_PER_SUI;

/// The initial 48-hour delay for redemption-fee changes.
const DELAY_MS: u64 = 172_800_000;

// === Test-Only Types ===

/// Native system with two genesis validators and no vault yet; exercises `vault::create`.
public struct CreateFixture {
    runner: TestRunner,
    version: PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: Option<SuiSystemState>,
}

/// Live vault bound to the second genesis validator with OWNER's bootstrap shares locked at `@0x0`.
///
/// `start_vault` holds only that locked supply; `start_vault_with_deposit`
/// adds USER's redeemable `DEPOSIT` shares. `next_tx!` borrows the shared
/// vault and system state for exactly one transaction.
public struct VaultFixture {
    runner: TestRunner,
    version: PackageVersion<BLAST_SUI_PACKAGE>,
    vault: Option<Vault>,
    system_state: Option<SuiSystemState>,
}

// === Tests ===

// Creation Tests

#[test]
fun create_funds_both_reserves_and_stakes_only_the_blast_bootstrap() {
    let mut fixture = start_create();
    let validator = fixture.validator();
    let reserve = constants::fun_rounding_reserve_mist!();
    let created;

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        created = f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    let mut fixture = fixture.into_vault_fixture();

    fixture.next_tx!(OWNER, |f| {
        let (
            vault_id,
            emitted_validator,
            emitted_pool_id,
            fun_reserve_sui,
            bootstrap_sui,
            locked_blast_sui,
            fee,
            custody,
        ) = created.vault_created_fields();
        assert_eq!(vault_id, object::id(f.vault!()));
        assert_eq!(emitted_validator, validator);
        assert_eq!(emitted_pool_id, f.vault!().pool_id_for_testing());
        assert_eq!(emitted_pool_id, f.system!().validator_staking_pool_id(validator));
        assert_eq!(fun_reserve_sui, reserve);
        assert_eq!(custody.blast_reserve_sui(), 10 * MIST_PER_SUI);
        assert_eq!(bootstrap_sui, BOOTSTRAP);
        assert_eq!(locked_blast_sui, BOOTSTRAP);
        assert_eq!(fee, constants::default_redeem_fee_bps!());
        assert_eq!(fee, f.vault!().redeem_fee_bps_for_testing());
        assert_custody_matches(&custody, f.vault!());

        let (fun_custody, blast_custody, rate, fun_supply, blast_supply) =
            custody.vault_custody_fields();
        assert_pool(&fun_custody, reserve, 0, 0, 0);
        assert_pool(&blast_custody, 0, BOOTSTRAP, 0, 0);
        assert_eq!(fun_supply, 0);
        assert_eq!(blast_supply, BOOTSTRAP);
        assert!(!f.vault!().pools_for_testing().is_empty());

        // The cache holds the current epoch's native entry, field for field.
        let (rate_epoch, rate_sui, rate_pool_tokens) = rate.exchange_rate_fields();
        let pool_rate = f.system!().pool_exchange_rates(&emitted_pool_id)[1];
        assert_eq!(rate_epoch, 1);
        assert_eq!(rate_sui, pool_rate.sui_amount());
        assert_eq!(rate_pool_tokens, pool_rate.pool_token_amount());
    });

    fixture.end();
}

/// `create` returns nothing: the whole seed coin lands at `@0x0`, never with the owner.
#[test]
fun create_returns_no_seed_coin_and_locks_every_bootstrap_share_at_the_zero_address() {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    let mut fixture = fixture.into_vault_fixture();

    fixture.next_tx!(OWNER, |f| {
        assert!(!has_blast_coin(OWNER));
        assert!(!has_blast_coin(USER));
        assert_eq!(f.locked_blast_sui(), BOOTSTRAP);
        assert_eq!(f.vault!().blast_supply_for_testing(), BOOTSTRAP);
    });

    fixture.end();
}

/// Both metadata caps and the display cap become children of the vault, and the fee opens
/// at its default with a 48-hour delay.
#[test]
fun create_seals_every_package_capability_and_sets_the_initial_fee_delay() {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    let mut created_events = event::events_by_type<DelayedCreated<RedeemFeeKey, u64>>();
    assert_eq!(created_events.length(), 1);
    let (parent, _, fee, delay_ms) = created_events.pop_back().delayed_created_fields();

    let mut fixture = fixture.into_vault_fixture();

    fixture.next_tx!(OWNER, |f| {
        assert!(f.vault!().has_capability_for_testing<MetadataCap<FUN_SUI>>());
        assert!(f.vault!().has_capability_for_testing<MetadataCap<BLAST_SUI>>());
        assert!(f.vault!().has_capability_for_testing<DisplayCap<BlastSuiDepositReceipt>>());
        assert_eq!(parent, object::id(f.vault!()));
        assert_eq!(fee, constants::default_redeem_fee_bps!());
        assert_eq!(delay_ms, DELAY_MS);
        assert_eq!(f.vault!().redeem_fee_delay_ms_for_testing(), DELAY_MS);
    });

    fixture.end();
}

/// The seed must fund both reserves and still leave a one-SUI blast bootstrap.
#[test]
#[expected_failure(abort_code = errors::EBootstrapBelowNativeMinimum, location = blast_sui::vault)]
fun create_rejects_a_seed_one_mist_below_the_minimum_plus_both_reserves() {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, MIST_PER_SUI - 1, 0);
    });

    fixture.end();
}

#[test]
fun inline_images_round_trip_through_both_legacy_coins_and_the_receipt_display() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        let before = f.vault!().custody_for_testing();
        f.correct_currency<FUN_SUI>(INLINE_PNG.to_string());
        f.correct_currency<BLAST_SUI>(INLINE_PNG.to_string());
        f.correct_display(INLINE_PNG.to_string());
        assert_eq!(f.vault!().custody_for_testing(), before);
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun receipt_link_rejects_an_inline_image_even_when_the_image_is_inline() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| f.write_display(b"Deposit", b"Pending", INLINE_PNG, INLINE_PNG));
    fixture.end();
}

#[test]
fun metadata_admin_corrects_both_coins_and_the_receipt_display_without_touching_backing() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        let before = f.vault!().custody_for_testing();
        f.correct_currency<FUN_SUI>(b"https://www.blast.fun/coin.png".to_string());
        f.correct_currency<BLAST_SUI>(b"https://www.blast.fun/coin.png".to_string());
        f.correct_display(b"https://www.blast.fun/receipt.png".to_string());
        assert_eq!(f.vault!().custody_for_testing(), before);
    });
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_coin_metadata_updates() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        f.version.set_version_for_testing(2);
        f.correct_currency<BLAST_SUI>(b"https://www.blast.fun/coin.png".to_string());
    });
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_receipt_display_updates() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        f.version.set_version_for_testing(2);
        f.correct_display(b"https://www.blast.fun/receipt.png".to_string());
    });
    fixture.end();
}

/// Every creation default obeys the rules that later corrections must meet.
#[test]
fun creation_defaults_meet_the_wallet_field_rules() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        f.assert_currency_rules<FUN_SUI>(constants::fun_sui_icon!());
        f.assert_currency_rules<BLAST_SUI>(constants::blast_sui_icon!());
        let display = f.runner.scenario_mut().take_shared<Display<BlastSuiDepositReceipt>>();
        let fields = display.fields();
        assert_eq!(fields.length(), 4);
        metadata::assert_text(&fields[&b"name".to_string()]);
        metadata::assert_text(&fields[&b"description".to_string()]);
        metadata::assert_image_url(&fields[&b"image_url".to_string()]);
        metadata::assert_url(&fields[&b"link".to_string()]);
        test_scenario::return_shared(display);
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun coin_metadata_rejects_a_non_ascii_icon_url() {
    let mut fixture = start_vault();
    // "https://www.blast.fun/café.png" in UTF-8.
    let icon = x"68747470733a2f2f7777772e626c6173742e66756e2f636166c3a92e706e67".to_string();
    fixture.next_tx!(OWNER, |f| {
        f.write_currency<FUN_SUI>(b"funSUI".to_string(), b"Quote coin".to_string(), icon);
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun coin_metadata_rejects_an_empty_name() {
    let mut fixture = start_vault();
    let icon = b"https://www.blast.fun/coin.png".to_string();
    fixture.next_tx!(OWNER, |f| {
        f.write_currency<BLAST_SUI>(b"".to_string(), b"Share".to_string(), icon);
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun coin_metadata_rejects_an_empty_description() {
    let mut fixture = start_vault();
    let icon = b"https://www.blast.fun/coin.png".to_string();
    fixture.next_tx!(OWNER, |f| {
        f.write_currency<BLAST_SUI>(b"blastSUI".to_string(), b"".to_string(), icon);
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun receipt_display_rejects_an_empty_name() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| f.write_display(b"", b"Deposit", b"https://a/b.png", b"https://a"));
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun receipt_display_rejects_an_empty_description() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| f.write_display(b"Deposit", b"", b"https://a/b.png", b"https://a"));
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun receipt_display_rejects_an_image_without_a_web_scheme() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| f.write_display(b"Deposit", b"Pending", b"a/b.png", b"https://a"));
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun receipt_display_rejects_a_link_without_a_web_scheme() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        f.write_display(b"Deposit", b"Pending", b"https://a/b.png", b"javascript:alert(1)");
    });
    fixture.end();
}

/// A safe-mode epoch writes no pool entry, so the cache cannot be initialized.
#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun create_rejects_a_pool_without_a_current_epoch_exchange_rate() {
    let mut fixture = start_create();
    let validator = fixture.validator();
    fixture.advance_epoch_safe_mode();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        assert!(!f.system!().pool_exchange_rates(&pool_id).contains(f.ctx!().epoch()));
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    fixture.end();
}

/// A genesis-epoch entry is present but has a zero component, so it counts as missing.
#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun create_rejects_a_current_entry_with_a_zero_component() {
    let mut fixture = start_create_in_genesis_epoch();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        let epoch = f.ctx!().epoch();
        let rates = f.system!().pool_exchange_rates(&pool_id);
        assert!(rates.contains(epoch));
        assert_eq!(rates[epoch].sui_amount(), 0);
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotActive, location = blast_sui::vault)]
fun create_rejects_an_inactive_validator() {
    let mut fixture = start_create();
    let validator = fixture.validator();
    let pool_id;

    fixture.next_tx!(OWNER, |f| {
        pool_id = f.system!().validator_staking_pool_id(validator);
    });
    fixture.remove_validator(validator);
    fixture.advance_epoch();
    fixture.next_tx!(OWNER, |f| {
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun create_rejects_a_validator_in_its_first_active_epoch() {
    let mut fixture = start_create();
    let validator = @0xBEEF;
    let candidate = validator_builder::preset(2)
        .sui_address(validator)
        .build(fixture.runner.ctx());
    fixture.runner.add_validator_candidate(candidate);
    fixture.runner.set_sender(USER).stake_with(validator, 100);
    fixture.runner.set_sender(validator).add_validator();
    fixture.advance_epoch();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::ENonzeroInitialSupply, location = blast_sui::vault)]
fun create_rejects_a_treasury_cap_with_existing_supply() {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, BOOTSTRAP, 1);
    });

    fixture.end();
}

// blastSUI Deposit Receipt Tests

#[test]
fun blast_request_creates_a_receipt_without_changing_vault_custody_or_supply() {
    let mut fixture = start_vault();
    let (vault_id, pool_id, custody_before, supply_before);
    fixture.next_tx!(USER, |f| {
        vault_id = object::id(f.vault!());
        pool_id = f.vault!().pool_id_for_testing();
        custody_before = f.vault!().blast_custody_for_testing();
        supply_before = f.vault!().blast_supply_for_testing();
    });

    let requested = fixture.request_blast(2 * MIST_PER_SUI);
    let (receipt_id, emitted_vault, emitted_pool, principal, activation_epoch, custody) =
        requested.blast_sui_deposit_requested_fields();
    assert_eq!(emitted_vault, vault_id);
    assert_eq!(emitted_pool, pool_id);
    assert_eq!(principal, 2 * MIST_PER_SUI);
    assert_eq!(activation_epoch, 2);
    fixture.next_tx!(USER, |f| {
        assert_custody_matches(&custody, f.vault!());
        assert_eq!(f.vault!().blast_custody_for_testing(), custody_before);
        assert_eq!(f.vault!().blast_supply_for_testing(), supply_before);
        assert!(receipt_id != object::id(f.vault!()));
    });
    assert_eq!(fixture.cancel_blast(), 2 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun returned_receipt_composes_into_same_transaction_cancellation_without_keep() {
    let mut fixture = start_vault();
    let principal = 2 * MIST_PER_SUI;
    let returned_sui;

    fixture.next_tx!(USER, |f| {
        let pick = f.pick();
        let receipt = f.vault!().request_blast_sui(
            &f.version,
            f.system!(),
            pick,
            coin::mint_for_testing(principal, f.ctx!()),
            f.ctx!(),
        );
        let sui_out = receipt.cancel(f.system!(), f.ctx!());
        returned_sui = sui_out.value();
        transfer::public_transfer(sui_out, USER);
    });

    let requested = events::collect_one<events::BlastSuiDepositRequested>(0);
    let cancelled = events::collect_one<events::BlastSuiDepositCancelled>(0);
    let (receipt_id, vault_id, _, emitted_principal, _, _) =
        requested.blast_sui_deposit_requested_fields();
    let (cancelled_receipt_id, cancelled_vault_id, cancelled_principal, emitted_sui) =
        cancelled.blast_sui_deposit_cancelled_fields();
    assert_eq!(cancelled_receipt_id, receipt_id);
    assert_eq!(cancelled_vault_id, vault_id);
    assert_eq!(emitted_principal, principal);
    assert_eq!(cancelled_principal, principal);
    assert_eq!(emitted_sui, principal);
    assert_eq!(returned_sui, principal);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EBlastDepositBelowNativeMinimum, location = blast_sui::vault)]
fun blast_request_rejects_less_than_the_native_staking_minimum() {
    let mut fixture = start_vault();
    fixture.request_blast(MIST_PER_SUI - 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EBlastDepositNotActive, location = blast_sui::vault)]
fun blast_claim_rejects_the_receipt_before_activation() {
    let mut fixture = start_vault();
    fixture.request_blast(2 * MIST_PER_SUI);
    fixture.claim_blast(0);
    fixture.end();
}

#[test]
fun receipt_cancellation_before_activation_returns_exact_principal() {
    let mut fixture = start_vault();
    fixture.request_blast(2 * MIST_PER_SUI);
    assert_eq!(fixture.cancel_blast(), 2 * MIST_PER_SUI);
    fixture.end();
}

#[test]
fun receipt_cancellation_after_activation_returns_principal_and_its_own_rewards() {
    let mut fixture = start_vault();
    let principal = 10 * MIST_PER_SUI;
    fixture.request_blast(principal);
    fixture.advance_epoch();
    fixture.advance_epoch_with_rewards(130);

    let returned = fixture.cancel_blast();
    assert!(returned > principal);
    fixture.end();
}

#[test]
fun delayed_claim_credits_rewards_earned_by_the_receipts_own_stake() {
    let mut fixture = start_vault();
    let principal = 10 * MIST_PER_SUI;
    fixture.request_blast(principal);
    fixture.advance_epoch();
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();

    let (assets_before, supply_before);
    fixture.next_tx!(USER, |f| {
        assets_before = f.vault!().blast_custody_for_testing().pool_assets();
        supply_before = f.vault!().blast_supply_for_testing();
    });
    let (shares, _) = fixture.claim_blast(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, emitted_principal, contributed, _, emitted_shares, _) =
        claimed.blast_sui_deposit_claimed_fields();
    assert_eq!(emitted_principal, principal);
    assert!(contributed > principal);
    assert_eq!(shares, emitted_shares);
    assert_eq!(
        shares,
        math::blast_shares_out_down(contributed, assets_before, supply_before),
    );

    fixture.end();
}

#[test]
fun receipt_cancellation_stays_live_after_the_validator_leaves() {
    let mut fixture = start_vault();
    let principal = 2 * MIST_PER_SUI;
    fixture.request_blast(principal);
    fixture.remove_validator();
    fixture.advance_epoch();

    assert_eq!(fixture.cancel_blast(), principal);
    fixture.end();
}

#[test]
fun multiple_same_epoch_receipts_activate_and_claim_independently() {
    let mut fixture = start_vault();
    fixture.request_blast(2 * MIST_PER_SUI);
    fixture.request_blast(3 * MIST_PER_SUI);
    fixture.advance_epoch();

    let (first_shares, _) = fixture.claim_blast(3 * MIST_PER_SUI);
    let (second_shares, _) = fixture.claim_blast(2 * MIST_PER_SUI);
    assert_eq!(first_shares, 3 * MIST_PER_SUI);
    assert_eq!(second_shares, 2 * MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EWrongReceiptVault, location = blast_sui::deposit_receipt)]
fun claim_rejects_a_receipt_bound_to_another_vault_before_refresh() {
    let mut fixture = start_vault();
    fixture.issue_test_receipt(object::id_from_address(@0xBAD), 1, 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.claim_blast(0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun claim_rejects_native_stake_from_a_pool_the_vault_never_admitted() {
    let mut fixture = start_vault();
    let vault_id = fixture.vault_id();
    fixture.issue_test_receipt(vault_id, 0, 2 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.claim_blast(0);
    fixture.end();
}

/// A deposit made immediately before a rewarded epoch owns no blast shares
/// until after that reward is applied to the existing blast and fun stake.
#[test]
fun activation_receipt_prevents_epoch_boundary_reward_sniping() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();

    let deposit = 10 * MIST_PER_SUI;
    let (assets_before, supply_before);
    fixture.next_tx!(USER, |f| {
        assets_before = f.vault!().blast_custody_for_testing().pool_assets();
        supply_before = f.vault!().blast_supply_for_testing();
    });
    let immediate_shares = math::blast_shares_out_down(deposit, assets_before, supply_before);

    fixture.request_blast(deposit);
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();

    let (assets_after_reward, supply_after_reward, conversion_loss_bound);
    fixture.next_tx!(USER, |f| {
        assets_after_reward = f.vault!().blast_custody_for_testing().pool_assets();
        supply_after_reward = f.vault!().blast_supply_for_testing();
        let (_, rate_sui, rate_pool_tokens) =
            f.vault!().exchange_rate_for_testing().exchange_rate_fields();
        conversion_loss_bound = math::conversion_loss_bound_up(rate_sui, rate_pool_tokens);
    });
    assert!(assets_after_reward > assets_before);
    assert_eq!(supply_after_reward, supply_before);

    let (receipt_shares, _) = fixture.claim_blast(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, principal, contributed, _, _, _) = claimed.blast_sui_deposit_claimed_fields();
    assert_eq!(principal, deposit);
    assert!(contributed <= deposit);
    assert!(deposit - contributed <= conversion_loss_bound);
    assert!(receipt_shares < immediate_shares);
    assert_eq!(
        receipt_shares,
        math::blast_shares_out_down(contributed, assets_after_reward, supply_after_reward),
    );

    let (redeemed, _) = fixture.redeem_blast(receipt_shares);
    assert!(redeemed < deposit);
    fixture.end();
}

/// The claim must settle transferable fun yield before minting. A second
/// refresh in the same transaction cannot credit that yield to the new shares.
#[test]
fun a_zero_fee_claim_and_redemption_sweep_fun_yield_only_once() {
    let mut fixture = start_vault();
    fixture.set_redeem_fee_after_delay(0);
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.request_blast(10 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(130);

    fixture.next_tx!(USER, |f| {
        let before = f.vault!().fun_custody_for_testing();
        let (liquid, pending, held, _) = before.ledger_totals_fields();
        let receipt = f.runner.scenario_mut().take_from_sender<BlastSuiDepositReceipt>();
        let shares = f.vault!().claim_blast_sui(&f.version, f.system!(), receipt, 0, f.ctx!());
        let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
        let (_, _, _, contributed, _, _, _) = claimed.blast_sui_deposit_claimed_fields();
        let swept = events::collect_one<events::FunYieldSwept>(0);
        let (liquid_debit, active_debit, debit, snapshot) = swept.fun_yield_swept_fields();
        let (after, _, rate, supply, _) = snapshot.vault_custody_fields();
        let (_, sui, tokens) = rate.exchange_rate_fields();
        let revalued = liquid + pending + held.mul_div(sui, tokens);
        assert!(active_debit > 0);
        assert_eq!(liquid_debit + active_debit, debit);
        assert_eq!(debit, revalued - after.pool_assets());
        assert!(after.pool_assets() >= supply + constants::fun_rounding_reserve_mist!());

        let payout = f.vault!().redeem_blast_sui(&f.version, f.system!(), shares, 0, f.ctx!());
        assert!(payout.value() <= contributed);
        assert_eq!(events::collect<events::FunYieldSwept>().length(), 1);
        assert_eq!(f.vault!().fun_assets_for_testing(), after.pool_assets());
        transfer::public_transfer(payout, USER);
    });
    fixture.end();
}

// funSUI Tests

#[test]
fun fun_sui_mints_one_to_one_into_fun_custody_and_never_touches_blast_custody() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let custody = fixture.mint_fun(20 * MIST_PER_SUI);

    let (fun_custody, blast_custody, _, fun_supply, blast_supply) = custody.vault_custody_fields();
    assert_pool(&fun_custody, reserve, 20 * MIST_PER_SUI, 0, 0);
    assert_pool(&blast_custody, 0, BOOTSTRAP, 0, 0);
    assert_eq!(fun_supply, 20 * MIST_PER_SUI);
    assert_eq!(blast_supply, BOOTSTRAP);

    fixture.end();
}

/// The reserve never counts toward the native minimum and never leaves liquid custody.
#[test]
fun sub_threshold_fun_deposits_stay_liquid_until_the_native_minimum_above_the_reserve() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let custody = fixture.mint_fun(400_000_000);
    let (fun_custody, _, _, _, _) = custody.vault_custody_fields();
    assert_pool(&fun_custody, 400_000_000 + reserve, 0, 0, 0);

    let custody = fixture.mint_fun(600_000_000);
    let (fun_custody, _, _, _, _) = custody.vault_custody_fields();
    assert_pool(&fun_custody, reserve, MIST_PER_SUI, 0, 0);

    fixture.end();
}

#[test]
fun fun_sui_redeems_exactly_from_liquid_custody() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(400_000_000);
    let custody = fixture.redeem_fun(150_000_000);

    let (fun_custody, blast_custody, _, fun_supply, _) = custody.vault_custody_fields();
    assert_pool(&fun_custody, 250_000_000 + reserve, 0, 0, 0);
    assert_pool(&blast_custody, 0, BOOTSTRAP, 0, 0);
    assert_eq!(fun_supply, 250_000_000);

    fixture.end();
}

#[test]
fun fun_sui_redeems_exactly_by_splitting_only_the_needed_pending_stake() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    let custody = fixture.redeem_fun(5 * MIST_PER_SUI);

    let (fun_custody, blast_custody, _, fun_supply, _) = custody.vault_custody_fields();
    assert_pool(&fun_custody, 0, 15 * MIST_PER_SUI + reserve, 0, 0);
    assert_pool(&blast_custody, 0, BOOTSTRAP, 0, 0);
    assert_eq!(fun_supply, 15 * MIST_PER_SUI);

    fixture.end();
}

/// When the deficit is below one SUI, native splitting still withdraws the
/// one-SUI minimum and retains a valid one-SUI-or-larger pending receipt.
#[test]
fun pending_withdrawal_below_one_sui_uses_the_native_minimum_split() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);

    let redeem = reserve + 1;
    let custody = fixture.redeem_fun(redeem);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, MIST_PER_SUI - 1);
    assert_eq!(pending, 19 * MIST_PER_SUI);
    assert_eq!(tokens, 0);
    assert_eq!(fun_supply, 20 * MIST_PER_SUI - redeem);
    assert_eq!(fun_custody.pool_assets(), fun_supply + reserve);

    fixture.end();
}

/// A split that would leave less than one SUI is invalid natively, so the vault
/// withdraws the whole receipt and keeps the exact remainder liquid.
#[test]
fun pending_withdrawal_extracts_whole_receipt_when_remainder_would_be_too_small() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);

    let redeem = 19 * MIST_PER_SUI + reserve + 1;
    let custody = fixture.redeem_fun(redeem);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, MIST_PER_SUI - 1);
    assert_eq!(pending, 0);
    assert_eq!(tokens, 0);
    assert_eq!(fun_supply, MIST_PER_SUI - reserve - 1);
    assert_eq!(fun_custody.pool_assets(), fun_supply + reserve);

    fixture.end();
}

#[test]
fun fun_sui_redeems_exactly_from_active_stake_after_a_reward_sweep() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();

    let blast_assets_before;
    fixture.next_tx!(USER, |f| {
        blast_assets_before = f.vault!().blast_custody_for_testing().pool_assets();
    });
    let custody = fixture.redeem_fun(7 * MIST_PER_SUI);

    let (fun_custody, blast_custody, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(fun_supply, 13 * MIST_PER_SUI);
    assert_eq!(pending, 0);
    assert!(tokens > 0);
    // The liquid reserve funded the exit first; the reserve value now sits in the remaining tokens.
    assert!(liquid <= constants::native_redemption_rounding_margin!() + 2);
    assert!(fun_custody.pool_assets() >= fun_supply);
    assert!(fun_custody.pool_assets() <= fun_supply + reserve + 2);
    assert_eq!(blast_custody.pool_assets(), blast_assets_before);

    fixture.end();
}

#[test]
fun full_fun_exit_after_a_reward_sweep_redeems_every_active_token_exactly() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();

    let blast_assets_before;
    fixture.next_tx!(USER, |f| {
        let fun_custody = f.vault!().fun_custody_for_testing();
        let (liquid, pending, tokens, active_sui) = fun_custody.ledger_totals_fields();
        assert_eq!(liquid, reserve);
        assert_eq!(pending, 0);
        assert!(tokens > 0);
        assert!(active_sui >= 20 * MIST_PER_SUI);
        assert!(active_sui <= 20 * MIST_PER_SUI + 2);
        blast_assets_before = f.vault!().blast_custody_for_testing().pool_assets();
    });
    let custody = fixture.redeem_fun(20 * MIST_PER_SUI);

    // Only the reserve remains in fun custody, partly as the unredeemed token dust.
    let (fun_custody, blast_custody, _, fun_supply, _) = custody.vault_custody_fields();
    let (_, pending, _, _) = fun_custody.ledger_totals_fields();
    assert_eq!(fun_supply, 0);
    assert_eq!(pending, 0);
    assert!(fun_custody.pool_assets() >= reserve - constants::native_redemption_rounding_margin!());
    assert!(fun_custody.pool_assets() <= reserve + 2);
    assert_eq!(blast_custody.pool_assets(), blast_assets_before);

    fixture.end();
}

#[test]
fun anyone_can_replace_a_conversion_loss_while_paused_without_repricing_shares() {
    let mut fixture = start_vault_with_bootstrap(MIST_PER_SUI + 1);
    fixture.advance_epoch_with_rewards(200);
    let before = fixture.sync();
    assert_eq!(before.blast_reserve_sui(), constants::blast_rounding_reserve_mist!() - 1);
    let (fun_liquid, blast_liquid) = before.vault_custody_liquid();
    let (_, _, _, fun_supply, blast_supply) = before.vault_custody_fields();
    let expected = events::vault_custody(
        fun_liquid,
        blast_liquid,
        before.fun_standby_sui(),
        before.blast_reserve_sui() + 1,
        before.vault_custody_pools(),
        fun_supply,
        blast_supply,
    );
    fixture.pause(constants::valid_pause_bits!());

    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_blast_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
        let (amount, after) = events::collect_one<events::BlastReserveToppedUp>(0)
            .blast_reserve_topped_up_fields();
        assert_eq!(amount, 1);
        assert_eq!(after, expected);
        assert_custody_matches(&after, f.vault!());
    });

    assert_eq!(fixture.sync(), expected);
    fixture.end();
}

#[test]
fun excess_blast_reserve_never_increases_priced_backing() {
    let mut fixture = start_vault_with_deposit();
    let before = fixture.sync();
    let amount = 100 * MIST_PER_SUI;
    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_blast_reserve(&f.version, coin::mint_for_testing(amount, f.ctx!()));
        let (added, custody) = events::collect_one<events::BlastReserveToppedUp>(0)
            .blast_reserve_topped_up_fields();
        assert_eq!(added, amount);
        assert_custody_matches(&custody, f.vault!());
    });
    let (fun_liquid, blast_liquid) = before.vault_custody_liquid();
    let (_, _, _, fun_supply, blast_supply) = before.vault_custody_fields();
    let expected = events::vault_custody(
        fun_liquid,
        blast_liquid,
        before.fun_standby_sui(),
        before.blast_reserve_sui() + amount,
        before.vault_custody_pools(),
        fun_supply,
        blast_supply,
    );
    assert_eq!(fixture.sync(), expected);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun a_zero_blast_reserve_top_up_is_rejected() {
    let mut fixture = start_vault();
    fixture.next_tx!(USER, |f| f.vault!().top_up_blast_reserve(&f.version, coin::zero(f.ctx!())));
    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_a_blast_top_up_before_its_amount_check() {
    let mut fixture = start_vault();
    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().top_up_blast_reserve(&f.version, coin::zero(f.ctx!()));
    });
    fixture.end();
}

#[test]
fun activation_opens_the_vault_to_the_new_version() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        let admin = blast_sui_package::package_admin_for_testing(f.ctx!());
        f.version.set_version_for_testing(constants::version!() - 1);
        blast_sui_package::activate_upgrade(&admin, &blast_acl::witness_for_testing(), &mut f.version);
        f.vault!().top_up_blast_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
        destroy(admin);
    });
    fixture.end();
}

/// The first activation loses one MIST at 2:1 before any blast rewards exist.
#[test]
fun blast_bootstrap_draws_only_the_realized_shortfall_and_never_prices_the_reserve() {
    let mut fixture = start_vault_with_bootstrap(MIST_PER_SUI + 1);
    fixture.advance_epoch_with_rewards(200);
    let custody = fixture.sync();
    let (fun_ledger, blast, _, _, supply) = custody.vault_custody_fields();
    assert_eq!(supply, MIST_PER_SUI + 1);
    assert_pool(&blast, 1, 0, 500_000_000, MIST_PER_SUI);
    assert_eq!(blast.pool_assets(), supply);
    assert_eq!(custody.blast_reserve_sui(), 10 * MIST_PER_SUI - 1);
    assert_eq!(fun_ledger.pool_assets(), constants::fun_rounding_reserve_mist!());
    assert_eq!(fixture.sync(), custody);
    fixture.end();
}

/// Pinned framework vector: at a 2:1 rate, converting 1_000_000_001 MIST issues
/// 500_000_000 pool tokens worth 1_000_000_000 MIST. The seeded reserve covers
/// the lost MIST, so the full exit is exact before fun custody earned anything.
#[test]
fun full_fun_exit_before_the_first_reward_is_exact_from_the_seeded_reserve() {
    let mut fixture = start_vault_with_bootstrap(MIST_PER_SUI);
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.advance_epoch_with_rewards(200);

    fixture.next_tx!(USER, |f| {
        let pool_id = f.vault!().pool_id_for_testing();
        let rates = f.system!().pool_exchange_rates(&pool_id);
        let rate = rates[2];
        assert_eq!(rate.sui_amount(), 2 * rate.pool_token_amount());
    });

    let deposit = MIST_PER_SUI + 1;
    let custody = fixture.mint_fun(deposit);
    let (fun_custody, _, _, _, _) = custody.vault_custody_fields();
    assert_pool(&fun_custody, reserve, deposit, 0, 0);

    fixture.advance_epoch();
    let custody = fixture.sync();
    let (fun_custody, _, _, _, _) = custody.vault_custody_fields();
    let (liquid, _, tokens, active_sui) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, reserve);
    assert_eq!(tokens, 500_000_000);
    assert_eq!(active_sui, MIST_PER_SUI);
    assert_eq!(fun_custody.pool_assets(), deposit + reserve - 1);

    let custody = fixture.redeem_fun(deposit);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert_eq!(fun_supply, 0);
    assert_eq!(fun_custody.pool_assets(), reserve - 1);

    fixture.end();
}

/// After a rounding loss, retained yield restores the reserve to its target instead of being swept.
#[test]
fun retained_yield_replenishes_the_reserve_before_any_sweep() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);

    fixture.next_tx!(USER, |f| {
        f.vault!().sync(&f.version, f.system!(), f.ctx!());

        let fun_custody = f.vault!().fun_custody_for_testing();
        let retained = 20 * MIST_PER_SUI + reserve;
        assert!(fun_custody.pool_assets() >= retained);
        assert!(fun_custody.pool_assets() <= retained + 2);
        let (liquid, _, _, _) = fun_custody.ledger_totals_fields();
        assert_eq!(liquid, reserve);
    });

    fixture.end();
}

#[test]
fun fun_sui_redemption_stays_live_after_the_validator_left() {
    let mut fixture = start_unwound_vault(20 * MIST_PER_SUI);
    let reserve = constants::fun_rounding_reserve_mist!();

    fixture.next_tx!(USER, |f| {
        assert!(f.vault!().pools_for_testing().is_empty());
        let fun_custody = f.vault!().fun_custody_for_testing();
        let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
        assert_eq!(pending, 0);
        assert_eq!(tokens, 0);
        assert_eq!(liquid, fun_custody.pool_assets());
    });

    let custody = fixture.redeem_fun(20 * MIST_PER_SUI);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert_eq!(fun_supply, 0);
    assert!(fun_custody.pool_assets() >= reserve - constants::native_redemption_rounding_margin!());
    assert!(fun_custody.pool_assets() <= reserve + 2);

    fixture.end();
}

#[test]
fun fun_sui_redeems_exactly_during_a_safe_mode_epoch() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();
    fixture.advance_epoch_safe_mode();

    let custody = fixture.redeem_fun(5 * MIST_PER_SUI);
    let (fun_custody, _, rate, fun_supply, _) = custody.vault_custody_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 3);
    assert_eq!(fun_supply, 15 * MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.end();
}

/// The current cache predates the pending receipt's rewarded activation epoch.
/// Refresh must keep StakedSui intact so redemption can withdraw its exact principal.
#[test]
fun fun_sui_pending_activation_stays_withdrawable_when_the_current_rate_is_missing() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_safe_mode();

    fixture.next_tx!(USER, |f| {
        let fun_custody = f.vault!().fun_custody_for_testing();
        let (_, pending, tokens, _) = fun_custody.ledger_totals_fields();
        assert_eq!(pending, 20 * MIST_PER_SUI);
        assert_eq!(tokens, 0);
    });

    let custody = fixture.redeem_fun(5 * MIST_PER_SUI);
    let (fun_custody, _, rate, fun_supply, _) = custody.vault_custody_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 2);
    assert_eq!(fun_supply, 15 * MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.end();
}

/// Safe mode retains an activated fun receipt so it cannot forfeit deferred
/// rewards; new deposits stay liquid until a normal epoch can recover it.
#[test]
fun fun_sui_mint_keeps_activated_receipt_during_safe_mode() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_safe_mode();

    let custody = fixture.mint_fun(MIST_PER_SUI);
    let (fun_custody, _, rate, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(liquid, reserve + MIST_PER_SUI);
    assert_eq!(pending, 20 * MIST_PER_SUI);
    assert_eq!(tokens, 0);
    assert_eq!(rate_epoch, 2);
    assert_eq!(fun_supply, 21 * MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.advance_epoch_with_rewards(130);
    let custody = fixture.sync();
    let (fun_custody, blast_custody, rate, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(liquid, reserve);
    assert_eq!(pending, 0);
    assert!(tokens > 0);
    assert_eq!(rate_epoch, 4);
    assert!(fun_custody.pool_assets() >= fun_supply + reserve);
    assert!(fun_custody.pool_assets() <= fun_supply + reserve + 2);
    assert!(blast_custody.pool_assets() > BOOTSTRAP);

    fixture.end();
}

/// A buffer below one conversion-loss bound retains the activated receipt.
#[test]
fun zero_buffer_retains_the_receipt_through_its_activation_epoch() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve);
    });

    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, 0);
    assert_eq!(pending, 20 * MIST_PER_SUI);
    assert_eq!(tokens, 0);
    assert_eq!(fun_supply, 20 * MIST_PER_SUI);

    fixture.end();
}

/// A native loss beyond every buffer closes funSUI redemption instead of underpaying the last
/// holder. Monotonic exchange rates make this state unreachable.
#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_native_loss_beyond_every_buffer_closes_fun_redemption() {
    let mut fixture = start_vault_below_fun_supply();
    fixture.redeem_fun(MIST_PER_SUI / 2);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun a_native_loss_beyond_every_buffer_closes_fun_minting() {
    let mut fixture = start_vault_below_fun_supply();
    fixture.mint_fun(MIST_PER_SUI);
    fixture.end();
}

/// The two ledgers share no backing, so a funSUI shortfall leaves every blastSUI path open.
#[test]
fun a_fun_shortfall_leaves_blast_deposits_and_redemption_open() {
    let mut fixture = start_vault_below_fun_supply();
    let before = fixture.sync();
    let gap = MIST_PER_SUI / 2 - before.fun_totals().pool_assets();
    assert_eq!(gap, 1);

    let (shares, _) = fixture.mint_blast(2 * MIST_PER_SUI);
    fixture.instant(MIST_PER_SUI, 0);
    let (net, after) = fixture.redeem_blast(shares);
    assert!(net > 0);
    assert_eq!(after.fun_totals(), before.fun_totals());

    fixture.top_up_fun(gap);
    fixture.redeem_fun(MIST_PER_SUI / 2);
    fixture.end();
}

/// Anyone can pre-fund future rounding losses without changing either ledger or the share price.
#[test]
fun unused_fun_top_ups_stay_liquid_outside_both_ledgers_even_across_epochs() {
    let mut fixture = start_vault_with_deposit();
    let before = fixture.sync();
    assert_eq!(before.fun_standby_sui(), 0);
    fixture.pause(constants::valid_pause_bits!());
    let amount = 100 * MIST_PER_SUI;
    let first = fixture.top_up_fun(amount);
    assert_eq!(first.fun_standby_sui(), amount);
    let funded = fixture.top_up_fun(1);
    assert_eq!(funded.fun_standby_sui(), amount + 1);
    assert_eq!(funded.blast_reserve_sui(), before.blast_reserve_sui());
    let (fun_liquid, blast_liquid) = before.vault_custody_liquid();
    let (_, _, _, fun_supply, blast_supply) = before.vault_custody_fields();
    let expected = events::vault_custody(
        fun_liquid,
        blast_liquid,
        amount + 1,
        before.blast_reserve_sui(),
        before.vault_custody_pools(),
        fun_supply,
        blast_supply,
    );
    assert_eq!(funded, expected);
    assert_eq!(fixture.sync(), funded);
    fixture.advance_epoch();
    let after = fixture.sync();
    assert_eq!(after.fun_standby_sui(), amount + 1);
    assert_eq!(after.fun_totals(), before.fun_totals());
    assert_eq!(after.vault_custody_pools().length(), 1);
    let (_, blast, _, _, supply) = after.vault_custody_fields();
    assert_eq!(blast.pool_assets(), BOOTSTRAP + DEPOSIT);
    assert_eq!(supply, BOOTSTRAP + DEPOSIT);
    fixture.end();
}

#[test]
fun only_a_fun_shortfall_is_drawn_and_a_second_sync_never_draws_twice() {
    let mut fixture = start_vault_with_deposit();
    let amount = MIST_PER_SUI;
    fixture.top_up_fun(amount);
    let gap = MIST_PER_SUI / 50;
    fixture.next_tx!(USER, |f| f.vault!().consume_fun_buffer_for_testing(gap));
    let before = fixture.top_up_fun(1);
    let after = fixture.sync();
    assert_eq!(after.fun_standby_sui(), amount + 1 - gap);
    assert_eq!(after.fun_totals().pool_assets(), constants::fun_rounding_reserve_mist!());
    let (_, old_blast, _, _, _) = before.vault_custody_fields();
    let (_, new_blast, _, _, _) = after.vault_custody_fields();
    assert_eq!(new_blast, old_blast);
    assert_eq!(fixture.sync(), after);
    fixture.end();
}

/// Rewards that a refresh realizes refill the buffer, so the standby is not drawn and then swept.
#[test]
fun realized_rewards_fill_the_fun_buffer_before_the_standby() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let standby = constants::fun_exit_low_water_mist!() / 2;
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| f.vault!().consume_fun_buffer_for_testing(reserve));
    fixture.top_up_fun(standby);
    fixture.advance_epoch_with_rewards(240);

    let custody = fixture.sync();
    let swept = events::collect_one<events::FunYieldSwept>(0);
    let (_, _, swept_sui, _) = swept.fun_yield_swept_fields();
    assert!(swept_sui > 0);
    assert_eq!(custody.fun_standby_sui(), standby);
    assert_eq!(custody.fun_totals().pool_assets(), 20 * MIST_PER_SUI + reserve);
    fixture.end();
}

/// Rewards smaller than the gap leave the standby to cover exactly the rest, and nothing is swept.
#[test]
fun the_standby_covers_only_what_realized_rewards_leave_missing() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| f.vault!().consume_fun_buffer_for_testing(reserve));
    fixture.top_up_fun(MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(1);

    let custody = fixture.sync();
    let drawn = MIST_PER_SUI - custody.fun_standby_sui();
    assert!(drawn > 0 && drawn < reserve);
    assert!(events::collect<events::FunYieldSwept>().is_empty());
    assert_eq!(custody.fun_totals().pool_assets(), 20 * MIST_PER_SUI + reserve);
    fixture.end();
}

/// Two draws add up. The surplus is all active stake, so nothing can repay the standby yet, and the
/// sweep leaves the debt in fun custody. Liquid SUI then pays it, in parts and only once.
#[test]
fun a_sweep_leaves_what_the_standby_is_owed() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let draw = 1_000_000;
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    2u64.do!(|_| {
        fixture.next_tx!(USER, |f| f.vault!().consume_fun_buffer_for_testing(draw / 2));
        fixture.top_up_fun(draw / 2);
        assert_eq!(fixture.sync().fun_standby_sui(), 0);
    });
    fixture.redeem_fun(reserve);

    fixture.advance_epoch_with_rewards(240);
    let custody = fixture.sync();
    assert_eq!(events::collect<events::FunYieldSwept>().length(), 1);
    assert_eq!(custody.fun_standby_sui(), 0);
    let supply = 20 * MIST_PER_SUI - reserve;
    assert!(custody.fun_totals().pool_assets() >= supply + reserve + draw);

    let (liquid, _) = custody.vault_custody_liquid();
    fixture.mint_fun(draw / 4 - liquid);
    assert_eq!(fixture.sync().fun_standby_sui(), draw / 4);
    fixture.mint_fun(MIST_PER_SUI / 2);
    assert_eq!(fixture.sync().fun_standby_sui(), draw);
    fixture.advance_epoch_with_rewards(240);
    assert_eq!(fixture.sync().fun_standby_sui(), draw);
    fixture.end();
}

/// The standby funds the buffer before receipts resolve, so arrived stake still converts at once.
#[test]
fun the_standby_still_lets_an_arrived_receipt_convert() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| f.vault!().consume_fun_buffer_for_testing(reserve));
    fixture.top_up_fun(reserve);

    let custody = fixture.sync();
    let (_, pending, tokens, _) = custody.fun_totals().ledger_totals_fields();
    assert_eq!(pending, 0);
    assert_eq!(tokens, 20 * MIST_PER_SUI);
    assert_eq!(custody.fun_standby_sui(), 0);
    fixture.end();
}

/// A top-up needs no refresh. The next sync uses it to restore backing and reopen exits.
#[test]
fun a_fun_reserve_top_up_recovers_a_vault_frozen_by_a_native_loss() {
    let mut fixture = start_vault();
    fixture.mint_fun(MIST_PER_SUI / 2);
    let loss = constants::fun_rounding_reserve_mist!() + 1;

    fixture.next_tx!(USER, |f| f.vault!().simulate_native_loss_for_testing(loss));
    fixture.next_tx!(OWNER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(loss, f.ctx!()));

        let (sui_in, custody) = events::collect_one<events::FunReserveToppedUp>(0)
            .fun_reserve_topped_up_fields();
        assert_eq!(sui_in, loss);
        assert_custody_matches(&custody, f.vault!());
        let (_, _, _, fun_supply, _) = custody.vault_custody_fields();
        assert_eq!(fun_supply, MIST_PER_SUI / 2);
    });

    fixture.sync();
    fixture.redeem_fun(MIST_PER_SUI / 2);
    fixture.end();
}

/// The same unwind does not stop a sync, which records the shortfall for all to see.
#[test]
fun a_sync_goes_through_when_the_unwind_leaves_fun_short() {
    let mut fixture = start_vault_one_mist_below_fun_supply();

    fixture.next_tx!(OWNER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
    });
    let custody = fixture.sync();
    let (_, _, _, supply, _) = custody.vault_custody_fields();
    assert!(custody.fun_totals().pool_assets() < supply);

    fixture.end();
}

/// Backing is already below the supply, so a settlement leaves the active stake alone instead of
/// losing more to rounding. Its next rewards close the gap and reopen redemption.
#[test]
fun a_shortfall_keeps_fun_stake_earning_until_rewards_close_it() {
    let mut fixture = start_vault_one_mist_below_fun_supply();
    let short;
    fixture.next_tx!(USER, |f| {
        short = f.vault!().fun_custody_for_testing();
    });
    let custody = fixture.sync();
    assert_eq!(custody.fun_totals(), short);

    fixture.advance_epoch_with_rewards(77);
    let custody = fixture.sync();
    let (fun_custody, _, _, supply, _) = custody.vault_custody_fields();
    assert!(fun_custody.pool_assets() >= supply);
    fixture.redeem_fun(MIST_PER_SUI);
    fixture.end();
}

/// A top-up of exactly the gap leaves the buffer at the low-water mark or below, so the next
/// refresh unwinds active stake and the unwind's rounding closes funSUI redemption again.
#[test]
#[expected_failure(abort_code = errors::EFunBackingBelowSupply, location = blast_sui::vault)]
fun an_exact_gap_top_up_leaves_a_vault_with_active_stake_frozen() {
    let mut fixture = start_vault_one_mist_below_fun_supply();

    fixture.next_tx!(OWNER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
    });
    fixture.redeem_fun(1);

    fixture.end();
}

/// A top-up one MIST above the gap plus the low-water mark skips the protective unwind.
#[test]
fun a_top_up_above_the_low_water_mark_recovers_a_vault_with_active_stake() {
    let mut fixture = start_vault_one_mist_below_fun_supply();
    let headroom = constants::fun_exit_low_water_mist!() + 1;

    fixture.next_tx!(OWNER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(1 + headroom, f.ctx!()));
    });

    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (_, _, tokens, _) = fun_custody.ledger_totals_fields();
    assert!(tokens > 0);
    assert_eq!(fun_custody.pool_assets(), fun_supply + headroom);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun a_zero_fun_reserve_top_up_is_rejected() {
    let mut fixture = start_vault();

    fixture.next_tx!(OWNER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::zero(f.ctx!()));
    });

    fixture.end();
}

/// One MIST above the low-water mark keeps the active fun position intact.
#[test]
fun buffer_above_the_low_water_mark_keeps_active_fun_stake() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water - 1);
    });

    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (_, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(pending, 0);
    assert!(tokens > 0);
    assert_eq!(fun_custody.pool_assets(), fun_supply + low_water + 1);

    fixture.end();
}

/// The low-water unwind redeems active stake but leaves a receipt that activates this epoch.
/// Next epoch the receipt is realized with the reward that an early withdrawal would forfeit.
#[test]
fun low_water_unwind_keeps_the_activation_epoch_reward_of_pending_stake() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();
    let late_deposit = 40 * MIST_PER_SUI;
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.mint_fun(late_deposit);
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water);
    });

    let custody = fixture.sync();
    let (liquid, pending, tokens, _) = custody.fun_totals().ledger_totals_fields();
    let kept = constants::min_active_stake_mist!();
    assert_eq!(tokens, kept);
    assert_eq!(liquid, reserve);
    assert_eq!(liquid + pending + kept, 20 * MIST_PER_SUI + late_deposit + low_water);

    // The remainder and the kept receipt earned in that epoch. The remainder alone could not refill
    // the reserve, so the sweep proves that the receipt kept its reward.
    fixture.advance_epoch_with_rewards(240);
    let custody = fixture.sync();
    let swept = events::collect_one<events::FunYieldSwept>(0);
    let (_, _, swept_sui, _) = swept.fun_yield_swept_fields();
    assert!(swept_sui > 0);
    let retained = 20 * MIST_PER_SUI + late_deposit + reserve;
    let unswept = custody.fun_totals().pool_assets() - retained;
    assert!(unswept <= constants::native_redemption_rounding_margin!());

    fixture.end();
}

/// A depleted fun buffer keeps a newly activated receipt for one full reward
/// epoch while new deposits delegate into their own pending slots, realizes
/// those rewards, restores the reserve, and resumes conversion.
#[test]
fun depleted_fun_buffer_recovers_without_forfeiting_every_activation_epoch() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();
    let kept = constants::min_active_stake_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water);
        let custody = f.vault!().fun_custody_for_testing();
        assert_eq!(custody.pool_assets(), 20 * MIST_PER_SUI + low_water);
    });

    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(fun_supply, 20 * MIST_PER_SUI);
    assert_eq!(liquid, reserve);
    assert!(pending >= 19 * MIST_PER_SUI);
    assert_eq!(tokens, kept);
    assert_eq!(fun_custody.pool_assets(), fun_supply + low_water);

    // The receipt has just activated. A sync must retain it rather than
    // withdraw at the activation rate and forfeit this epoch's rewards.
    fixture.advance_epoch();
    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, reserve);
    assert!(pending >= 19 * MIST_PER_SUI);
    assert_eq!(tokens, kept);
    assert!(fun_custody.pool_assets() >= fun_supply);

    // New principal delegates immediately as its own second receipt: native
    // stake with different activation epochs cannot join the retained one,
    // so the deposit takes a free pending slot instead of waiting liquid.
    let custody = fixture.mint_fun(MIST_PER_SUI);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, reserve);
    assert!(pending >= 20 * MIST_PER_SUI - kept);
    assert_eq!(tokens, kept);
    assert_eq!(fun_supply, 21 * MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);
    let pending_before_resync = pending;

    // A refresh in this same epoch stops at the retained receipt and leaves
    // the newer receipt queued behind it untouched.
    let custody = fixture.sync();
    let (fun_custody, _, _, _, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, reserve);
    assert_eq!(pending, pending_before_resync);
    assert_eq!(tokens, kept);

    // After one complete rewarded epoch, recovery realizes the retained
    // receipt's yield, restores the full reserve, converts the second receipt
    // with the recovered buffer, and re-stakes all liquid above the reserve.
    // The loss outweighs the remainder's own reward, so the buffer starts empty.
    fixture.advance_epoch_with_rewards(130);
    fixture.next_tx!(USER, |f| f.vault!().simulate_native_loss_for_testing(10 * kept));
    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, reserve);
    assert!(pending >= 19 * MIST_PER_SUI);
    assert!(tokens > kept);
    assert_eq!(fun_custody.pool_assets(), fun_supply + reserve);

    // The recovered buffer now permits ordinary fungible conversion at the
    // next activation epoch.
    fixture.advance_epoch();
    let custody = fixture.sync();
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (_, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(pending, 0);
    assert!(tokens > kept);
    assert!(fun_custody.pool_assets() >= fun_supply);

    fixture.end();
}

/// A blast request can refresh and realize fun stake; its request fact must
/// describe the final re-delegated vault state rather than an intermediate one.
#[test]
fun blast_request_restakes_realized_fun_and_emits_final_custody() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let low_water = constants::fun_exit_low_water_mist!();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();

    fixture.next_tx!(USER, |f| {
        f.vault!().consume_fun_buffer_for_testing(reserve - low_water);
    });
    // The request performs the protective unwind and stakes its proceeds again.
    let requested = fixture.request_blast(5 * MIST_PER_SUI);
    let (_, _, _, principal, _, custody) = requested.blast_sui_deposit_requested_fields();
    assert_eq!(principal, 5 * MIST_PER_SUI);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(liquid, reserve);
    let kept = constants::min_active_stake_mist!();
    assert_eq!(pending, 20 * MIST_PER_SUI + low_water - reserve - kept);
    assert_eq!(tokens, kept);
    assert_eq!(fun_custody.pool_assets(), fun_supply + low_water);

    fixture.next_tx!(USER, |f| assert_custody_matches(&custody, f.vault!()));
    assert!(fixture.cancel_blast() >= 5 * MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun fun_sui_mint_is_rejected_after_the_validator_left() {
    let mut fixture = start_unwound_vault(0);
    fixture.mint_fun(MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun zero_fun_sui_mint_is_rejected_before_the_unwind_check() {
    let mut fixture = start_unwound_vault(0);
    fixture.mint_fun(0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun zero_fun_sui_redemption_is_rejected() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        let sui_out = f
            .vault!()
            .redeem_fun_sui(&f.version, f.system!(), coin::zero(f.ctx!()), f.ctx!());

        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun zero_fun_sui_mint_is_rejected() {
    let mut fixture = start_vault();
    fixture.mint_fun(0);
    fixture.end();
}

// blastSUI Tests

#[test]
fun sub_threshold_idle_balances_accumulate_until_the_native_staking_minimum() {
    let mut fixture = start_vault();
    let half_sui = MIST_PER_SUI / 2;

    let custody = fixture.sync_with_idle_blast(half_sui);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert_pool(&blast_custody, half_sui, BOOTSTRAP, 0, 0);
    assert_eq!(blast_supply, BOOTSTRAP);

    let custody = fixture.sync_with_idle_blast(half_sui);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert_pool(&blast_custody, 0, BOOTSTRAP + MIST_PER_SUI, 0, 0);
    assert_eq!(blast_supply, BOOTSTRAP);

    fixture.end();
}

#[test]
fun sync_keeps_idle_sui_liquid_during_a_safe_mode_epoch() {
    let mut fixture = start_vault_with_deposit();
    fixture.advance_epoch_safe_mode();

    let custody = fixture.sync_with_idle_blast(MIST_PER_SUI);
    let (_, blast_custody, rate, _, blast_supply) = custody.vault_custody_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 2);
    assert_pool(
        &blast_custody,
        MIST_PER_SUI,
        0,
        BOOTSTRAP + DEPOSIT,
        BOOTSTRAP + DEPOSIT,
    );
    assert_eq!(blast_supply, BOOTSTRAP + DEPOSIT);

    fixture.end();
}

#[test]
fun sync_keeps_idle_sui_liquid_after_the_validator_left() {
    let mut fixture = start_unwound_vault(0);
    let amount = 2 * MIST_PER_SUI;
    let assets_before;
    fixture.next_tx!(USER, |f| {
        assets_before = f.vault!().blast_custody_for_testing().pool_assets();
    });

    let custody = fixture.sync_with_idle_blast(amount);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(blast_custody.pool_assets(), assets_before + amount);
    assert_eq!(liquid, assets_before + amount);
    assert_eq!(pending, 0);
    assert_eq!(tokens, 0);
    assert_eq!(blast_supply, BOOTSTRAP + DEPOSIT);

    fixture.end();
}

#[test]
fun sync_preserves_departed_stake_until_an_isolated_retirement() {
    let mut fixture = start_vault_with_deposit();
    let pool = fixture.pool_id();
    fixture.remove_validator();
    fixture.advance_epoch();

    let custody = fixture.sync_with_idle_blast(2 * MIST_PER_SUI);
    let (_, blast, _, _, supply) = custody.vault_custody_fields();
    assert_eq!(events::collect<events::PoolUnwound>().length(), 0);
    let (liquid, _, tokens, _) = blast.ledger_totals_fields();
    assert_eq!(liquid, 2 * MIST_PER_SUI);
    assert!(tokens > 0);
    fixture.next_tx!(USER, |f| {
        f.vault!().retire_departed_validator(&f.version, f.system!(), pool, f.ctx!());
        let (_, after) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
        let (_, recovered, _, _, final_supply) = after.vault_custody_fields();
        assert_eq!(supply, final_supply);
        assert_eq!(recovered.pool_assets(), blast.pool_assets());
    });

    fixture.end();
}

/// The same validator address can return with a different staking pool. A
/// missing current entry for the immutable old pool must defer conversion and
/// delegation, so sync and redemption remain live without mixing pools.
#[test]
fun validator_address_reuse_cannot_mix_pools_or_brick_mutations() {
    let mut fixture = start_vault_with_deposit();
    let old_pool_id = fixture.pool_id();
    fixture.sync_with_idle_blast(MIST_PER_SUI);
    fixture.rejoin_validator_at_same_address();

    fixture.next_tx!(USER, |f| {
        let validator = f.runner.genesis_validator_addresses()[1];
        let new_pool_id = f.system!().validator_staking_pool_id(validator);
        assert!(new_pool_id != old_pool_id);
    });

    let custody = fixture.sync_with_idle_blast(MIST_PER_SUI);
    let (_, blast_custody, rate, _, blast_supply) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = blast_custody.ledger_totals_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 3);
    assert_eq!(liquid, MIST_PER_SUI);
    assert_eq!(pending, MIST_PER_SUI);
    assert!(tokens > 0);
    assert_eq!(blast_supply, BOOTSTRAP + DEPOSIT);

    fixture.advance_epoch();
    let custody = fixture.sync();
    let (_, blast_custody, rate, _, _) = custody.vault_custody_fields();
    let (liquid, pending, tokens, _) = blast_custody.ledger_totals_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 3);
    assert_eq!(liquid, MIST_PER_SUI);
    assert_eq!(pending, MIST_PER_SUI);
    assert!(tokens > 0);

    let (net, _) = fixture.redeem_blast(DEPOSIT);
    assert!(net > 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EWrongDelegationPool, location = blast_sui::vault)]
fun blast_request_rejects_a_reused_validator_address_with_a_new_pool() {
    let mut fixture = start_vault();
    fixture.rejoin_validator_at_same_address();
    fixture.request_blast(MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun pre_departure_receipt_claim_is_rejected_after_validator_address_reuse() {
    let mut fixture = start_vault();
    fixture.request_blast(2 * MIST_PER_SUI);
    fixture.rejoin_validator_at_same_address();
    fixture.claim_blast(0);
    fixture.end();
}

#[test]
fun pre_departure_receipt_cancellation_stays_live_after_validator_address_reuse() {
    let mut fixture = start_vault();
    fixture.request_blast(2 * MIST_PER_SUI);
    fixture.rejoin_validator_at_same_address();
    assert!(fixture.cancel_blast() >= 2 * MIST_PER_SUI);
    fixture.end();
}

#[test]
fun activated_receipt_claim_prices_after_staking_rewards_and_honors_minimum_output() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(1_000);
    fixture.sync();
    let principal = 2 * MIST_PER_SUI;
    fixture.request_blast(principal);
    fixture.advance_epoch();

    // Claim in the activation epoch. Native conversion floors both the token
    // quantity and its SUI value before the vault prices the new shares.
    let (_, blast, rate, _, blast_supply) = fixture.sync().vault_custody_fields();
    let (_, sui, tokens) = rate.exchange_rate_fields();
    let pool_tokens = principal.mul_div(tokens, sui);
    let contributed_sui = pool_tokens.mul_div(sui, tokens);
    let expected = contributed_sui.mul_div(blast_supply, blast.pool_assets());
    let (shares, custody) = fixture.claim_blast(expected);
    let (_, _, _, _, final_supply) = custody.vault_custody_fields();
    assert_eq!(shares, expected);
    assert!(shares < contributed_sui);
    assert_eq!(final_supply, blast_supply + shares);

    fixture.end();
}

/// A sweep rounds in favour of funSUI and leaves a few MIST of yield behind. A later sweep pays it to
/// every share, so a claim is priced as if blast custody already held it.
#[test]
fun a_claim_pays_for_the_yield_that_a_sweep_left_behind() {
    let mut fixture = start_vault();
    let reserve = constants::fun_rounding_reserve_mist!();
    let principal = 100_000 * MIST_PER_SUI;
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.advance_epoch_with_rewards(1_003);
    fixture.request_blast(principal);
    fixture.advance_epoch();

    let (fun_custody, blast, rate, fun_supply, blast_supply) =
        fixture.sync().vault_custody_fields();
    let unswept = fun_custody.pool_assets() - fun_supply - reserve;
    assert!(unswept > 0);
    let (_, sui, tokens) = rate.exchange_rate_fields();
    let contributed = principal.mul_div(tokens, sui).mul_div(sui, tokens);
    let expected = contributed.mul_div(blast_supply, blast.pool_assets() + unswept);
    assert!(expected < contributed.mul_div(blast_supply, blast.pool_assets()));
    let (shares, _) = fixture.claim_blast(expected);
    assert_eq!(shares, expected);
    fixture.end();
}

/// The remainder is a few MIST, so the test looks for a deposit whose shares it changes.
#[test]
fun an_instant_deposit_pays_for_the_yield_that_a_sweep_left_behind() {
    let mut fixture = start_vault();
    fixture.set_all_instant_terms(0, 2_500, 10_000, 7);
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.advance_epoch_with_rewards(1_003);
    // The reward leaves the lookback, so a deposit has no next posting to pay for.
    8u64.do!(|_| fixture.advance_epoch());

    let (fun_custody, blast, _, fun_supply, blast_supply) = fixture.sync().vault_custody_fields();
    let unswept =
        fun_custody.pool_assets() - fun_supply - constants::fun_rounding_reserve_mist!();
    let assets = blast.pool_assets();
    let mut amount = 10 * MIST_PER_SUI;
    while (
        amount.mul_div(blast_supply, assets + unswept) == amount.mul_div(blast_supply, assets)
    ) {
        amount = amount + 1;
    };
    let minted = fixture.instant(amount, 1);
    let (_, _, _, fee, charge, shares, _, _) = minted.instant_minted_fields();
    assert_eq!(fee + charge, 0);
    assert_eq!(shares, amount.mul_div(blast_supply, assets + unswept));
    fixture.end();
}

#[test]
fun rewards_from_both_ledgers_accrue_only_to_blast_custody() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);

    fixture.next_tx!(USER, |f| {
        f.vault!().sync(&f.version, f.system!(), f.ctx!());

        let swept = events::collect_one<events::FunYieldSwept>(0);
        let (liquid_sui, pool_tokens, swept_sui, _) = swept.fun_yield_swept_fields();
        assert_eq!(liquid_sui, 0);
        assert!(pool_tokens > 0);
        assert!(swept_sui > 0);

        let fun_custody = f.vault!().fun_custody_for_testing();
        let retained = 20 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!();
        assert!(fun_custody.pool_assets() >= retained);
        assert!(fun_custody.pool_assets() <= retained + 2);
        let blast_custody = f.vault!().blast_custody_for_testing();
        assert!(blast_custody.pool_assets() > BOOTSTRAP + swept_sui);
    });

    fixture.end();
}

#[test]
fun a_later_blast_sui_deposit_prices_on_blast_custody_and_unswept_yield() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();

    let deposit = 4 * MIST_PER_SUI;
    fixture.request_blast(deposit);
    fixture.advance_epoch();

    let (priced_assets, blast_supply);
    fixture.next_tx!(USER, |f| {
        let blast_assets = f.vault!().blast_custody_for_testing().pool_assets();
        let fun_assets = f.vault!().fun_custody_for_testing().pool_assets();
        let retained = 20 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!();
        priced_assets = blast_assets + fun_assets - retained;
        blast_supply = f.vault!().blast_supply_for_testing();
        assert!(blast_assets > BOOTSTRAP);
    });

    let (shares, custody) = fixture.claim_blast(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, principal, contributed, pool_tokens, emitted_shares, _) =
        claimed.blast_sui_deposit_claimed_fields();
    let expected_shares = math::blast_shares_out_down(contributed, priced_assets, blast_supply);
    let (_, blast_custody, _, _, final_supply) = custody.vault_custody_fields();
    let (_, pending, active_tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(principal, deposit);
    assert_eq!(shares, expected_shares);
    assert_eq!(emitted_shares, shares);
    assert!(shares < deposit);
    assert_eq!(pending, 0);
    assert!(active_tokens >= pool_tokens);
    assert_eq!(final_supply, blast_supply + shares);

    fixture.end();
}

#[test]
fun blast_exit_retains_the_fee_in_blast_custody() {
    let mut fixture = start_vault();
    let deposit = 4 * MIST_PER_SUI;
    let redeem_shares = MIST_PER_SUI;
    let (shares, _) = fixture.mint_blast(deposit);
    assert_eq!(shares, deposit);

    let (net, custody) = fixture.redeem_blast(redeem_shares);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    let (gross, fee, expected_net) = math::blast_redemption_quote(
        redeem_shares,
        BOOTSTRAP + deposit,
        BOOTSTRAP + deposit,
        constants::default_redeem_fee_bps!(),
    );
    assert_eq!(gross, redeem_shares);
    assert_eq!(fee, 200_000);
    assert_eq!(net, expected_net);
    assert!(blast_custody.pool_assets() >= BOOTSTRAP + deposit - net);
    assert!(blast_custody.pool_assets() <= BOOTSTRAP + deposit - net + 2);
    assert_eq!(blast_supply, BOOTSTRAP + deposit - redeem_shares);

    fixture.end();
}

#[test]
fun blast_exit_from_active_stake_preserves_the_remainder() {
    let mut fixture = start_vault_with_deposit();
    let (net, custody) = fixture.redeem_blast(4 * MIST_PER_SUI);

    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert_eq!(net, 4 * MIST_PER_SUI - 800_000);
    let (_, pending, tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(pending, 0);
    assert!(tokens > 0);
    assert!(blast_custody.pool_assets() >= BOOTSTRAP + DEPOSIT - net);
    assert!(blast_custody.pool_assets() <= BOOTSTRAP + DEPOSIT - net + 2);
    assert_eq!(blast_supply, BOOTSTRAP + DEPOSIT - 4 * MIST_PER_SUI);

    fixture.end();
}

/// One redemption consumes liquid first, then the whole pending receipt, then
/// only the active tokens needed for the remaining deficit.
#[test]
fun blast_redemption_can_draw_from_liquid_pending_and_active_in_one_call() {
    let mut fixture = start_vault_with_deposit();
    let (active_tokens_before, assets_before, supply_before);
    fixture.next_tx!(USER, |f| {
        f.vault!().add_blast_layers_for_testing(
            f.system!(),
            coin::mint_for_testing(2 * MIST_PER_SUI, f.ctx!()),
            coin::mint_for_testing(MIST_PER_SUI / 2, f.ctx!()),
            f.ctx!(),
        );
        let custody = f.vault!().blast_custody_for_testing();
        let (liquid, pending, active_tokens, _) = custody.ledger_totals_fields();
        assert_eq!(liquid, MIST_PER_SUI / 2);
        assert_eq!(pending, 2 * MIST_PER_SUI);
        assert!(active_tokens > 0);
        active_tokens_before = active_tokens;
        assets_before = custody.pool_assets();
        supply_before = f.vault!().blast_supply_for_testing();
    });

    let redeem_shares = 4 * MIST_PER_SUI;
    let (_, _, expected_net) = math::blast_redemption_quote(
        redeem_shares,
        assets_before,
        supply_before,
        constants::default_redeem_fee_bps!(),
    );
    assert!(expected_net > 2 * MIST_PER_SUI + MIST_PER_SUI / 2);
    let (net, custody) = fixture.redeem_blast(redeem_shares);
    let (_, blast_custody, _, _, _) = custody.vault_custody_fields();
    let (liquid, pending, active_tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(net, expected_net);
    assert_eq!(pending, 0);
    assert!(liquid < MIST_PER_SUI);
    assert!(active_tokens > 0);
    assert!(active_tokens < active_tokens_before);

    fixture.end();
}

#[test]
fun blast_exit_from_active_stake_pays_the_conservative_quote() {
    let mut fixture = start_vault_with_deposit();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);

    fixture.next_tx!(USER, |f| {
        f.vault!().sync(&f.version, f.system!(), f.ctx!());
        let blast_assets = f.vault!().blast_custody_for_testing().pool_assets();
        let blast_supply = f.vault!().blast_supply_for_testing();
        let fun_assets = f.vault!().fun_custody_for_testing().pool_assets();
        assert!(blast_assets > BOOTSTRAP + DEPOSIT);

        let mut blast_coin = f.take_blast_coin();
        let shares = 5 * MIST_PER_SUI;
        let redeem_coin = blast_coin.split(shares, f.ctx!());
        let (gross, fee, net) = math::blast_redemption_quote(
            shares,
            blast_assets,
            blast_supply,
            constants::default_redeem_fee_bps!(),
        );
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), redeem_coin, net, f.ctx!());

        assert_eq!(sui_out.value(), net);
        assert!(fee > 0);
        assert!(gross > shares);
        let blast_custody = f.vault!().blast_custody_for_testing();
        assert!(
            blast_custody.pool_assets()
                >= blast_assets - net - constants::native_redemption_rounding_margin!(),
        );
        assert!(blast_custody.pool_assets() <= blast_assets - net + 2);
        assert_eq!(f.vault!().blast_supply_for_testing(), blast_supply - shares);
        assert_eq!(f.vault!().fun_custody_for_testing().pool_assets(), fun_assets);

        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

/// Burning every redeemable share is still a partial, fee-paying exit: the
/// locked seed supply, its pro-rata backing, and the retained fee remain, and
/// fun custody keeps its native position because blast supply never reaches zero.
#[test]
fun redeeming_every_user_share_leaves_the_locked_supply_and_its_backing() {
    let mut fixture = start_vault_with_deposit();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.sync();

    let (blast_assets, locked_claim);
    fixture.next_tx!(USER, |f| {
        blast_assets = f.vault!().blast_custody_for_testing().pool_assets();
        assert!(blast_assets > BOOTSTRAP + DEPOSIT);
        locked_claim = math::blast_gross_sui_out_down(
            BOOTSTRAP,
            blast_assets,
            BOOTSTRAP + DEPOSIT,
        );
    });
    let (net, custody) = fixture.redeem_blast(DEPOSIT);

    let (fun_custody, blast_custody, _, fun_supply, blast_supply) = custody.vault_custody_fields();
    let (_, _, fun_tokens, _) = fun_custody.ledger_totals_fields();
    assert_eq!(blast_supply, BOOTSTRAP);
    assert!(net < blast_assets - locked_claim);
    assert!(blast_custody.pool_assets() > locked_claim);
    assert_eq!(fun_supply, 20 * MIST_PER_SUI);
    assert!(fun_tokens > 0);

    fixture.next_tx!(USER, |f| {
        assert!(!has_blast_coin(USER));
        assert_eq!(f.locked_blast_sui(), BOOTSTRAP);
        assert!(!f.vault!().pools_for_testing().is_empty());
    });

    // The locked supply keeps earning both ledgers' yield afterwards.
    fixture.advance_epoch_with_rewards(130);
    let synced = fixture.sync();
    let (_, blast_after, _, _, blast_supply) = synced.vault_custody_fields();
    assert_eq!(blast_supply, BOOTSTRAP);
    assert!(blast_after.pool_assets() > blast_custody.pool_assets());

    fixture.end();
}

/// Native redemption pays a few MIST less than the stake's value. Without a fee to cover it, the
/// redeemer receives that much less, so backing falls by exactly the gross claim.
#[test]
fun a_redeemer_bears_the_native_rounding_loss_when_there_is_no_fee() {
    let mut fixture = start_vault_with_deposit();
    fixture.set_redeem_fee_after_delay(0);
    fixture.advance_epoch_with_rewards(77);
    let mut before = fixture.sync();
    let mut total_loss = 0;
    vector[1_000_000_007, 333_333_337, 777_777_773, 1_234_567].do!(|shares| {
        let (_, old, _, _, supply) = before.vault_custody_fields();
        let gross = math::blast_gross_sui_out_down(shares, old.pool_assets(), supply);
        let (net, after) = fixture.redeem_blast(shares);
        assert_eq!(after.blast_totals().pool_assets(), old.pool_assets() - gross);
        total_loss = total_loss + gross - net;
        before = after;
    });
    assert!(total_loss > 0);
    fixture.end();
}

/// The loss is a floor under a small fee too: here the quoted fee is one MIST and the loss is more.
#[test]
fun a_native_loss_above_a_small_fee_raises_the_fee_to_the_loss() {
    let mut fixture = start_vault_with_deposit();
    fixture.advance_epoch_with_rewards(13);
    // Stake added at a rate above one gives principal and rewards separate remainders to round.
    fixture.mint_blast(3_000_000_007);
    fixture.advance_epoch_with_rewards(13);
    let mut before = fixture.sync();
    let mut raised = false;
    vector::tabulate!(40, |i| 101 + 61 * i).destroy!(|shares| {
        let (_, old, _, _, supply) = before.vault_custody_fields();
        let (gross, quoted_fee, _) = math::blast_redemption_quote(
            shares, old.pool_assets(), supply, 2,
        );
        assert_eq!(quoted_fee, 1);
        let (net, after) = fixture.redeem_blast(shares);
        let fee = gross - net;
        let loss = old.pool_assets() - net - after.blast_totals().pool_assets();
        assert_eq!(fee, quoted_fee.max(loss));
        raised = raised || fee > quoted_fee;
        before = after;
    });
    assert!(raised);
    fixture.end();
}

/// The minimum bounds what is paid, not the quote before native rounding.
#[test]
#[expected_failure(abort_code = errors::ESlippageExceeded, location = blast_sui::vault)]
fun a_native_loss_below_the_minimum_output_is_rejected() {
    let mut fixture = start_vault_with_deposit();
    fixture.set_redeem_fee_after_delay(0);
    fixture.advance_epoch_with_rewards(77);
    let (_, blast, _, _, supply) = fixture.sync().vault_custody_fields();
    let shares = 2_000_000_011;
    let gross = math::blast_gross_sui_out_down(shares, blast.pool_assets(), supply);

    fixture.next_tx!(USER, |f| {
        let mut blast_coin = f.take_blast_coin();
        let redeem_coin = blast_coin.split(shares, f.ctx!());
        let sui_out = f.vault!().redeem_blast_sui(
            &f.version, f.system!(), redeem_coin, gross, f.ctx!(),
        );
        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });
    fixture.end();
}

/// A payout that rounds away completely reports that, whatever the minimum.
#[test]
#[expected_failure(abort_code = errors::EZeroSuiAfterFee, location = blast_sui::vault)]
fun a_redemption_that_native_rounding_consumes_is_rejected() {
    let mut fixture = start_vault_with_deposit();
    fixture.set_redeem_fee_after_delay(0);
    fixture.advance_epoch_with_rewards(41);
    fixture.redeem_blast(1);
    fixture.end();
}

/// Even at a zero fee, a user can only ever withdraw its own pro-rata deposit;
/// the seed backing stays in blast custody through repeated full user exits.
#[test]
fun locked_backing_cannot_be_drained_by_user_redemptions() {
    let mut fixture = start_vault_with_deposit();
    fixture.set_redeem_fee_after_delay(0);

    let (net, custody) = fixture.redeem_blast(DEPOSIT);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert_eq!(net, DEPOSIT);
    let (_, pending, tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(pending, 0);
    assert!(tokens > 0);
    assert!(blast_custody.pool_assets() >= BOOTSTRAP);
    assert!(blast_custody.pool_assets() <= BOOTSTRAP + 3);
    assert_eq!(blast_supply, BOOTSTRAP);

    let (shares, _) = fixture.mint_blast(DEPOSIT);
    assert_eq!(shares, DEPOSIT);
    let (net, custody) = fixture.redeem_blast(DEPOSIT);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert_eq!(net, DEPOSIT);
    let (_, pending, tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(pending, 0);
    assert!(tokens > 0);
    assert!(blast_custody.pool_assets() >= BOOTSTRAP);
    assert!(blast_custody.pool_assets() <= BOOTSTRAP + 3);
    assert_eq!(blast_supply, BOOTSTRAP);

    fixture.next_tx!(USER, |f| {
        assert!(!has_blast_coin(USER));
        assert_eq!(f.locked_blast_sui(), BOOTSTRAP);
    });

    fixture.end();
}

#[test]
fun blast_sui_redemption_stays_live_after_the_validator_left() {
    let mut fixture = start_unwound_vault(0);
    let (net, custody) = fixture.redeem_blast(4 * MIST_PER_SUI);

    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert!(net > 0);
    assert_eq!(blast_supply, BOOTSTRAP + DEPOSIT - 4 * MIST_PER_SUI);
    let (liquid, pending, tokens, _) = blast_custody.ledger_totals_fields();
    assert_eq!(pending, 0);
    assert_eq!(tokens, 0);
    assert_eq!(liquid, blast_custody.pool_assets());

    fixture.end();
}

#[test]
fun validator_removal_unwinds_both_ledgers_and_records_the_unwind() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.remove_validator();
    fixture.advance_epoch();
    fixture.advance_epoch();

    fixture.next_tx!(USER, |f| {
        f.vault!().sync(&f.version, f.system!(), f.ctx!());

        let pool = f.vault!().pool_id_for_testing();
        f.vault!().retire_departed_validator(&f.version, f.system!(), pool, f.ctx!());
        assert!(f.vault!().pools_for_testing().is_empty());
        let unwound = events::collect_one<events::PoolUnwound>(0);
        let (_, custody) = unwound.pool_unwound_fields();
        let (fun_custody, blast_custody, _, fun_supply, blast_supply) =
            custody.vault_custody_fields();
        let (fun_liquid, fun_pending, fun_tokens, _) = fun_custody.ledger_totals_fields();
        let (blast_liquid, blast_pending, blast_tokens, _) = blast_custody.ledger_totals_fields();
        assert!(custody.vault_custody_pools().is_empty());
        assert_eq!(fun_pending + fun_tokens + blast_pending + blast_tokens, 0);
        assert!(fun_liquid >= 20 * MIST_PER_SUI);
        assert!(blast_liquid >= BOOTSTRAP);
        assert_eq!(fun_supply, 20 * MIST_PER_SUI);
        assert_eq!(blast_supply, BOOTSTRAP);
        assert_eq!(events::collect<events::VaultSynced>().length(), 1);
    });

    fixture.end();
}

#[test]
fun only_isolated_retirement_withdraws_pending_principal_from_both_ledgers() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.remove_validator();
    fixture.advance_epoch();
    let synced = fixture.sync();

    let (fun_before, blast_before, _, _, _) = synced.vault_custody_fields();
    assert_pool(&fun_before, constants::fun_rounding_reserve_mist!(), 20 * MIST_PER_SUI, 0, 0);
    assert_pool(&blast_before, 0, BOOTSTRAP, 0, 0);
    assert!(events::collect<events::PoolUnwound>().is_empty());

    let pool = fixture.pool_id();
    fixture.next_tx!(USER, |f| {
        f.vault!().retire_departed_validator(&f.version, f.system!(), pool, f.ctx!());
    });
    let (retired, custody) = events::collect_one<events::PoolUnwound>(0).pool_unwound_fields();
    assert_eq!(retired, pool);
    let (fun_custody, blast_custody, _, _, _) = custody.vault_custody_fields();
    assert_pool(&fun_custody, 20 * MIST_PER_SUI + constants::fun_rounding_reserve_mist!(), 0, 0, 0);
    assert_pool(&blast_custody, BOOTSTRAP, 0, 0, 0);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun blast_sui_mint_is_rejected_after_the_validator_left() {
    let mut fixture = start_unwound_vault(0);
    fixture.mint_blast(MIST_PER_SUI);
    fixture.end();
}

// Exchange-Rate Cache Tests

/// A rewarded epoch with no vault interaction followed by a safe-mode epoch leaves
/// the cache one rewarded epoch behind. Refresh recovers that observation.
#[test]
fun safe_mode_applies_the_last_unobserved_reward() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_safe_mode();

    fixture.next_tx!(USER, |f| {
        let stale_assets = f.vault!().blast_custody_for_testing().pool_assets();
        assert_eq!(stale_assets, BOOTSTRAP);

        f.vault!().sync(&f.version, f.system!(), f.ctx!());

        let pool_id = f.vault!().pool_id_for_testing();
        let rates = f.system!().pool_exchange_rates(&pool_id);
        assert!(!rates.contains(4));
        let cached = rates[2];
        let rewarded = rates[3];
        assert!(
            (rewarded.sui_amount() as u128) * (cached.pool_token_amount() as u128)
                > (cached.sui_amount() as u128) * (rewarded.pool_token_amount() as u128),
        );
        let (rate_epoch, rate_sui, rate_pool_tokens) =
            f.vault!().exchange_rate_for_testing().exchange_rate_fields();
        assert_eq!(rate_epoch, 3);
        assert_eq!(rate_sui, rewarded.sui_amount());
        assert_eq!(rate_pool_tokens, rewarded.pool_token_amount());
        assert!(f.vault!().blast_custody_for_testing().pool_assets() > stale_assets);
        assert_eq!(f.ctx!().epoch(), 4);
    });

    fixture.end();
}

#[test]
fun blast_sui_request_stays_open_while_the_cached_rate_is_not_current() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_safe_mode();

    let requested = fixture.request_blast(5 * MIST_PER_SUI);
    let (_, _, pool_id, principal, activation_epoch, _) =
        requested.blast_sui_deposit_requested_fields();
    assert_eq!(pool_id, fixture.pool_id());
    assert_eq!(principal, 5 * MIST_PER_SUI);
    assert_eq!(activation_epoch, 5);
    assert_eq!(fixture.cancel_blast(), 5 * MIST_PER_SUI);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun safe_mode_rejects_blast_claims_while_only_the_locked_seed_supply_exists() {
    let mut fixture = start_vault();
    fixture.request_blast(5 * MIST_PER_SUI);
    fixture.advance_epoch_safe_mode();
    fixture.claim_blast(0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun safe_mode_rejects_blast_claims_while_user_shares_are_outstanding() {
    let mut fixture = start_vault_with_deposit();
    fixture.request_blast(5 * MIST_PER_SUI);
    fixture.advance_epoch_safe_mode();
    fixture.claim_blast(0);
    fixture.end();
}

#[test]
fun redemptions_and_fun_mints_stay_live_while_the_cached_rate_is_not_current() {
    let mut fixture = start_vault_with_deposit();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_safe_mode();

    let custody = fixture.redeem_fun(6 * MIST_PER_SUI);
    let (fun_custody, _, rate, fun_supply, _) = custody.vault_custody_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 4);
    assert_eq!(fun_supply, 14 * MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);

    let custody = fixture.mint_fun(MIST_PER_SUI);
    let (fun_custody, _, _, fun_supply, _) = custody.vault_custody_fields();
    assert_eq!(fun_supply, 15 * MIST_PER_SUI);
    assert!(fun_custody.pool_assets() >= fun_supply);

    // The blast exit is quoted on the cached conservative valuation.
    fixture.next_tx!(USER, |f| {
        let blast_assets = f.vault!().blast_custody_for_testing().pool_assets();
        let blast_supply = f.vault!().blast_supply_for_testing();
        let shares = 2 * MIST_PER_SUI;
        let (_, _, net) = math::blast_redemption_quote(
            shares,
            blast_assets,
            blast_supply,
            constants::default_redeem_fee_bps!(),
        );

        let mut blast_coin = f.take_blast_coin();
        let redeem_coin = blast_coin.split(shares, f.ctx!());
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), redeem_coin, net, f.ctx!());

        assert_eq!(sui_out.value(), net);
        assert_eq!(f.vault!().blast_supply_for_testing(), blast_supply - shares);
        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

#[test]
fun a_safe_mode_request_claims_when_the_next_normal_epoch_refreshes_the_cache() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_safe_mode();
    fixture.sync();
    fixture.request_blast(5 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(130);

    let (blast_assets, blast_supply);
    fixture.next_tx!(USER, |f| {
        f.vault!().sync(&f.version, f.system!(), f.ctx!());

        let pool_id = f.vault!().pool_id_for_testing();
        let pool_rate = f.system!().pool_exchange_rates(&pool_id)[5];
        let (rate_epoch, rate_sui, rate_pool_tokens) =
            f.vault!().exchange_rate_for_testing().exchange_rate_fields();
        assert_eq!(rate_epoch, 5);
        assert_eq!(rate_sui, pool_rate.sui_amount());
        assert_eq!(rate_pool_tokens, pool_rate.pool_token_amount());
        blast_assets = f.vault!().blast_custody_for_testing().pool_assets();
        blast_supply = f.vault!().blast_supply_for_testing();
        let (_, _, tokens, active_sui) = f.vault!().blast_custody_for_testing().ledger_totals_fields();
        assert_eq!(active_sui, tokens.mul_div(pool_rate.sui_amount(), pool_rate.pool_token_amount()));
        assert!(blast_assets > BOOTSTRAP);
    });

    let (shares, _) = fixture.claim_blast(0);
    let claimed = events::collect_one<events::BlastSuiDepositClaimed>(0);
    let (_, _, _, contributed, _, _, _) = claimed.blast_sui_deposit_claimed_fields();
    let fair_shares = math::blast_shares_out_down(contributed, blast_assets, blast_supply);
    assert_eq!(shares, fair_shares);
    assert!(shares < 5 * MIST_PER_SUI);

    fixture.end();
}

#[test]
fun skipped_epochs_refresh_to_the_current_rate_and_convert_pending_stake() {
    let mut fixture = start_vault();
    fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_with_rewards(130);

    fixture.next_tx!(USER, |f| {
        let fun_custody = f.vault!().fun_custody_for_testing();
        assert_pool(&fun_custody, constants::fun_rounding_reserve_mist!(), 20 * MIST_PER_SUI, 0, 0);
        let blast_custody = f.vault!().blast_custody_for_testing();
        assert_pool(&blast_custody, 0, BOOTSTRAP, 0, 0);
    });

    let synced = fixture.sync();

    let (fun_custody, blast_custody, rate, _, _) = synced.vault_custody_fields();
    let (_, fun_pending, fun_tokens, _) = fun_custody.ledger_totals_fields();
    let (_, blast_pending, blast_tokens, _) = blast_custody.ledger_totals_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 4);
    assert_eq!(fun_pending + blast_pending, 0);
    assert!(fun_tokens > 0 && blast_tokens > 0);
    assert!(blast_custody.pool_assets() > BOOTSTRAP);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::ESlippageExceeded, location = blast_sui::vault)]
fun blast_sui_redemption_rejects_output_below_minimum_before_burning() {
    let mut fixture = start_vault_with_deposit();

    fixture.next_tx!(USER, |f| {
        let mut blast_coin = f.take_blast_coin();
        let redeem_coin = blast_coin.split(5 * MIST_PER_SUI, f.ctx!());
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), redeem_coin, 5 * MIST_PER_SUI, f.ctx!());

        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::ESlippageExceeded, location = blast_sui::vault)]
fun blast_sui_claim_rejects_shares_below_minimum_without_consuming_the_receipt() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    fixture.request_blast(MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.claim_blast(MIST_PER_SUI);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroAmount, location = blast_sui::vault)]
fun zero_blast_sui_redemption_is_rejected() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), coin::zero(f.ctx!()), 0, f.ctx!());

        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

/// The smallest successful post-fee redemption pays exactly one MIST.
#[test]
fun two_mist_blast_redemption_pays_one_mist_after_the_fee() {
    let mut fixture = start_vault_with_deposit();

    fixture.next_tx!(USER, |f| {
        let mut blast_coin = f.take_blast_coin();
        let two_mist = blast_coin.split(2, f.ctx!());
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), two_mist, 1, f.ctx!());

        assert_eq!(sui_out.value(), 1);
        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EZeroSuiAfterFee, location = blast_sui::vault)]
fun one_mist_blast_redemption_cannot_burn_for_zero_sui_after_fee() {
    let mut fixture = start_vault_with_deposit();

    fixture.next_tx!(USER, |f| {
        let mut blast_coin = f.take_blast_coin();
        let one_mist = blast_coin.split(1, f.ctx!());
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), one_mist, 0, f.ctx!());

        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_vault_mutation() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().sync(&f.version, f.system!(), f.ctx!());
    });

    fixture.end();
}

// Instant issuance

#[test]
fun instant_mint_retains_the_whole_fee_for_seed_and_existing_user() {
    let mut fixture = start_deep_vault();
    let before = fixture.sync();
    let pick = fixture.pool_id();
    let minted = fixture.instant(DEPOSIT + 1, 7_982_722_764);
    let (pool, amount, bps, fee, charge, shares, delegated, after) = minted.instant_minted_fields();

    assert_eq!(pool, pick);
    assert_eq!(amount, DEPOSIT + 1);
    assert_eq!(bps, 20);
    assert_eq!(fee, 16_000_001);
    // Recent epochs posted no rewards, so there is no next posting to pay for.
    assert_eq!(charge, 0);
    assert_eq!(delegated, amount);
    assert_eq!(shares, 7_982_722_764);
    assert_eq!(before.blast_reserve_sui(), after.blast_reserve_sui());
    assert_eq!(before.fun_totals(), after.fun_totals());
    let (_, blast, _, fun_supply, supply) = after.vault_custody_fields();
    assert_eq!(fun_supply, 0);
    assert_eq!(supply, 107_982_722_764);
    let assets = blast.pool_assets();
    assert_eq!(assets, 108_000_000_001);
    // Independently floor each owner's marked value. The seed and USER split the fee.
    assert_eq!(assets.mul_div(DEEP_BOOTSTRAP, supply), 92_014_720_001);
    assert_eq!(assets.mul_div(DEPOSIT, supply), 8_001_280_000);
    assert_eq!(assets.mul_div(shares, supply), 7_983_999_999);
    assert_eq!(fixture.sync(), after);
    let (paid, _) = fixture.redeem_blast(DEPOSIT);
    assert_eq!(paid, 7_999_679_744);
    fixture.end();
}

#[test]
fun instant_mint_refreshes_both_ledgers_before_pricing_and_sync_is_idempotent() {
    let mut fixture = start_deep_vault();
    fixture.mint_fun(5 * MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.advance_epoch_with_rewards(130);
    fixture.advance_epoch_with_rewards(130);

    let minted = fixture.instant(DEPOSIT, 1);
    let (_, _, _, fee, charge, shares, _, after) = minted.instant_minted_fields();
    let (fun_ledger, blast, _, fun_supply, supply) = after.vault_custody_fields();
    assert_eq!(fun_supply, 5 * MIST_PER_SUI);
    assert!(fun_ledger.pool_assets() >= fun_supply);
    let old_assets = blast.pool_assets() - DEPOSIT;
    let old_supply = DEEP_BOOTSTRAP + DEPOSIT;
    assert!(old_assets > old_supply);
    assert_eq!(supply, old_supply + shares);
    assert_eq!(fee, 16_000_000);
    assert!(charge > 0);
    let num = ((DEPOSIT - fee - charge) as u128) * (old_supply as u128);
    let price = ((old_assets + fee + charge) as u128);
    assert!((shares as u128) * price <= num);
    assert!(((shares + 1) as u128) * price > num);
    assert_eq!(fixture.sync(), after);
    assert_eq!(fixture.sync(), after);
    fixture.end();
}

#[test]
fun instant_repeat_depositor_earns_the_second_fee_only_on_earlier_shares() {
    let mut fixture = start_deep_vault();
    let first = fixture.instant(MIST_PER_SUI, 1);
    let (_, _, _, _, _, first_out, _, _) = first.instant_minted_fields();
    assert_eq!(first_out, 997_980_040);
    let second = fixture.instant(MIST_PER_SUI, 1);
    let (_, _, _, _, _, second_out, _, after) = second.instant_minted_fields();
    assert_eq!(second_out, 997_960_278);
    let (_, blast, _, _, supply) = after.vault_custody_fields();
    assert_eq!(supply, DEEP_BOOTSTRAP + DEPOSIT + first_out + second_out);
    assert_eq!(blast.pool_assets(), 102 * MIST_PER_SUI);
    fixture.advance_epoch();
    let settled = fixture.sync();
    assert_eq!(settled.blast_totals().pool_assets(), 102 * MIST_PER_SUI);
    assert_eq!(fixture.sync(), settled);
    fixture.end();
}

/// A late deposit leaves earlier shares worth at least what they would be had nobody deposited.
/// Most of the posting comes from funSUI backing, which blast backing alone would not show.
#[test]
fun an_instant_deposit_leaves_earlier_shares_their_next_posting() {
    let mut fixture = start_rewarded_vault();
    let deposit = 10 * MIST_PER_SUI;
    let (_, blast, _, _, supply) = fixture.sync().vault_custody_fields();
    let assets = blast.pool_assets();

    let minted = fixture.instant(deposit, 1);
    let (_, _, _, fee, charge, shares, _, _) = minted.instant_minted_fields();
    fixture.advance_epoch_with_rewards(EPOCH_REWARD);
    let (_, blast, _, _, _) = fixture.sync().vault_custody_fields();

    // The deposit was still pending, so earlier stake earned all of this.
    let posting = blast.pool_assets() - assets - deposit;
    assert!(posting > fee);
    let waiting_value = assets + posting;
    assert!(blast.pool_assets().mul_div(supply, supply + shares) >= waiting_value);
    assert!(blast.pool_assets().mul_div(shares, supply + shares) <= deposit);

    // A 5 bps fee alone would have sold part of that posting to the depositor.
    let flat_fee = deposit / 2_000;
    assert!(charge > flat_fee);
    let flat_shares = math::blast_shares_out_down(deposit - flat_fee, assets + flat_fee, supply);
    assert!(blast.pool_assets().mul_div(supply, supply + flat_shares) < waiting_value);

    fixture.end();
}

/// The estimate takes the largest of several epochs, so a quiet one does not hide the rewards.
#[test]
fun one_epoch_without_rewards_does_not_lower_the_posting_charge() {
    let mut fixture = start_rewarded_vault();
    let (_, _, _, _, usual, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    fixture.advance_epoch_with_rewards(EPOCH_REWARD);
    fixture.advance_epoch();
    let (_, _, _, _, after_quiet, _, _, _) = fixture
        .instant(MIST_PER_SUI, 1)
        .instant_minted_fields();

    assert!(usual > 0);
    // Only the slightly larger backing moves it.
    assert!(after_quiet.diff(usual) <= usual / 10);
    fixture.end();
}

/// The limit counts every deposit of the epoch and leaves them out of its own base, so neither
/// repeated calls nor a second account gets past ten percent.
#[test]
fun instant_deposits_fill_the_epoch_limit_exactly_and_it_renews() {
    let mut fixture = start_deep_vault();
    fixture.instant(6 * MIST_PER_SUI, 1);
    fixture.instant(4 * MIST_PER_SUI, 1);

    fixture.advance_epoch();
    // The base now includes the earlier ten SUI.
    fixture.instant(11 * MIST_PER_SUI, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInstantDepositLimitExceeded, location = blast_sui::vault)]
fun one_instant_deposit_cannot_exceed_the_epoch_limit() {
    let mut fixture = start_deep_vault();
    fixture.instant(10 * MIST_PER_SUI + 1, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInstantDepositLimitExceeded, location = blast_sui::vault)]
fun splitting_instant_deposits_cannot_exceed_the_epoch_limit() {
    let mut fixture = start_deep_vault();
    fixture.instant(9 * MIST_PER_SUI, 1);
    fixture.instant(MIST_PER_SUI + 1, 1);
    fixture.end();
}

/// With a single rate entry no posting was ever seen, so the route stays shut instead of
/// assuming that the next one is zero.
#[test]
#[expected_failure(abort_code = errors::EMissingRewardHistory, location = blast_sui::vault)]
fun instant_mint_requires_reward_history() {
    let mut fixture = start_vault();
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// Safe mode writes no rates. The rewards after a gap that began before the lookback are still
/// measured from the rate before it, so the route opens at their full charge.
#[test]
fun instant_mint_charges_for_the_posting_after_a_gap_longer_than_the_lookback() {
    let mut fixture = start_deep_vault();
    constants::default_reward_lookback_epochs!().do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch_with_rewards(EPOCH_REWARD);
    let (_, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert!(growth > 0);
    let (_, _, _, _, charge, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    assert!(charge > 0);
    fixture.end();
}

/// A mint alone cannot finish more than one bounded search or commit a partial record.
#[test]
#[expected_failure(abort_code = errors::EMissingRewardHistory, location = blast_sui::vault)]
fun instant_mint_stays_shut_after_a_gap_longer_than_the_rate_search() {
    let mut fixture = start_deep_vault();
    let gap = constants::default_reward_lookback_epochs!() + constants::rate_lookback_epochs!();
    gap.do!(|_| fixture.advance_epoch_safe_mode());
    let (_, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert_eq!(growth, 0);
    fixture.advance_epoch();
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

#[test]
fun a_keeper_search_lets_the_next_mint_finish_pricing_a_long_gap() {
    let mut fixture = start_deep_vault();
    let gap = constants::default_reward_lookback_epochs!() + constants::rate_lookback_epochs!();
    gap.do!(|_| fixture.advance_epoch_safe_mode());
    fixture.record_growth();
    fixture.advance_epoch_with_rewards(EPOCH_REWARD);
    fixture.record_growth();
    let (_, _, _, _, charge, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    assert!(charge > 0);
    fixture.end();
}

#[test]
fun instant_mint_counts_a_gap_inside_the_lookback_as_one_posting() {
    let mut fixture = start_deep_vault();
    (constants::default_reward_lookback_epochs!() - 1).do!(|_| fixture.advance_epoch_safe_mode());
    fixture.advance_epoch();
    fixture.record_growth();
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EValidatorNotAccepted, location = blast_sui::vault)]
fun instant_mint_requires_an_admitted_pool() {
    let mut fixture = start_unwound_vault(0);
    fixture.instant(DEPOSIT, 1);
    fixture.end();
}

#[test]
fun instant_fee_replacement_restarts_the_wait_and_does_not_change_other_fees() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(&f.version, &fee_admin(), 1, 1_000, 10_500, 30, &clock);
        clock.set_for_testing(10);
        f.vault!().schedule_instant_terms(&f.version, &fee_admin(), 100, 1_000, 10_500, 30, &clock);
        let proposals = event::events_by_type<DelayedScheduled<vault::BlastSuiInstantTermsKey, vault::BlastSuiInstantTerms>>();
        let (parent, _, value, delay, ready) = proposals[1].delayed_scheduled_fields();
        assert_eq!(parent, object::id(f.vault!()));
        assert_eq!(value, vault::instant_terms_for_testing(100, 1_000, 10_500, 30));
        assert_eq!(delay, DELAY_MS);
        assert_eq!(ready, DELAY_MS + 10);
        clock.set_for_testing(ready);
        f.vault!().apply_instant_terms(&f.version, &clock);
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), 2);
        clock.destroy_for_testing();
    });
    let minted = fixture.instant(MIST_PER_SUI, 989_010_989);
    let (_, _, bps, fee, charge, shares, _, _) = minted.instant_minted_fields();
    assert_eq!(charge, 0);
    assert_eq!(bps, 100);
    assert_eq!(fee, 10_000_000);
    assert_eq!(shares, 989_010_989);
    fixture.end();
}

#[test]
fun instant_stop_keeps_ordinary_receipt_mint_free() {
    let mut fixture = start_vault();
    fixture.pause(constants::instant_mint_pause_bit!());
    let (shares, _) = fixture.mint_blast(DEPOSIT);
    assert_eq!(shares, DEPOSIT);
    fixture.end();
}

#[test]
fun instant_mint_can_reopen_independently_after_an_emergency_stop() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.set_validator_delay(DELAY_MS);
    fixture.pause(constants::instant_mint_pause_bit!());
    fixture.unpause(constants::instant_mint_pause_bit!());
    let minted = fixture.instant(MIST_PER_SUI, 997_800_439);
    let (_, _, bps, fee, charge, shares, _, _) = minted.instant_minted_fields();
    assert_eq!(charge, 0);
    assert_eq!(bps, 20);
    assert_eq!(fee, 2_000_000);
    assert_eq!(shares, 997_800_439);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EUnguardedDelay, location = blast_sui::vault)]
fun instant_release_requires_a_guarded_validator_delay() {
    let mut fixture = start_vault();
    fixture.pause(constants::instant_mint_pause_bit!());
    fixture.unpause(constants::instant_mint_pause_bit!());
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun releasing_only_the_instant_bit_respects_a_pending_claim_stop() {
    let mut fixture = start_vault();
    fixture.set_validator_delay(DELAY_MS);
    fixture.pause(constants::instant_mint_pause_bit!() | constants::blast_claim_pause_bit!());
    fixture.unpause(constants::instant_mint_pause_bit!());
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun instant_mint_obeys_the_request_stop() {
    let mut fixture = start_vault();
    fixture.pause(2);
    fixture.instant(0, 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun instant_mint_obeys_the_claim_stop() {
    let mut fixture = start_vault();
    fixture.pause(4);
    fixture.instant(0, 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun instant_mint_obeys_the_instant_stop() {
    let mut fixture = start_vault();
    fixture.pause(8);
    fixture.instant(0, 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun instant_mint_checks_version_before_pauses() {
    let mut fixture = start_vault();
    fixture.pause(8);
    fixture.version.set_version_for_testing(2);
    fixture.instant(0, 0);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EBlastDepositBelowNativeMinimum, location = blast_sui::vault)]
fun instant_mint_rejects_small_inputs() {
    let mut fixture = start_vault();
    fixture.instant(MIST_PER_SUI - 1, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::ESlippageExceeded, location = blast_sui::vault)]
fun instant_mint_rejects_an_old_minimum_after_a_fee_increase() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(&f.version, &fee_admin(), 100, 1_000, 10_500, 30, &clock);
        clock.set_for_testing(DELAY_MS);
        f.vault!().apply_instant_terms(&f.version, &clock);
        clock.destroy_for_testing();
    });
    // The original 20 bps quote exceeds the new 100 bps output of 989,010,989.
    fixture.instant(MIST_PER_SUI, 997_800_439);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::ESlippageExceeded, location = blast_sui::vault)]
fun instant_mint_enforces_output_limit() {
    let mut fixture = start_vault();
    fixture.advance_epoch();
    fixture.instant(MIST_PER_SUI, 997_800_440);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EStaleExchangeRate, location = blast_sui::vault)]
fun instant_mint_requires_current_rates() {
    let mut fixture = start_vault();
    fixture.advance_epoch_safe_mode();
    fixture.instant(DEPOSIT, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_fee_rejects_above_cap() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(&f.version, &fee_admin(), 101, 1_000, 10_500, 30, &clock);
        clock.destroy_for_testing();
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed)]
fun instant_fee_waits_the_full_delay() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(&f.version, &fee_admin(), 50, 1_000, 10_500, 30, &clock);
        clock.set_for_testing(DELAY_MS - 1);
        f.vault!().apply_instant_terms(&f.version, &clock);
        clock.destroy_for_testing();
    });
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed)]
fun instant_fee_can_be_cancelled_when_ready() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(&f.version, &fee_admin(), 50, 1_000, 10_500, 30, &clock);
        clock.set_for_testing(DELAY_MS);
        f.vault!().cancel_instant_terms(&f.version, &cancel_admin());
        f.vault!().apply_instant_terms(&f.version, &clock);
        clock.destroy_for_testing();
    });
    fixture.end();
}

/// Defaults are a 0.2% fee, 10% epoch limit, 1.05 multiplier and 30-epoch lookback.
#[test]
fun instant_terms_start_at_their_defaults() {
    let mut fixture = start_vault();
    fixture.next_tx!(OWNER, |f| {
        assert_eq!(
            f.vault!().applied_instant_terms_for_testing(),
            vault::instant_terms_for_testing(20, 1_000, 10_500, 30),
        );
    });
    fixture.end();
}

#[test]
fun instant_terms_accept_both_ends_of_every_range() {
    let mut fixture = start_vault();
    fixture.set_all_instant_terms(0, 1, 10_000, 7);
    fixture.set_all_instant_terms(100, 2_500, 20_000, 90);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_terms_reject_a_zero_limit() {
    let mut fixture = start_vault();
    fixture.set_instant_terms(5, 0, 10_500);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_terms_reject_a_limit_above_a_quarter() {
    let mut fixture = start_vault();
    fixture.set_instant_terms(5, 2_501, 10_500);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_terms_reject_a_multiplier_below_one() {
    let mut fixture = start_vault();
    fixture.set_instant_terms(5, 1_000, 9_999);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_terms_reject_a_multiplier_above_two() {
    let mut fixture = start_vault();
    fixture.set_instant_terms(5, 1_000, 20_001);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_terms_reject_a_lookback_below_a_week() {
    let mut fixture = start_vault();
    fixture.set_lookback(6);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidInstantTerms, location = blast_sui::vault)]
fun instant_terms_reject_a_lookback_above_ninety_epochs() {
    let mut fixture = start_vault();
    fixture.set_lookback(91);
    fixture.end();
}

/// A shorter lookback forgets an older posting at once. The vault keeps the record, so returning
/// to the longer one needs no new recording.
#[test]
fun the_lookback_can_shrink_and_grow_back_over_the_kept_history() {
    let mut fixture = start_rewarded_vault();
    10u64.do!(|_| fixture.advance_epoch());
    fixture.record_growth();
    let (_, _, _, _, charge, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    assert!(charge > 0);

    fixture.set_lookback(7);
    let (_, _, _, _, charge, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    assert_eq!(charge, 0);

    fixture.set_lookback(30);
    let (_, _, _, _, charge, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    assert!(charge > 0);
    fixture.end();
}

/// A lookback that reaches past the recorded history extends it backwards. Batches complete it
/// and bring an older posting into the estimate.
#[test]
fun a_lookback_beyond_the_history_is_recorded_backwards_in_batches() {
    let mut fixture = start_rewarded_vault();
    40u64.do!(|_| fixture.advance_epoch());
    let (epoch, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert_eq!(growth, 0);

    fixture.set_lookback(60);
    let mut from = epoch - constants::default_reward_lookback_epochs!() + 1;
    let mut growth = 0;
    loop {
        let recorded = fixture.record_growth_up_to(10);
        if (recorded.is_empty()) break;
        let reached = recorded[0].reward_growth_recorded_from();
        assert!(reached < from && from - reached <= 10);
        let (through, largest) = recorded[0].reward_growth_recorded_fields();
        assert_eq!(through, epoch);
        (from, growth) = (reached, largest);
    };
    assert!(from <= epoch.saturating_sub(59).max(1));
    assert!(growth > 0);
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// Safe mode left the recorded lookback without any posting. A longer one still reaches the last
/// posting before it.
#[test]
fun a_longer_lookback_reaches_a_posting_before_an_empty_record() {
    let mut fixture = start_rewarded_vault();
    let gap = constants::default_reward_lookback_epochs!() + 2;
    gap.do!(|_| fixture.advance_epoch_safe_mode());
    let (_, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert_eq!(growth, 0);

    fixture.set_lookback(60);
    let (_, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert!(growth > 0);
    assert!(fixture.record_growth().is_empty());
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EMissingRewardHistory, location = blast_sui::vault)]
fun a_lookback_beyond_the_history_shuts_the_route_until_recorded() {
    let mut fixture = start_rewarded_vault();
    40u64.do!(|_| fixture.advance_epoch());
    fixture.record_growth();
    fixture.set_lookback(60);
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// After 100 recorded epochs the vault serves the longest lookback without a new pass.
#[test]
fun the_kept_history_serves_the_longest_lookback() {
    let mut fixture = start_rewarded_vault();
    10u64.do!(|_| {
        10u64.do!(|_| fixture.advance_epoch());
        fixture.record_growth();
    });
    fixture.set_lookback(90);
    assert!(fixture.record_growth().is_empty());
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// Twenty percent of the 100 SUI backing.
#[test]
fun a_higher_limit_admits_more_instant_deposits() {
    let mut fixture = start_deep_vault();
    fixture.set_instant_terms(5, 2_000, 10_500);
    fixture.instant(20 * MIST_PER_SUI, 1);
    fixture.end();
}

/// A new limit also counts what the epoch already took.
#[test]
#[expected_failure(abort_code = errors::EInstantDepositLimitExceeded, location = blast_sui::vault)]
fun a_lower_limit_counts_earlier_deposits_of_the_epoch() {
    let mut fixture = start_deep_vault();
    fixture.instant(5 * MIST_PER_SUI, 1);
    fixture.set_instant_terms(5, 500, 10_500);
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// Doubling the multiplier doubles the estimate, so the charge nearly doubles.
#[test]
fun the_reward_multiplier_scales_the_posting_charge() {
    let mut fixture = start_rewarded_vault();
    fixture.set_instant_terms(5, 1_000, 10_000);
    let (_, _, _, _, single, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();
    fixture.set_instant_terms(5, 1_000, 20_000);
    let (_, _, _, _, double, _, _, _) = fixture.instant(MIST_PER_SUI, 1).instant_minted_fields();

    assert!(single > 0);
    assert!(double > single * 19 / 10 && double <= single * 2);
    fixture.end();
}

/// The keeper call records once. Later calls and deposits of the epoch reuse the value.
#[test]
fun reward_growth_is_recorded_once_per_epoch() {
    let mut fixture = start_rewarded_vault();
    let first = fixture.record_growth();
    assert_eq!(first.length(), 1);
    let (epoch, growth) = first[0].reward_growth_recorded_fields();
    assert!(growth > 0);
    assert!(fixture.record_growth().is_empty());

    fixture.instant(MIST_PER_SUI, 1);
    assert!(events::collect<events::RewardGrowthRecorded>().is_empty());

    fixture.advance_epoch();
    let next = fixture.record_growth();
    let (next_epoch, next_growth) = next[0].reward_growth_recorded_fields();
    assert_eq!(next_epoch, epoch + 1);
    // The epoch without rewards does not lower it.
    assert_eq!(next_growth, growth);
    fixture.end();
}

/// A missed keeper call changes nothing: the first deposit records the same growth itself.
#[test]
fun an_instant_deposit_records_the_growth_when_no_keeper_did() {
    let mut fixture = start_rewarded_vault();
    let (epoch, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();

    fixture.advance_epoch();
    fixture.instant(MIST_PER_SUI, 1);
    let recorded = events::collect<events::RewardGrowthRecorded>();
    assert_eq!(recorded.length(), 1);
    let (next_epoch, next_growth) = recorded[0].reward_growth_recorded_fields();
    assert_eq!(next_epoch, epoch + 1);
    assert_eq!(next_growth, growth);
    assert!(fixture.record_growth().is_empty());
    fixture.end();
}

/// A posting counts for exactly 30 epochs and then leaves the window.
#[test]
fun reward_growth_forgets_a_posting_after_the_lookback() {
    let mut fixture = start_rewarded_vault();
    let (_, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();

    // The last posting landed at this epoch, so it stays through the next 29.
    (constants::default_reward_lookback_epochs!() - 1).do!(|_| fixture.advance_epoch());
    let (_, last) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert!(last > 0 && last <= growth);

    fixture.advance_epoch();
    let (_, expired) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert_eq!(expired, 0);
    fixture.end();
}

/// Batches of any size end at the same value as one call, and each resumes after the last.
#[test]
fun reward_growth_recorded_in_batches_matches_one_call() {
    let mut fixture = start_rewarded_vault();
    (constants::default_reward_lookback_epochs!() - 3).do!(|_| fixture.advance_epoch());
    let mut batches = 0u64;
    let (mut reached, mut growth) = (0u64, 0u64);
    loop {
        let recorded = fixture.record_growth_up_to(7);
        if (recorded.is_empty()) break;
        let (through, largest) = recorded[0].reward_growth_recorded_fields();
        assert!(reached == 0 || through - reached <= 7);
        (reached, growth) = (through, largest);
        batches = batches + 1;
    };
    // Thirty epochs take five calls of seven.
    assert_eq!(batches, 5);
    assert_eq!(growth, fixture.largest_native_growth());
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// For random runs of postings, the kept ones give the same maximum as all of them, for every
/// lookback. Small values make ties common.
#[test]
fun kept_postings_hold_the_largest_of_every_lookback() {
    let mut seed = 3;
    40u64.do!(|length| {
        let growths = vector::tabulate!(length, |_| {
            seed = next_random(seed);
            (seed >> 32) % 16
        });
        let largest = vault::largest_growths_for_testing(growths);
        length.do!(|start| {
            let mut expected = 0;
            (length - start).do!(|i| expected = growths[start + i].max(expected));
            assert_eq!(largest[start], expected);
        });
    });
}

/// Steady or rising rewards need one kept posting. Falling ones need them all.
#[test]
fun kept_postings_stay_few() {
    let mut fixture = start_rewarded_vault();
    fixture.record_growth();
    20u64.do!(|_| {
        fixture.advance_epoch();
        fixture.record_growth_up_to(1);
    });
    // The last rewarded posting and the latest empty one.
    fixture.next_tx!(USER, |f| assert!(f.vault!().reward_postings_kept_for_testing() <= 4));
    fixture.end();
}

/// The largest argument records only up to this epoch.
#[test]
fun a_batch_larger_than_the_history_stops_at_this_epoch() {
    let mut fixture = start_rewarded_vault();
    let recorded = fixture.record_growth_up_to(std::u64::max_value!());
    let (through, growth) = recorded[0].reward_growth_recorded_fields();
    fixture.next_tx!(USER, |f| assert_eq!(through, f.ctx!().epoch()));
    assert_eq!(growth, fixture.largest_native_growth());
    assert!(fixture.record_growth_up_to(std::u64::max_value!()).is_empty());
    fixture.end();
}

#[test]
fun an_empty_batch_records_nothing() {
    let mut fixture = start_rewarded_vault();
    assert!(fixture.record_growth_up_to(0).is_empty());
    assert_eq!(fixture.record_growth().length(), 1);
    fixture.end();
}

/// Ten missed epochs are within what one deposit reads by itself.
#[test]
fun an_instant_deposit_catches_up_ten_epochs() {
    let mut fixture = start_rewarded_vault();
    fixture.record_growth();
    constants::instant_catch_up_epochs!().do!(|_| fixture.advance_epoch());
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EMissingRewardHistory, location = blast_sui::vault)]
fun an_instant_deposit_refuses_to_catch_up_eleven_epochs() {
    let mut fixture = start_rewarded_vault();
    fixture.record_growth();
    (constants::instant_catch_up_epochs!() + 1).do!(|_| fixture.advance_epoch());
    fixture.instant(MIST_PER_SUI, 1);
    fixture.end();
}

/// After a pause longer than the lookback, recording restarts from the native tables. Rewards of
/// the skipped epochs are not added to the first recorded posting.
#[test]
fun reward_growth_restarts_after_a_pause_longer_than_the_lookback() {
    let mut fixture = start_rewarded_vault();
    fixture.record_growth();
    3u64.do!(|_| fixture.advance_epoch_with_rewards(EPOCH_REWARD));
    constants::default_reward_lookback_epochs!().do!(|_| fixture.advance_epoch());
    let (_, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert_eq!(growth, 0);
    fixture.end();
}

/// Safe mode writes no entry, so the epoch is recorded as empty and the keeper call still works.
#[test]
fun reward_growth_can_be_recorded_in_safe_mode() {
    let mut fixture = start_rewarded_vault();
    let (epoch, growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    fixture.advance_epoch_safe_mode();
    let (next_epoch, next_growth) = fixture.record_growth()[0].reward_growth_recorded_fields();
    assert_eq!(next_epoch, epoch + 1);
    assert_eq!(next_growth, growth);
    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EVersionMismatch, location = blast_admin::package_version)]
fun reward_growth_requires_the_current_version() {
    let mut fixture = start_vault();
    fixture.version.set_version_for_testing(2);
    fixture.record_growth();
    fixture.end();
}

// Fee Tests

/// A zero rate is the only fee-free user redemption; every other exit retains its fee.
#[test]
fun a_fee_change_applies_after_its_delay_and_later_exits_use_and_retain_it() {
    let mut fixture = start_vault();
    fixture.mint_blast(4 * MIST_PER_SUI);

    fixture.next_tx!(OWNER, |f| {
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), constants::default_redeem_fee_bps!());
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_redeem_fee(
            &f.version,
            &fee_admin(),
            constants::max_redeem_fee_bps!(),
            DELAY_MS,
            &clock,
        );
        // Scheduling changes nothing until the delay elapses and someone applies it.
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), constants::default_redeem_fee_bps!());

        clock.set_for_testing(DELAY_MS);
        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();

        let (parent, _, old_fee, new_fee, delay_ms) = fee_applied().delayed_applied_fields();
        assert_eq!(parent, object::id(f.vault!()));
        assert_eq!(old_fee, constants::default_redeem_fee_bps!());
        assert_eq!(new_fee, constants::max_redeem_fee_bps!());
        assert_eq!(delay_ms, DELAY_MS);
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), constants::max_redeem_fee_bps!());
    });

    let (assets_before, supply_before);
    fixture.next_tx!(USER, |f| {
        assets_before = f.vault!().blast_custody_for_testing().pool_assets();
        supply_before = f.vault!().blast_supply_for_testing();
    });
    let (_, fee, expected_net) = math::blast_redemption_quote(
        MIST_PER_SUI,
        assets_before,
        supply_before,
        constants::max_redeem_fee_bps!(),
    );
    let (net, custody) = fixture.redeem_blast(MIST_PER_SUI);
    let (_, blast_custody, _, _, _) = custody.vault_custody_fields();
    assert_eq!(fee, 10_000_000);
    assert_eq!(net, expected_net);
    assert!(blast_custody.pool_assets() >= assets_before - net);

    fixture.set_redeem_fee_after_delay(0);
    fixture.next_tx!(OWNER, |f| assert_eq!(f.vault!().redeem_fee_bps_for_testing(), 0));

    // The retained fee raised assets per share, and a zero rate charges nothing.
    let (assets_before, supply_before);
    fixture.next_tx!(USER, |f| {
        assets_before = f.vault!().blast_custody_for_testing().pool_assets();
        supply_before = f.vault!().blast_supply_for_testing();
    });
    let (gross, fee, expected_net) =
        math::blast_redemption_quote(MIST_PER_SUI, assets_before, supply_before, 0);
    let (net, custody) = fixture.redeem_blast(MIST_PER_SUI);
    let (_, blast_custody, _, _, _) = custody.vault_custody_fields();
    assert!(gross > MIST_PER_SUI);
    assert_eq!(fee, 0);
    assert_eq!(net, expected_net);
    assert!(blast_custody.pool_assets() >= assets_before - net);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::ERedeemFeeAboveMaximum, location = blast_sui::vault)]
fun fee_above_the_immutable_maximum_is_rejected() {
    let mut fixture = start_vault();

    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_redeem_fee(
            &f.version,
            &fee_admin(),
            constants::max_redeem_fee_bps!() + 1,
            DELAY_MS,
            &clock,
        );
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EUnchanged, location = blast_admin::delayed)]
fun unchanged_fee_and_delay_are_rejected() {
    let mut fixture = start_vault();

    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_redeem_fee(
            &f.version,
            &fee_admin(),
            constants::default_redeem_fee_bps!(),
            DELAY_MS,
            &clock,
        );
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENotReady, location = blast_admin::delayed)]
fun a_fee_change_waits_the_full_applied_delay_even_toward_a_shorter_delay() {
    let mut fixture = start_vault();
    fixture.set_fee_delay(2 * DELAY_MS);

    fixture.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_redeem_fee(
            &f.version,
            &fee_admin(),
            constants::max_redeem_fee_bps!(),
            DELAY_MS,
            &clock,
        );
        clock.set_for_testing(2 * DELAY_MS - 1);
        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

/// Applying takes no role: a user with no admin witness applies a ready change.
#[test]
fun anyone_applies_a_ready_fee_change() {
    let mut fixture = start_vault();
    fixture.schedule_fee_change(constants::max_redeem_fee_bps!(), DELAY_MS);

    fixture.next_tx!(USER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        clock.set_for_testing(DELAY_MS);
        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), constants::max_redeem_fee_bps!());
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::ENoPending, location = blast_admin::delayed)]
/// Cancellation discards even a ready fee change, so it can no longer apply.
fun cancellation_discards_a_ready_fee_change() {
    let mut fixture = start_vault();
    fixture.schedule_fee_change(constants::max_redeem_fee_bps!(), DELAY_MS);

    fixture.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        clock.set_for_testing(DELAY_MS);
        f.vault!().cancel_redeem_fee(&f.version, &cancel_admin());
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), constants::default_redeem_fee_bps!());

        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

/// A delay-only change keeps the fee, then governs the next change.
#[test]
fun a_delay_change_keeps_the_fee_and_governs_the_next_change() {
    let mut fixture = start_vault();
    let next_delay_ms = 2 * DELAY_MS;
    fixture.set_fee_delay(next_delay_ms);

    fixture.next_tx!(OWNER, |f| {
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), constants::default_redeem_fee_bps!());
        assert_eq!(f.vault!().redeem_fee_delay_ms_for_testing(), next_delay_ms);

        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_redeem_fee(
            &f.version,
            &fee_admin(),
            constants::max_redeem_fee_bps!(),
            next_delay_ms,
            &clock,
        );
        clock.destroy_for_testing();

        let (parent, _, fee, delay_ms, ready_at_ms) = fee_scheduled().delayed_scheduled_fields();
        assert_eq!(parent, object::id(f.vault!()));
        assert_eq!(fee, constants::max_redeem_fee_bps!());
        assert_eq!(delay_ms, next_delay_ms);
        assert_eq!(ready_at_ms, next_delay_ms);
    });

    fixture.end();
}

// Version Tests

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_fee_scheduling_before_its_cap() {
    let mut fixture = start_vault();

    fixture.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().schedule_redeem_fee(
            &f.version,
            &fee_admin(),
            constants::max_redeem_fee_bps!() + 1,
            DELAY_MS,
            &clock,
        );
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_fee_application_before_its_readiness() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_fee_cancellation_before_its_pending_check() {
    let mut fixture = start_vault();

    fixture.next_tx!(OWNER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().cancel_redeem_fee(&f.version, &cancel_admin());
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_create_before_its_supply_checks() {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.version.set_version_for_testing(2);
        f.create_vault(validator, pool_id, BOOTSTRAP, 1);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_a_paused_fun_mint_before_its_pause_check() {
    let mut fixture = start_vault();
    fixture.pause(constants::fun_mint_pause_bit!());

    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        let pick = f.pick();
        let fun_coin = f.vault!().mint_fun_sui(
            &f.version,
            f.system!(),
            pick,
            coin::zero(f.ctx!()),
            f.ctx!(),
        );
        destroy(fun_coin);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_fun_redemption_before_its_amount_check() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        let sui_out = f.vault!().redeem_fun_sui(
            &f.version,
            f.system!(),
            coin::zero(f.ctx!()),
            f.ctx!(),
        );
        destroy(sui_out);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_a_blast_request_before_its_minimum_check() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        let pick = f.pick();
        let receipt = f.vault!().request_blast_sui(
            &f.version,
            f.system!(),
            pick,
            coin::zero(f.ctx!()),
            f.ctx!(),
        );
        receipt.keep(f.ctx!());
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_a_blast_claim_before_its_binding_checks() {
    let mut fixture = start_vault();
    fixture.request_blast(DEPOSIT);
    fixture.advance_epoch();

    fixture.next_tx!(USER, |f| {
        let receipt = f.runner.scenario_mut().take_from_sender<BlastSuiDepositReceipt>();
        f.version.set_version_for_testing(2);
        let blast_coin = f.vault!().claim_blast_sui(&f.version, f.system!(), receipt, 0, f.ctx!());
        destroy(blast_coin);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_blast_redemption_before_its_amount_check() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        let sui_out = f.vault!().redeem_blast_sui(
            &f.version,
            f.system!(),
            coin::zero(f.ctx!()),
            0,
            f.ctx!(),
        );
        destroy(sui_out);
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_a_fun_top_up_before_its_amount_check() {
    let mut fixture = start_vault();

    fixture.next_tx!(USER, |f| {
        f.version.set_version_for_testing(2);
        f.vault!().top_up_fun_reserve(&f.version, coin::zero(f.ctx!()));
    });

    fixture.end();
}

#[test]
#[expected_failure(
    abort_code = blast_admin::errors::EVersionMismatch,
    location = blast_admin::package_version,
)]
fun stale_package_version_rejects_unpause_before_its_guard_check() {
    let mut fixture = start_vault();

    fixture.next_tx!(OWNER, |f| {
        let package_admin = blast_sui_package::package_admin_for_testing(f.ctx!());
        f.version.set_version_for_testing(2);
        f.vault!().unpause(
            &mut f.version,
            &unpause_admin(),
            &package_admin,
            constants::fun_mint_pause_bit!(),
        );
        destroy(package_admin);
    });

    fixture.end();
}

// Pause Tests

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun a_paused_fun_mint_is_rejected_before_its_amount_check() {
    let mut fixture = start_vault();
    fixture.pause(constants::fun_mint_pause_bit!());

    fixture.next_tx!(USER, |f| {
        let pick = f.pick();
        let fun_coin = f.vault!().mint_fun_sui(
            &f.version,
            f.system!(),
            pick,
            coin::zero(f.ctx!()),
            f.ctx!(),
        );
        destroy(fun_coin);
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun a_paused_blast_request_is_rejected_before_its_minimum_check() {
    let mut fixture = start_vault();
    fixture.pause(constants::blast_request_pause_bit!());

    fixture.next_tx!(USER, |f| {
        let pick = f.pick();
        let receipt = f.vault!().request_blast_sui(
            &f.version,
            f.system!(),
            pick,
            coin::zero(f.ctx!()),
            f.ctx!(),
        );
        receipt.keep(f.ctx!());
    });

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPaused, location = blast_admin::package_version)]
fun a_paused_blast_claim_is_rejected_before_its_activation_check() {
    let mut fixture = start_vault();
    fixture.request_blast(DEPOSIT);
    fixture.pause(constants::blast_claim_pause_bit!());

    fixture.claim_blast(0);

    fixture.end();
}

/// Each bit stops only its own deposit path.
#[test]
fun a_fun_mint_pause_leaves_blast_deposits_open() {
    let mut fixture = start_vault();
    fixture.pause(constants::fun_mint_pause_bit!());

    fixture.mint_blast(DEPOSIT);

    fixture.end();
}

#[test]
fun a_blast_request_pause_leaves_fun_mints_and_claims_open() {
    let mut fixture = start_vault();
    fixture.request_blast(DEPOSIT);
    fixture.advance_epoch();
    fixture.pause(constants::blast_request_pause_bit!());

    fixture.mint_fun(MIST_PER_SUI);
    fixture.claim_blast(0);

    fixture.end();
}

#[test]
fun a_blast_claim_pause_leaves_fun_mints_and_requests_open() {
    let mut fixture = start_vault();
    fixture.pause(constants::blast_claim_pause_bit!());

    fixture.mint_fun(MIST_PER_SUI);
    fixture.request_blast(DEPOSIT);

    fixture.end();
}

/// Every exit, top-up and sync stays live while every deposit path is paused, and
/// an unclaimed receipt still cancels to native SUI.
#[test]
fun exits_stay_live_while_every_deposit_path_is_paused() {
    let mut fixture = start_vault_with_deposit();
    fixture.mint_fun(3 * MIST_PER_SUI);
    fixture.request_blast(DEPOSIT);
    fixture.pause(constants::valid_pause_bits!());

    fixture.redeem_fun(MIST_PER_SUI);
    let (net, _) = fixture.redeem_blast(DEPOSIT / 2);
    assert!(net > 0);
    fixture.next_tx!(USER, |f| {
        f.vault!().top_up_blast_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(1, f.ctx!()));
    });
    fixture.sync();
    assert_eq!(fixture.cancel_blast(), DEPOSIT);

    fixture.end();
}

/// The fee delay needs no setup, so guarding the validator delay is enough to open deposits.
#[test]
fun a_paused_deployment_can_open_deposits_after_vault_creation() {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        package_admin::pause(&mut f.version, &pause_admin(), constants::valid_pause_bits!());
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    let mut fixture = fixture.into_vault_fixture();
    fixture.set_validator_delay(DELAY_MS);
    fixture.unpause(constants::valid_pause_bits!());
    assert_eq!(fixture.version.paused_for_testing(), 0);
    fixture.mint_fun(MIST_PER_SUI);
    fixture.advance_epoch();
    fixture.instant(MIST_PER_SUI, 997_800_439);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EIncompatibleUpgradePolicy, location = blast_sui::vault)]
fun incompatible_upgrade_cap_blocks_deposit_release() {
    let mut fixture = start_vault();
    fixture.set_validator_delay(DELAY_MS);
    fixture.pause(constants::valid_pause_bits!());
    fixture.next_tx!(OWNER, |f| {
        let admin = blast_sui_package::narrowed_admin_for_testing(f.ctx!());
        f.vault!().unpause(&mut f.version, &unpause_admin(), &admin, constants::fun_mint_pause_bit!());
        destroy(admin);
    });
    fixture.end();
}

#[test]
fun guarded_capless_admin_can_still_release_deposits() {
    let mut fixture = start_vault();
    fixture.set_validator_delay(DELAY_MS);
    fixture.pause(constants::valid_pause_bits!());
    fixture.next_tx!(OWNER, |f| {
        let mut admin = blast_sui_package::package_admin_for_testing(f.ctx!());
        admin.make_immutable_for_testing(
            &blast_acl::witness_for_testing(),
            blast_sui_package::package_witness(),
            &f.version,
            f.ctx!(),
        );
        f.vault!().unpause(&mut f.version, &unpause_admin(), &admin, constants::fun_mint_pause_bit!());
        destroy(admin);
    });
    fixture.mint_fun(MIST_PER_SUI);
    fixture.end();
}

#[test]
/// Release clears only the requested bits once the delay is guarded.
fun unpause_releases_only_the_requested_bits() {
    let mut fixture = start_vault();
    fixture.set_validator_delay(DELAY_MS);
    fixture.pause(constants::valid_pause_bits!());

    fixture.unpause(constants::fun_mint_pause_bit!());

    fixture.next_tx!(OWNER, |f| {
        assert_eq!(
            f.version.paused_for_testing(),
            constants::blast_request_pause_bit!() | constants::blast_claim_pause_bit!()
                | constants::instant_mint_pause_bit!(),
        );
    });
    fixture.mint_fun(MIST_PER_SUI);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EDelayBelowMinimum, location = blast_sui::vault)]
fun a_zero_fee_delay_is_rejected() {
    let mut fixture = start_vault();

    fixture.schedule_fee_change(constants::default_redeem_fee_bps!(), 0);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = errors::EDelayBelowMinimum, location = blast_sui::vault)]
/// The minimum also binds after the applied delay was raised above it.
fun a_fee_delay_one_millisecond_below_the_minimum_is_rejected() {
    let mut fixture = start_vault();
    fixture.set_fee_delay(2 * DELAY_MS);

    fixture.schedule_fee_change(constants::max_redeem_fee_bps!(), DELAY_MS - 1);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EInvalidPauseBits, location = blast_admin::package_version)]
fun unpause_rejects_an_undefined_bit() {
    let mut fixture = start_vault();
    fixture.set_validator_delay(DELAY_MS);

    fixture.unpause(16);

    fixture.end();
}

#[test]
#[expected_failure(abort_code = blast_admin::errors::EPauseUnchanged, location = blast_admin::package_version)]
fun unpause_rejects_bits_that_are_not_set() {
    let mut fixture = start_vault();
    fixture.set_validator_delay(DELAY_MS);

    fixture.unpause(constants::fun_mint_pause_bit!());

    fixture.end();
}

// Replay Tests

#[test]
fun every_mutation_emits_a_custody_snapshot_that_replays_to_live_state() {
    let mut fixture = start_vault();
    let after_fun_mint = fixture.mint_fun(20 * MIST_PER_SUI);
    fixture.advance_epoch();
    let after_first_sync = fixture.sync();
    fixture.advance_epoch_with_rewards(130);
    let (shares, after_blast_mint) = fixture.mint_blast(2 * MIST_PER_SUI);
    let after_fun_redeem = fixture.redeem_fun(7 * MIST_PER_SUI);
    let exit_shares = shares / 2;
    let (net, after_blast_redeem) = fixture.redeem_blast(exit_shares);
    let after_top_up = fixture.top_up_fun(MIST_PER_SUI / 2);
    let after_last_sync = fixture.sync();

    let reserve = constants::fun_rounding_reserve_mist!();
    let (fun_custody, blast_custody, rate, fun_supply, blast_supply) =
        after_fun_mint.vault_custody_fields();
    assert_pool(&fun_custody, reserve, 20 * MIST_PER_SUI, 0, 0);
    assert_pool(&blast_custody, 0, BOOTSTRAP, 0, 0);
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 1);
    assert_eq!(fun_supply, 20 * MIST_PER_SUI);
    assert_eq!(blast_supply, BOOTSTRAP);

    let (fun_custody, blast_custody, rate, _, _) = after_first_sync.vault_custody_fields();
    let (_, _, fun_tokens, fun_active) = fun_custody.ledger_totals_fields();
    let (_, _, blast_tokens, blast_active) = blast_custody.ledger_totals_fields();
    assert_eq!(fun_tokens, 20 * MIST_PER_SUI);
    assert_eq!(fun_active, 20 * MIST_PER_SUI);
    assert_eq!(blast_tokens, BOOTSTRAP);
    assert_eq!(blast_active, BOOTSTRAP);
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 2);

    let (fun_custody, blast_custody, rate, fun_supply, blast_supply) =
        after_blast_mint.vault_custody_fields();
    let (_, blast_pending, blast_tokens, blast_active) = blast_custody.ledger_totals_fields();
    let (rate_epoch, _, _) = rate.exchange_rate_fields();
    assert_eq!(rate_epoch, 4);
    assert!(shares < 2 * MIST_PER_SUI);
    assert_eq!(blast_pending, 0);
    assert!(blast_tokens > BOOTSTRAP);
    assert!(blast_active > BOOTSTRAP);
    assert!(fun_custody.pool_assets() >= 20 * MIST_PER_SUI + reserve);
    assert_eq!(fun_supply, 20 * MIST_PER_SUI);
    assert_eq!(blast_supply, BOOTSTRAP + shares);

    let (fun_custody, _, _, fun_supply, _) = after_fun_redeem.vault_custody_fields();
    let (fun_liquid, fun_pending, _, _) = fun_custody.ledger_totals_fields();
    assert_eq!(fun_supply, 13 * MIST_PER_SUI);
    assert!(fun_liquid <= constants::native_redemption_rounding_margin!() + 2);
    assert_eq!(fun_pending, 0);

    let (_, blast_before_top_up, _, fun_supply, blast_supply) =
        after_blast_redeem.vault_custody_fields();
    assert!(net > 0);
    assert_eq!(fun_supply, 13 * MIST_PER_SUI);
    assert_eq!(blast_supply, BOOTSTRAP + shares - exit_shares);

    let (_, blast_after_top_up, _, fun_supply, blast_supply) =
        after_top_up.vault_custody_fields();
    assert_eq!(blast_after_top_up, blast_before_top_up);
    assert_eq!(after_top_up.fun_standby_sui(), MIST_PER_SUI / 2);
    assert_eq!(fun_supply, 13 * MIST_PER_SUI);
    assert_eq!(blast_supply, BOOTSTRAP + shares - exit_shares);

    fixture.next_tx!(USER, |f| {
        assert_custody_matches(&after_last_sync, f.vault!());
        assert_eq!(f.vault!().fun_supply_for_testing(), 13 * MIST_PER_SUI);
        assert_eq!(f.vault!().blast_supply_for_testing(), BOOTSTRAP + shares - exit_shares);
    });

    fixture.end();
}

/// The fee rate replays from the creation fact plus ordered applied-change facts.
#[test]
fun fee_rate_replays_from_creation_and_change_facts() {
    let mut fixture = start_create();
    let validator = fixture.validator();
    let created;

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        created = f.create_vault(validator, pool_id, BOOTSTRAP, 0);
    });

    let mut fixture = fixture.into_vault_fixture();
    let (_, _, _, _, _, _, mut replayed_fee, _) = created.vault_created_fields();
    let (shares, _) = fixture.mint_blast(DEPOSIT);

    fixture.set_redeem_fee_after_delay(constants::max_redeem_fee_bps!());
    let (_, _, old_fee, new_fee, _) = fee_applied().delayed_applied_fields();
    assert_eq!(old_fee, replayed_fee);
    replayed_fee = new_fee;

    fixture.next_tx!(USER, |f| {
        let mut blast_coin = f.take_blast_coin();
        let redeem_coin = blast_coin.split(shares / 2, f.ctx!());
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), redeem_coin, 0, f.ctx!());

        transfer::public_transfer(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });
    let redeemed = events::collect_one<events::BlastSuiRedeemed>(0);
    let (_, gross, fee, _, _) = redeemed.blast_sui_redeemed_fields();
    assert_eq!(fee, math::blast_redeem_fee_up(gross, replayed_fee));

    fixture.next_tx!(USER, |f| {
        assert_eq!(f.vault!().redeem_fee_bps_for_testing(), replayed_fee);
    });

    fixture.end();
}

/// Seeded mint, redeem, top-up, reward, and sync sequences preserve the fun
/// 1:1 backing everywhere and the sweep retention target after every sync.
#[test]
fun random_sequences_preserve_fun_backing_and_the_sweep_bound() {
    let mut seed = 0x5EED_B1A5_7000_0001;
    let reserve = constants::fun_rounding_reserve_mist!();
    let mut fixture = start_vault_with_deposit();
    // Value of USER's most recent funSUI coin object and the live supply.
    let mut top_fun = 0;
    let mut fun_total = 0;

    30u64.do!(|_| {
        seed = next_random(seed);
        let op = seed % 5;
        let synced = op >= 3;
        let custody = if (op == 0) {
            let amount = 1 + seed % (2 * MIST_PER_SUI);
            top_fun = amount;
            fun_total = fun_total + amount;
            fixture.mint_fun(amount)
        } else if (op == 1 && top_fun > 1) {
            let amount = 1 + seed % (top_fun - 1);
            top_fun = top_fun - amount;
            fun_total = fun_total - amount;
            fixture.redeem_fun(amount)
        } else if (op == 2) {
            fixture.top_up_fun(1 + seed % MIST_PER_SUI)
        } else {
            if (op == 3) fixture.advance_epoch_with_rewards(130);
            fixture.sync()
        };

        let (fun_custody, blast_custody, rate, fun_supply, blast_supply) =
            custody.vault_custody_fields();
        assert_eq!(fun_supply, fun_total);
        assert!(fun_custody.pool_assets() >= fun_supply);
        assert!(blast_custody.pool_assets() > 0);
        assert!(blast_supply >= BOOTSTRAP);
        if (synced) {
            // Post-sweep retention: at most one floored pool token of surplus
            // stays behind beyond the supply plus the rounding reserve.
            let (_, rate_sui, rate_pool_tokens) = rate.exchange_rate_fields();
            let slack = math::conversion_loss_bound_up(rate_sui, rate_pool_tokens) + 1;
            // The run never funds the standby, so nothing is owed to it.
            assert!(fun_custody.pool_assets() <= fun_supply + reserve + slack);
        };
    });

    fixture.end();
}

// === Test Helpers ===

/// Runs `$fn` as one transaction with the shared system state borrowed.
macro fun create_next_tx(
    $fixture: &mut CreateFixture,
    $sender: address,
    $fn: |&mut CreateFixture|,
) {
    let fixture = $fixture;

    fixture.runner.set_sender($sender);
    fixture.system_state.fill(fixture.runner.scenario_mut().take_shared<SuiSystemState>());
    $fn(fixture);
    test_scenario::return_shared(fixture.system_state.extract());
}

macro fun create_ctx($fixture: &mut CreateFixture): &mut TxContext {
    let fixture = $fixture;

    fixture.runner.ctx()
}

macro fun create_system($fixture: &mut CreateFixture): &mut SuiSystemState {
    let fixture = $fixture;

    fixture.system_state.borrow_mut()
}

/// Runs `$fn` as one transaction with the shared vault and system state borrowed.
macro fun vault_next_tx(
    $fixture: &mut VaultFixture,
    $sender: address,
    $fn: |&mut VaultFixture|,
) {
    let fixture = $fixture;

    fixture.runner.set_sender($sender);
    fixture.system_state.fill(fixture.runner.scenario_mut().take_shared<SuiSystemState>());
    fixture.vault.fill(fixture.runner.scenario_mut().take_shared<Vault>());
    $fn(fixture);
    test_scenario::return_shared(fixture.vault.extract());
    test_scenario::return_shared(fixture.system_state.extract());
}

macro fun vault_ctx($fixture: &mut VaultFixture): &mut TxContext {
    let fixture = $fixture;

    fixture.runner.ctx()
}

macro fun vault_vault($fixture: &mut VaultFixture): &mut Vault {
    let fixture = $fixture;

    fixture.vault.borrow_mut()
}

macro fun vault_system($fixture: &mut VaultFixture): &mut SuiSystemState {
    let fixture = $fixture;

    fixture.system_state.borrow_mut()
}

/// Two genesis validators with 100 SUI each, advanced once so both pools have a rate entry.
fun start_create(): CreateFixture {
    let mut fixture = start_create_in_genesis_epoch();
    fixture.advance_epoch();
    fixture
}

/// Stops before the first epoch change, while genesis pool rate entries are still zero.
fun start_create_in_genesis_epoch(): CreateFixture {
    let mut runner = test_runner::new()
        .validators(
            vector[
                validator_builder::new().initial_stake(100),
                validator_builder::new().initial_stake(100),
            ],
        )
        .build();
    runner.scenario_mut().create_system_objects();
    let version = blast_sui_package::version_for_testing(runner.ctx());

    CreateFixture { runner, version, system_state: option::none() }
}

/// OWNER seeds the shared vault against the second genesis validator with `bootstrap` plus both reserves.
///
/// The `bootstrap` shares are locked at `@0x0`; nobody holds redeemable blastSUI yet.
fun start_vault_with_bootstrap(bootstrap: u64): VaultFixture {
    let mut fixture = start_create();
    let validator = fixture.validator();

    fixture.next_tx!(OWNER, |f| {
        let pool_id = f.system!().validator_staking_pool_id(validator);
        f.create_vault(validator, pool_id, bootstrap, 0);
    });

    fixture.into_vault_fixture()
}

/// The standard vault: ten SUI of locked bootstrap backing and no redeemable shares.
fun start_vault(): VaultFixture {
    start_vault_with_bootstrap(BOOTSTRAP)
}

/// The standard vault plus USER's activated and claimed `DEPOSIT`.
///
/// Both native stakes are active in blast custody, and USER's coin is the only
/// redeemable blastSUI.
fun start_vault_with_deposit(): VaultFixture {
    let mut fixture = start_vault();
    let (shares, custody) = fixture.mint_blast(DEPOSIT);
    let (_, blast_custody, _, _, blast_supply) = custody.vault_custody_fields();
    assert_eq!(shares, DEPOSIT);
    assert_pool(&blast_custody, 0, 0, BOOTSTRAP + DEPOSIT, BOOTSTRAP + DEPOSIT);
    assert_eq!(blast_supply, BOOTSTRAP + DEPOSIT);

    fixture
}

/// The standard vault with 100 SUI of active backing and two posted rates, so the instant route
/// takes ten SUI per epoch.
fun start_deep_vault(): VaultFixture {
    let mut fixture = start_vault_with_bootstrap(DEEP_BOOTSTRAP);
    let (shares, _) = fixture.mint_blast(DEPOSIT);
    assert_eq!(shares, DEPOSIT);
    fixture
}

/// The deep vault beside ten times as much funSUI backing, after three equal postings.
fun start_rewarded_vault(): VaultFixture {
    let mut fixture = start_deep_vault();
    fixture.mint_fun(1_000 * MIST_PER_SUI);
    fixture.advance_epoch();
    3u64.do!(|_| {
        fixture.advance_epoch_with_rewards(EPOCH_REWARD);
        fixture.sync();
    });
    fixture
}

/// A deposit-funded vault with `fun_amount` funSUI whose validator left the active set and was unwound.
fun start_unwound_vault(fun_amount: u64): VaultFixture {
    let mut fixture = start_vault_with_deposit();
    if (fun_amount > 0) {
        fixture.mint_fun(fun_amount);
    };
    fixture.advance_epoch();
    fixture.sync();
    let id = fixture.pool_id();
    fixture.remove_validator();
    fixture.advance_epoch();
    fixture.next_tx!(USER, |f| {
        f.vault!().retire_departed_validator(&f.version, f.system!(), id, f.ctx!());
    });
    fixture.sync();

    fixture
}

fun create_end(self: CreateFixture) {
    let CreateFixture { runner, version, system_state } = self;

    destroy(version);
    system_state.destroy_none();
    runner.finish();
}

fun vault_end(self: VaultFixture) {
    let VaultFixture {
        runner,
        version,
        vault,
        system_state,
    } = self;

    destroy(version);
    vault.destroy_none();
    system_state.destroy_none();
    runner.finish();
}

/// The fixed vault validator: the second genesis validator.
fun validator(self: &CreateFixture): address {
    self.runner.genesis_validator_addresses()[1]
}

/// Calls `vault::create` with a seed of `bootstrap` plus the fun reserve, optionally with pre-minted funSUI.
///
/// `create` returns nothing; the minted seed shares are locked at `@0x0` by the vault itself.
fun create_vault(
    self: &mut CreateFixture,
    _validator: address,
    pool_id: ID,
    bootstrap: u64,
    fun_premint: u64,
): events::VaultCreated {
    let (mut fun_cap, fun_metadata_cap) = fun_sui::new_for_testing(self.ctx!());
    let (blast_cap, blast_metadata_cap) = blast_coin::new_for_testing(self.ctx!());
    let premint = fun_cap.mint(fun_premint, self.ctx!());
    let mut display_registry = self.runner.scenario_mut().take_shared<DisplayRegistry>();
    let clock = clock::create_for_testing(self.ctx!());
    vault::create(
        &self.version,
        self.system!(),
        &mut display_registry,
        fun_cap,
        blast_cap,
        fun_metadata_cap,
        blast_metadata_cap,
        coin::mint_for_testing(
            bootstrap + constants::fun_rounding_reserve_mist!() + constants::blast_rounding_reserve_mist!(),
            self.ctx!(),
        ),
        pool_id,
        &clock,
        self.ctx!(),
    );

    clock.destroy_for_testing();
    test_scenario::return_shared(display_registry);
    destroy(premint);
    events::collect_one<events::VaultCreated>(0)
}

fun into_vault_fixture(self: CreateFixture): VaultFixture {
    let CreateFixture { mut runner, version, system_state } = self;
    system_state.destroy_none();
    runner.set_sender(OWNER);

    VaultFixture {
        runner,
        version,
        vault: option::none(),
        system_state: option::none(),
    }
}

/// Schedules `fee` and `delay_ms` using a test clock at time zero.
fun schedule_fee_change(self: &mut VaultFixture, fee: u64, delay_ms: u64) {
    self.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_redeem_fee(&f.version, &fee_admin(), fee, delay_ms, &clock);
        clock.destroy_for_testing();
    });
}

/// Schedules `fee` and `delay_ms` under the applied delay and applies them once it elapses.
fun apply_fee_change(self: &mut VaultFixture, fee: u64, delay_ms: u64) {
    self.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        let applied_delay_ms = f.vault!().redeem_fee_delay_ms_for_testing();
        f.vault!().schedule_redeem_fee(&f.version, &fee_admin(), fee, delay_ms, &clock);
        clock.set_for_testing(applied_delay_ms);
        f.vault!().apply_redeem_fee(&f.version, &clock);
        clock.destroy_for_testing();
    });
}

/// Changes only the fee, keeping the applied delay.
fun set_redeem_fee_after_delay(self: &mut VaultFixture, fee: u64) {
    let delay_ms;
    self.next_tx!(OWNER, |f| delay_ms = f.vault!().redeem_fee_delay_ms_for_testing());
    self.apply_fee_change(fee, delay_ms);
}

/// Changes only the delay, keeping the applied fee.
fun set_fee_delay(self: &mut VaultFixture, delay_ms: u64) {
    let fee;
    self.next_tx!(OWNER, |f| fee = f.vault!().redeem_fee_bps_for_testing());
    self.apply_fee_change(fee, delay_ms);
}

/// Raises the validator-admission delay from its zero start; ready at once.
fun set_validator_delay(self: &mut VaultFixture, delay_ms: u64) {
    self.next_tx!(OWNER, |f| {
        let clock = clock::create_for_testing(f.ctx!());
        let admin = blast_acl::witness_for_testing<ValidatorAdmin>();
        f.vault!().schedule_validator_delay(&f.version, &admin, delay_ms, &clock);
        f.vault!().apply_validator_delay(&f.version, &clock);
        clock.destroy_for_testing();
    });
}

/// `PauseAdmin` sets `bits` on the package version.
fun pause(self: &mut VaultFixture, bits: u8) {
    self.next_tx!(OWNER, |f| package_admin::pause(&mut f.version, &pause_admin(), bits));
}

/// `UnpauseAdmin` releases `bits` through the vault.
fun unpause(self: &mut VaultFixture, bits: u8) {
    self.next_tx!(OWNER, |f| {
        let package_admin = blast_sui_package::package_admin_for_testing(f.ctx!());
        f.vault!().unpause(&mut f.version, &unpause_admin(), &package_admin, bits);
        destroy(package_admin);
    });
}

/// The one fee application of the current transaction.
fun fee_applied(): DelayedApplied<RedeemFeeKey, u64> {
    let mut applied = event::events_by_type<DelayedApplied<RedeemFeeKey, u64>>();
    assert_eq!(applied.length(), 1);
    applied.pop_back()
}

/// The one fee scheduling of the current transaction.
fun fee_scheduled(): DelayedScheduled<RedeemFeeKey, u64> {
    let mut scheduled = event::events_by_type<DelayedScheduled<RedeemFeeKey, u64>>();
    assert_eq!(scheduled.length(), 1);
    scheduled.pop_back()
}

/// Checks one currency's stored fields, then proves the framework's legacy reader accepts them.
fun assert_currency_rules<CoinType>(self: &mut VaultFixture, icon: vector<u8>) {
    let scenario = self.runner.scenario_mut();
    let mut currency = scenario.take_from_address<Currency<CoinType>>(COIN_REGISTRY);
    metadata::assert_text(&currency.name());
    metadata::assert_text(&currency.description());
    metadata::assert_image_url(&currency.icon_url());
    assert_eq!(currency.icon_url(), icon.to_string());
    let (legacy, borrow) = currency.borrow_legacy_metadata(scenario.ctx());
    currency.return_borrowed_legacy_metadata(legacy, borrow, scenario.ctx());
    test_scenario::return_to_address(COIN_REGISTRY, currency);
}

fun write_currency<CoinType>(
    self: &mut VaultFixture,
    name: String,
    description: String,
    icon_url: String,
) {
    let mut currency = self.runner.scenario_mut().take_from_address<Currency<CoinType>>(COIN_REGISTRY);
    self.vault!().update_coin_metadata(
        &self.version,
        &blast_acl::witness_for_testing<MetadataAdmin>(),
        &mut currency,
        name,
        description,
        icon_url,
    );
    test_scenario::return_to_address(COIN_REGISTRY, currency);
}

fun write_display(
    self: &mut VaultFixture,
    name: vector<u8>,
    description: vector<u8>,
    image_url: vector<u8>,
    link: vector<u8>,
) {
    let mut display = self.runner.scenario_mut().take_shared<Display<BlastSuiDepositReceipt>>();
    self.vault!().update_receipt_display(
        &self.version,
        &blast_acl::witness_for_testing<MetadataAdmin>(),
        &mut display,
        name.to_string(),
        description.to_string(),
        image_url.to_string(),
        link.to_string(),
    );
    test_scenario::return_shared(display);
}

fun correct_currency<CoinType>(self: &mut VaultFixture, icon_url: String) {
    let mut currency = self.runner.scenario_mut().take_from_address<Currency<CoinType>>(COIN_REGISTRY);
    let symbol = currency.symbol();
    let cap_id = currency.metadata_cap_id();
    let name = b"Corrected name".to_string();
    let description = b"Updated description".to_string();
    self.vault!().update_coin_metadata(
        &self.version,
        &blast_acl::witness_for_testing<MetadataAdmin>(),
        &mut currency,
        name,
        description,
        icon_url,
    );
    assert_eq!(currency.symbol(), symbol);
    assert_eq!(currency.metadata_cap_id(), cap_id);
    assert!(self.vault!().has_capability_for_testing<MetadataCap<CoinType>>());
    assert_eq!(currency.name(), name);
    assert_eq!(currency.description(), description);
    assert_eq!(currency.icon_url(), icon_url);
    let (legacy, borrow) = currency.borrow_legacy_metadata(self.ctx!());
    assert_eq!(legacy.get_icon_url().destroy_some().inner_url().to_string(), icon_url);
    currency.return_borrowed_legacy_metadata(legacy, borrow, self.ctx!());
    let event = events::collect_one<events::CoinMetadataUpdated<CoinType>>(0);
    let (vault_id, currency_id, written_name, written_description, written_icon) =
        event.coin_metadata_fields();
    assert_eq!(vault_id, object::id(self.vault!()));
    assert_eq!(currency_id, object::id(&currency));
    assert_eq!(written_name, name);
    assert_eq!(written_description, description);
    assert_eq!(written_icon, icon_url);
    test_scenario::return_to_address(COIN_REGISTRY, currency);
}

fun correct_display(self: &mut VaultFixture, image: String) {
    let mut display = self.runner.scenario_mut().take_shared<Display<BlastSuiDepositReceipt>>();
    let name = b"Deposit".to_string();
    let description = b"Your pending deposit".to_string();
    let link = b"https://www.blast.fun/deposits".to_string();
    self.vault!().update_receipt_display(
        &self.version,
        &blast_acl::witness_for_testing<MetadataAdmin>(),
        &mut display,
        name,
        description,
        image,
        link,
    );
    assert_eq!(display.fields().length(), 4);
    assert_eq!(display.fields()[&b"name".to_string()], name);
    assert_eq!(display.fields()[&b"description".to_string()], description);
    assert_eq!(display.fields()[&b"image_url".to_string()], image);
    assert_eq!(display.fields()[&b"link".to_string()], link);
    assert!(self.vault!().has_capability_for_testing<DisplayCap<BlastSuiDepositReceipt>>());
    let event = events::collect_one<events::ReceiptDisplayUpdated>(0);
    let (vault_id, display_id, written_name, written_description, written_image, written_link) =
        event.receipt_display_fields();
    assert_eq!(vault_id, object::id(self.vault!()));
    assert_eq!(display_id, object::id(&display));
    assert_eq!(written_name, name);
    assert_eq!(written_description, description);
    assert_eq!(written_image, image);
    assert_eq!(written_link, link);
    test_scenario::return_shared(display);
}

fun fee_admin(): AdminWitness<FeeAdmin> {
    blast_acl::witness_for_testing()
}

fun cancel_admin(): AdminWitness<CancelAdmin> {
    blast_acl::witness_for_testing()
}

fun pause_admin(): AdminWitness<PauseAdmin<BLAST_SUI_PACKAGE>> {
    blast_acl::witness_for_testing()
}

fun unpause_admin(): AdminWitness<UnpauseAdmin<BLAST_SUI_PACKAGE>> {
    blast_acl::witness_for_testing()
}

fun take_fun_coin(self: &mut VaultFixture): Coin<FUN_SUI> {
    self.runner.scenario_mut().take_from_sender<Coin<FUN_SUI>>()
}

/// The most recently received blastSUI coin of the current sender.
fun take_blast_coin(self: &mut VaultFixture): Coin<BLAST_SUI> {
    self.runner.scenario_mut().take_from_sender<Coin<BLAST_SUI>>()
}

/// Whether `holder` owns any blastSUI coin.
fun has_blast_coin(holder: address): bool {
    test_scenario::has_most_recent_for_address<Coin<BLAST_SUI>>(holder)
}

/// The value of the seed coin `create` locked at `@0x0`.
fun locked_blast_sui(self: &mut VaultFixture): u64 {
    let locked = self.runner.scenario_mut().take_from_address<Coin<BLAST_SUI>>(ZERO_ADDRESS);
    let value = locked.value();
    test_scenario::return_to_address(ZERO_ADDRESS, locked);

    value
}

/// The pool USER picks: the first admitted, or an unlisted ID once none is left.
fun pick(self: &mut VaultFixture): ID {
    let pools = self.vault!().pools_for_testing();
    if (pools.is_empty()) object::id_from_address(@0xDEAD) else pools[0]
}

fun pool_id(self: &mut VaultFixture): ID {
    let pool_id;
    self.next_tx!(USER, |f| pool_id = f.vault!().pool_id_for_testing());
    pool_id
}

fun vault_id(self: &mut VaultFixture): ID {
    let vault_id;
    self.next_tx!(USER, |f| vault_id = object::id(f.vault!()));
    vault_id
}

/// Test-only construction of a structurally valid receipt with a chosen immutable binding.
fun issue_test_receipt(
    self: &mut VaultFixture,
    vault_id: ID,
    validator_index: u64,
    amount: u64,
) {
    self.next_tx!(USER, |f| {
        let validator = f.runner.genesis_validator_addresses()[validator_index];
        let staked_sui = f
            .system!()
            .request_add_stake_non_entry(
                coin::mint_for_testing(amount, f.ctx!()),
                validator,
                f.ctx!(),
            );
        let receipt = deposit_receipt::new(vault_id, staked_sui, f.ctx!());
        receipt.keep(f.ctx!());
    });
}

fun advance_epoch(self: &mut VaultFixture) {
    self.runner.advance_runner_epoch();
}

fun advance_epoch_with_rewards(self: &mut VaultFixture, computation_charge: u64) {
    let options = self.runner.advance_epoch_opts().computation_charge(computation_charge);
    self.runner.advance_epoch(option::some(options)).destroy_for_testing();
}

fun advance_epoch_safe_mode(self: &mut VaultFixture) {
    self.runner.advance_epoch_safe_mode();
}

/// Advances one epoch without writing a pool exchange-rate entry.
fun create_advance_epoch_safe_mode(self: &mut CreateFixture) {
    self.runner.advance_epoch_safe_mode();
}

fun create_advance_epoch(self: &mut CreateFixture) {
    self.runner.advance_runner_epoch();
}

fun create_remove_validator(self: &mut CreateFixture, validator: address) {
    self.runner.set_sender(validator);
    self.runner.remove_validator();
}

/// The vault validator requests its own removal, effective at the next epoch change.
fun remove_validator(self: &mut VaultFixture) {
    let validator = self.runner.genesis_validator_addresses()[1];
    self.runner.set_sender(validator);
    self.runner.remove_validator();
}

/// Removes the fixed validator, then returns its address with a fresh pool.
fun rejoin_validator_at_same_address(self: &mut VaultFixture) {
    let validator = self.runner.genesis_validator_addresses()[1];
    self.remove_validator();
    self.advance_epoch();

    let replacement = validator_builder::preset(2)
        .sui_address(validator)
        .build(self.runner.ctx());
    self.runner.add_validator_candidate(replacement);
    self.runner.set_sender(USER).stake_with(validator, 100);
    self.runner.set_sender(validator).add_validator();
    self.advance_epoch();
}

/// Leaves active fun stake with fun custody one MIST below the funSUI supply.
///
/// These amounts pin a rate at which the protective unwind rounds custody below the supply;
/// the unwind survives at other rates.
fun start_vault_one_mist_below_fun_supply(): VaultFixture {
    let mut fixture = start_vault();
    let fun_supply = 33_333_333_337;

    fixture.advance_epoch();
    fixture.sync();
    fixture.advance_epoch_with_rewards(77);
    fixture.sync();
    fixture.mint_fun(fun_supply);
    fixture.advance_epoch();
    fixture.sync();

    fixture.next_tx!(USER, |f| {
        let buffer = f.vault!().fun_custody_for_testing().pool_assets() - fun_supply;
        f.vault!().consume_fun_buffer_for_testing(buffer);
        f.vault!().simulate_native_loss_for_testing(1);

        let (_, _, tokens, _) = f.vault!().fun_custody_for_testing().ledger_totals_fields();
        assert!(tokens > 0);
    });

    fixture
}

/// Half a SUI of funSUI, all liquid, with fun custody one MIST below the supply.
fun start_vault_below_fun_supply(): VaultFixture {
    let mut fixture = start_deep_vault();
    fixture.mint_fun(MIST_PER_SUI / 2);
    fixture.next_tx!(USER, |f| {
        f.vault!().simulate_native_loss_for_testing(constants::fun_rounding_reserve_mist!() + 1);
    });

    fixture
}

/// USER mints funSUI and returns the emitted custody snapshot.
fun mint_fun(self: &mut VaultFixture, amount: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        let pick = f.pick();
        let fun_coin = f
            .vault!()
            .mint_fun_sui(
                &f.version,
                f.system!(),
                pick,
                coin::mint_for_testing(amount, f.ctx!()),
                f.ctx!(),
            );

        assert_eq!(fun_coin.value(), amount);
        transfer::public_transfer(fun_coin, USER);
    });

    let minted = events::collect_one<events::FunSuiMinted>(0);
    let (_, sui_in, _, custody) = minted.fun_sui_minted_fields();
    assert_eq!(sui_in, amount);
    custody
}

/// Applies new terms with the default lookback.
fun set_instant_terms(
    self: &mut VaultFixture,
    fee_bps: u64,
    epoch_limit_bps: u64,
    reward_multiplier_bps: u64,
) {
    let lookback = constants::default_reward_lookback_epochs!();
    self.set_all_instant_terms(fee_bps, epoch_limit_bps, reward_multiplier_bps, lookback);
}

/// Applies the default terms with another lookback.
fun set_lookback(self: &mut VaultFixture, reward_lookback_epochs: u64) {
    self.set_all_instant_terms(20, 1_000, 10_500, reward_lookback_epochs);
}

/// Schedules and applies new instant terms after their delay.
fun set_all_instant_terms(
    self: &mut VaultFixture,
    fee_bps: u64,
    epoch_limit_bps: u64,
    reward_multiplier_bps: u64,
    reward_lookback_epochs: u64,
) {
    self.next_tx!(OWNER, |f| {
        let mut clock = clock::create_for_testing(f.ctx!());
        f.vault!().schedule_instant_terms(
            &f.version,
            &fee_admin(),
            fee_bps,
            epoch_limit_bps,
            reward_multiplier_bps,
            reward_lookback_epochs,
            &clock,
        );
        clock.set_for_testing(DELAY_MS);
        f.vault!().apply_instant_terms(&f.version, &clock);
        clock.destroy_for_testing();
        assert_eq!(
            f.vault!().applied_instant_terms_for_testing(),
            vault::instant_terms_for_testing(
                fee_bps,
                epoch_limit_bps,
                reward_multiplier_bps,
                reward_lookback_epochs,
            ),
        );
    });
}

/// USER records every epoch still missing. Returns the event, if anything was recorded.
fun record_growth(self: &mut VaultFixture): vector<events::RewardGrowthRecorded> {
    self.record_growth_up_to(constants::default_reward_lookback_epochs!())
}

/// USER makes the keeper's call for at most `max_epochs` epochs.
fun record_growth_up_to(
    self: &mut VaultFixture,
    max_epochs: u64,
): vector<events::RewardGrowthRecorded> {
    self.next_tx!(USER, |f| {
        f.vault!().record_reward_growth(&f.version, f.system!(), max_epochs, f.ctx!());
    });

    events::collect()
}

/// The largest growth between neighbouring native entries of the lookback, read directly. The
/// genesis entry is empty, so it is no base.
fun largest_native_growth(self: &mut VaultFixture): u64 {
    let pool_id = self.pool_id();
    let mut largest: u64 = 0;
    self.next_tx!(USER, |f| {
        let epoch = f.ctx!().epoch();
        let rates = f.system!().pool_exchange_rates(&pool_id);
        constants::default_reward_lookback_epochs!().min(epoch).do!(|age| {
            let (later, earlier) = (&rates[epoch - age], &rates[epoch - age - 1]);
            if (earlier.sui_amount() > 0) largest = largest.max(math::reward_growth_up(
                earlier.sui_amount(), earlier.pool_token_amount(),
                later.sui_amount(), later.pool_token_amount(),
            ));
        });
    });

    largest
}

/// OWNER deposits directly while USER keeps any earlier receipt shares.
fun instant(
    self: &mut VaultFixture,
    amount: u64,
    min_out: u64,
): events::BlastSuiInstantMinted {
    self.next_tx!(OWNER, |f| {
        let pick = f.pick();
        let coin = f.vault!().mint_blast_sui_instant(
            &f.version, f.system!(), pick, coin::mint_for_testing(amount, f.ctx!()),
            min_out, f.ctx!(),
        );
        let minted = events::collect_one<events::BlastSuiInstantMinted>(0);
        let (_, _, _, _, _, shares, _, custody) = minted.instant_minted_fields();
        assert_eq!(shares, coin.value());
        assert_custody_matches(&custody, f.vault!());
        transfer::public_transfer(coin, OWNER);
    });

    events::collect_one<events::BlastSuiInstantMinted>(0)
}

/// USER delegates SUI and receives one key-only blastSUI deposit receipt.
fun request_blast(self: &mut VaultFixture, amount: u64): events::BlastSuiDepositRequested {
    self.next_tx!(USER, |f| {
        let pick = f.pick();
        let receipt = f.vault!().request_blast_sui(
            &f.version,
            f.system!(),
            pick,
            coin::mint_for_testing(amount, f.ctx!()),
            f.ctx!(),
        );
        receipt.keep(f.ctx!());
    });

    events::collect_one<events::BlastSuiDepositRequested>(0)
}

/// USER claims its most recent activated receipt and receives blastSUI.
fun claim_blast(
    self: &mut VaultFixture,
    min_blast_out: u64,
): (u64, events::VaultCustody) {
    let shares;
    self.next_tx!(USER, |f| {
        let receipt = f
            .runner
            .scenario_mut()
            .take_from_sender<BlastSuiDepositReceipt>();
        let blast_coin = f
            .vault!()
            .claim_blast_sui(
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
    let (_, _, _, _, _, blast_out, custody) = claimed.blast_sui_deposit_claimed_fields();
    assert_eq!(blast_out, shares);
    (shares, custody)
}

/// USER requests, waits for native activation, and claims blastSUI.
fun mint_blast(self: &mut VaultFixture, amount: u64): (u64, events::VaultCustody) {
    self.request_blast(amount);
    self.advance_epoch();
    self.claim_blast(0)
}

/// USER cancels its most recent receipt directly through the native withdrawal path.
fun cancel_blast(self: &mut VaultFixture): u64 {
    let returned_sui;
    self.next_tx!(USER, |f| {
        let receipt = f
            .runner
            .scenario_mut()
            .take_from_sender<BlastSuiDepositReceipt>();
        let sui_out = receipt.cancel(f.system!(), f.ctx!());
        returned_sui = sui_out.value();
        transfer::public_transfer(sui_out, USER);
    });

    let cancelled = events::collect_one<events::BlastSuiDepositCancelled>(0);
    let (_, _, _, emitted_sui) = cancelled.blast_sui_deposit_cancelled_fields();
    assert_eq!(emitted_sui, returned_sui);
    returned_sui
}

/// Simulate idle proceeds before exercising production delegation through sync.
fun sync_with_idle_blast(self: &mut VaultFixture, amount: u64): events::VaultCustody {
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

fun top_up_fun(self: &mut VaultFixture, amount: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        f.vault!().top_up_fun_reserve(&f.version, coin::mint_for_testing(amount, f.ctx!()));
    });
    let (sui_in, custody) = events::collect_one<events::FunReserveToppedUp>(0)
        .fun_reserve_topped_up_fields();
    assert_eq!(sui_in, amount);
    custody
}

/// USER redeems funSUI one-to-one and returns the emitted custody snapshot.
fun redeem_fun(self: &mut VaultFixture, amount: u64): events::VaultCustody {
    self.next_tx!(USER, |f| {
        let mut fun_coin = f.take_fun_coin();
        let redeem_coin = fun_coin.split(amount, f.ctx!());
        let sui_out = f.vault!().redeem_fun_sui(&f.version, f.system!(), redeem_coin, f.ctx!());

        assert_eq!(sui_out.value(), amount);
        return_or_destroy_zero(fun_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    let redeemed = events::collect_one<events::FunSuiRedeemed>(0);
    let (fun_in, custody) = redeemed.fun_sui_redeemed_fields();
    assert_eq!(fun_in, amount);
    custody
}

/// USER redeems `shares` of its deposited blastSUI and returns `(net, custody)`.
fun redeem_blast(self: &mut VaultFixture, shares: u64): (u64, events::VaultCustody) {
    let net;
    self.next_tx!(USER, |f| {
        let mut blast_coin = f.take_blast_coin();
        let redeem_coin = blast_coin.split(shares, f.ctx!());
        let sui_out = f
            .vault!()
            .redeem_blast_sui(&f.version, f.system!(), redeem_coin, 0, f.ctx!());
        net = sui_out.value();

        return_or_destroy_zero(blast_coin, USER);
        transfer::public_transfer(sui_out, USER);
    });

    let redeemed = events::collect_one<events::BlastSuiRedeemed>(0);
    let (blast_in, gross, fee, emitted_net, custody) = redeemed.blast_sui_redeemed_fields();
    assert_eq!(blast_in, shares);
    assert_eq!(emitted_net, gross - fee);
    assert_eq!(emitted_net, net);
    (net, custody)
}

/// USER runs the permissionless sync and returns the emitted custody snapshot.
fun sync(self: &mut VaultFixture): events::VaultCustody {
    self.next_tx!(USER, |f| {
        f.vault!().sync(&f.version, f.system!(), f.ctx!());
    });

    events::collect_one<events::VaultSynced>(0).vault_synced_custody()
}

fun advance_runner_epoch(runner: &mut TestRunner) {
    runner.advance_epoch(option::none()).destroy_for_testing();
}

/// Deterministic 64-bit linear congruential step for the seeded sequence test.
fun next_random(seed: u64): u64 {
    (((seed as u128) * 6364136223846793005 + 1442695040888963407) % 18446744073709551616) as u64
}

/// Returns a remainder coin to `recipient`, deleting it when a full redemption emptied it.
fun return_or_destroy_zero<T>(coin: Coin<T>, recipient: address) {
    if (coin.value() == 0) {
        coin.destroy_zero();
    } else {
        transfer::public_transfer(coin, recipient);
    };
}

fun assert_pool(
    custody: &events::LedgerTotals,
    liquid: u64,
    pending: u64,
    tokens: u64,
    active_sui: u64,
) {
    let (
        actual_liquid,
        actual_pending,
        actual_tokens,
        actual_active_sui
    ) =
        custody.ledger_totals_fields();
    assert_eq!(actual_liquid, liquid);
    assert_eq!(actual_pending, pending);
    assert_eq!(actual_tokens, tokens);
    assert_eq!(actual_active_sui, active_sui);
}

fun assert_custody_matches(custody: &events::VaultCustody, vault: &Vault) {
    let (
        fun_custody,
        blast_custody,
        rate,
        fun_supply,
        blast_supply
    ) =
        custody.vault_custody_fields();
    assert_eq!(*custody, vault.custody_for_testing());
    assert_eq!(fun_custody, vault.fun_custody_for_testing());
    assert_eq!(blast_custody, vault.blast_custody_for_testing());
    assert_eq!(rate, vault.exchange_rate_for_testing());
    assert_eq!(fun_supply, vault.fun_supply_for_testing());
    assert_eq!(blast_supply, vault.blast_supply_for_testing());
}

// === Imports ===

use blast_admin::{
    blast_acl::{Self, AdminWitness},
    delayed::{DelayedApplied, DelayedCreated, DelayedScheduled},
    package_admin::{Self, PauseAdmin, UnpauseAdmin},
    package_version::PackageVersion,
};

use blast_sui::{
    blast_sui::{Self as blast_coin, BLAST_SUI},
    blast_sui_domain::{CancelAdmin, FeeAdmin, MetadataAdmin, ValidatorAdmin},
    blast_sui_package::{Self, BLAST_SUI_PACKAGE},
    constants,
    deposit_receipt::{Self, BlastSuiDepositReceipt},
    errors,
    events,
    fun_sui::{Self, FUN_SUI},
    math,
    metadata,
    vault::{Self, RedeemFeeKey, Vault},
};

use std::{string::String, unit_test::{assert_eq, destroy}};

use sui::{
    clock,
    coin::{Self, Coin},
    coin_registry::{Currency, MetadataCap},
    display_registry::{Display, DisplayCap, DisplayRegistry},
    event,
    test_scenario,
};

use sui_system::{
    sui_system::SuiSystemState,
    test_runner::{Self, TestRunner},
    validator_builder,
};

use fun create_advance_epoch_safe_mode as CreateFixture.advance_epoch_safe_mode;

use fun create_advance_epoch as CreateFixture.advance_epoch;

use fun create_ctx as CreateFixture.ctx;

use fun create_end as CreateFixture.end;

use fun create_next_tx as CreateFixture.next_tx;

use fun create_remove_validator as CreateFixture.remove_validator;

use fun create_system as CreateFixture.system;

use fun vault_ctx as VaultFixture.ctx;

use fun vault_end as VaultFixture.end;

use fun vault_next_tx as VaultFixture.next_tx;

use fun vault_system as VaultFixture.system;

use fun vault_vault as VaultFixture.vault;

use fun advance_runner_epoch as TestRunner.advance_runner_epoch;
