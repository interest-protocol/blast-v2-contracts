//! `blast_sui` composition through the transaction runtime, on a several-validator simulator:
//! each changed entry point's result feeds a later command, and each misuse rolls back.

use anyhow::Result;
use blast_launchpad_ptb_tests::{Expected, Harness, Outcome, blast_sui::*, call, test_work_dir};
use sui_types::{
    SUI_COIN_REGISTRY_OBJECT_ID, SUI_FRAMEWORK_PACKAGE_ID, TypeTag,
    base_types::ObjectID, effects::TransactionEffectsAPI, gas_coin::MIST_PER_SUI,
    parse_sui_type_tag, transaction::{ObjectArg, ProgrammableTransaction},
    programmable_transaction_builder::ProgrammableTransactionBuilder,
};

const LISTED: usize = 3;

/// A deployment listing the first three of five validators, enough that one can still leave
/// the minimum committee; the others stay unlisted.
fn deploy(name: &str) -> Result<(Harness, BlastSui, Vec<Pool>)> {
    deploy_listing(name, LISTED)
}

fn deploy_listing(name: &str, listed: usize) -> Result<(Harness, BlastSui, Vec<Pool>)> {
    let mut h = Harness::with_committee(listed + 2)?;
    advance_epoch(&mut h);
    let pools = active_pools(&h);
    let stack = BlastSui::deploy(&mut h, &test_work_dir().join(name), &pools[..listed], None)?;

    Ok((h, stack, pools))
}

fn receipts(h: &Harness) -> Vec<sui_types::base_types::ObjectID> {
    h.owned_of_type(h.sender, "deposit_receipt", "BlastSuiDepositReceipt")
}

/// How many events of payload `name` the transaction emitted through the package envelope.
fn emitted(outcome: &Outcome, name: &str) -> usize {
    outcome
        .events
        .iter()
        .filter(|event| {
            event.type_.name.as_str() == "Event"
                && matches!(
                    event.type_.type_params.first(),
                    Some(TypeTag::Struct(payload)) if payload.name.as_str() == name
                )
        })
        .count()
}

fn assert_failed_with(outcome: &Outcome, expected: &str) {
    let status = format!("{:?}", outcome.effects.status());
    assert!(status.contains(expected), "expected {expected}, got {status}");
}

fn register_coin(h: &mut Harness, pending: ObjectID, coin: &TypeTag) -> Result<ObjectID> {
    let mut b = ProgrammableTransactionBuilder::new();
    let registry = b.obj(h.shared(SUI_COIN_REGISTRY_OBJECT_ID, true))?;
    let receiving = b.obj(ObjectArg::Receiving(h.object(pending).compute_object_reference()))?;
    call(
        &mut b, SUI_FRAMEWORK_PACKAGE_ID, "coin_registry", "finalize_registration",
        vec![coin.clone()], vec![registry, receiving],
    );
    let outcome = h.execute(b.finish())?;
    outcome.assert_success();
    Ok(outcome.created(h, "coin_registry", "Currency")[0])
}

/// Asserts that the object holds each text as a whole BCS string, with its length before it.
fn assert_stores(h: &Harness, id: ObjectID, texts: &[&str]) {
    let contents = h.contents(id);
    for text in texts {
        let field = bcs::to_bytes(text).expect("BCS wallet field");
        assert!(contents.windows(field.len()).any(|bytes| bytes == field), "{id} lacks {text:?}");
    }
}

#[test]
fn only_a_metadata_grant_corrects_the_registered_currencies_and_receipt_display() -> Result<()> {
    const ICON: &str = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII=";
    let (mut h, stack, _) = deploy("blast_sui_metadata")?;
    let package_type = |name: &str| parse_sui_type_tag(&format!("{}::{name}", stack.package));
    let fun = package_type("fun_sui::FUN_SUI")?;
    let blast = package_type("blast_sui::BLAST_SUI")?;
    let currencies = [
        (register_coin(&mut h, stack.pending_fun_currency, &fun)?, fun),
        (register_coin(&mut h, stack.pending_blast_currency, &blast)?, blast),
    ];
    let role = package_type("blast_sui_domain::MetadataAdmin")?;
    let correct = |h: &Harness, cap: ObjectID| -> Result<ProgrammableTransaction> {
        let mut b = ProgrammableTransactionBuilder::new();
        let witness = h.sign_in_as(&mut b, stack.admin, &stack.admin_publication, cap, role.clone())?;
        let vault = b.obj(h.shared(stack.vault, false))?;
        let version = b.obj(h.shared(stack.version, false))?;
        let description = b.pure(b"Corrected description".to_vec())?;
        let image = b.pure(ICON.as_bytes().to_vec())?;
        for (id, ty) in &currencies {
            let currency = b.obj(h.shared(*id, true))?;
            let name = b.pure(b"Updated coin".to_vec())?;
            call(
                &mut b, stack.package, "vault", "update_coin_metadata", vec![ty.clone()],
                vec![vault, version, witness, currency, name, description, image],
            );
        }
        let display = b.obj(h.shared(stack.receipt_display, true))?;
        let receipt_name = b.pure(b"Receipt".to_vec())?;
        let link = b.pure(b"https://www.blast.fun/deposits".to_vec())?;
        call(
            &mut b, stack.package, "vault", "update_receipt_display", vec![],
            vec![vault, version, witness, display, receipt_name, description, image, link],
        );
        Ok(b.finish())
    };

    let before = h.contents(stack.vault);
    let denied = correct(&h, stack.admin_cap)?;
    h.assert_rolled_back(
        denied,
        Expected::Abort { package: stack.admin, module: "blast_acl", code: 5 }, // EAdminRoleNotGranted
        &[stack.admin_cap, stack.vault, stack.receipt_display, currencies[0].0, currencies[1].0],
        &[h.sender],
    )?;

    let cap = h.grant_roles(stack.admin, &stack.admin_publication, std::slice::from_ref(&role))?;
    let authorized = correct(&h, cap)?;
    let updated = h.execute(authorized)?;
    updated.assert_success();
    assert_eq!(emitted(&updated, "CoinMetadataUpdated"), 2);
    assert_eq!(emitted(&updated, "ReceiptDisplayUpdated"), 1);
    assert_eq!(h.contents(stack.vault), before);

    // The events repeat the inputs. The objects show what wallets will read.
    for (id, _) in &currencies {
        assert_stores(&h, *id, &["Updated coin", "Corrected description", ICON]);
    }
    assert_stores(
        &h, stack.receipt_display,
        &["Receipt", "Corrected description", ICON, "https://www.blast.fun/deposits"],
    );
    Ok(())
}

#[test]
fn a_request_feeds_keep_and_a_claim_feeds_a_redemption_in_one_ptb() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_request_claim")?;

    stack.request_and_keep(&mut h, pools[1].pool_id, 3 * MIST_PER_SUI)?.assert_success();
    let kept = receipts(&h);
    assert_eq!(kept.len(), 1, "keep delivers the receipt to the sender");

    advance_epoch(&mut h);
    let mut b = ProgrammableTransactionBuilder::new();
    let (vault, version, system) = stack.inputs(&h, &mut b)?;
    let receipt = b.obj(h.owned(kept[0]))?;
    let min_blast_out = b.pure(0u64)?;
    let blast_coin = call(
        &mut b,
        stack.package,
        "vault",
        "claim_blast_sui",
        vec![],
        vec![vault, version, system, receipt, min_blast_out],
    );
    let min_sui_out = b.pure(1u64)?;
    let sui_out = call(
        &mut b,
        stack.package,
        "vault",
        "redeem_blast_sui",
        vec![],
        vec![vault, version, system, blast_coin, min_sui_out],
    );
    b.transfer_arg(h.sender, sui_out);
    let outcome = h.execute(b.finish())?;

    outcome.assert_success();
    assert!(outcome.consumed(kept[0]), "the claim consumes the receipt");
    assert_eq!(emitted(&outcome, "BlastSuiDepositClaimed"), 1);
    assert_eq!(emitted(&outcome, "BlastSuiRedeemed"), 1);
    assert!(stack.coins_of(&h, "blast_sui::BLAST_SUI").is_empty(), "the claimed coin was spent");

    Ok(())
}

#[test]
fn a_minted_coin_feeds_a_redemption_in_one_ptb() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_mint_redeem")?;

    let mut b = ProgrammableTransactionBuilder::new();
    let fun_coin = stack.mint_fun(&h, &mut b, pools[2].pool_id, 2 * MIST_PER_SUI)?;
    let (vault, version, system) = stack.inputs(&h, &mut b)?;
    let sui_out = call(
        &mut b,
        stack.package,
        "vault",
        "redeem_fun_sui",
        vec![],
        vec![vault, version, system, fun_coin],
    );
    b.transfer_arg(h.sender, sui_out);
    let outcome = h.execute(b.finish())?;

    outcome.assert_success();
    assert_eq!(emitted(&outcome, "FunSuiMinted"), 1);
    assert_eq!(emitted(&outcome, "FunSuiRedeemed"), 1);
    assert!(stack.coins_of(&h, "fun_sui::FUN_SUI").is_empty(), "the minted coin was spent");

    Ok(())
}

/// Adds 19 SUI of claimed backing to the 1 SUI seed. The instant route then takes 2 SUI per epoch,
/// less a possible MIST of conversion rounding, and sees two posted rates.
fn deepen_backing(h: &mut Harness, stack: &BlastSui, pool: ObjectID) -> Result<()> {
    stack.request_and_keep(h, pool, 19 * MIST_PER_SUI)?.assert_success();
    advance_epoch(h);
    let receipt = receipts(h)[0];
    stack.claim_and_keep(h, receipt)?.assert_success();
    Ok(())
}

fn mint_instant(
    h: &Harness,
    stack: &BlastSui,
    b: &mut ProgrammableTransactionBuilder,
    pool: ObjectID,
    amount: u64,
    minimum: u64,
) -> Result<()> {
    let (vault, version, system) = stack.inputs(h, b)?;
    let pool = b.pure(pool)?;
    let deposit = split_gas(b, amount)?;
    let minimum = b.pure(minimum)?;
    let shares = call(
        b, stack.package, "vault", "mint_blast_sui_instant", vec![],
        vec![vault, version, system, pool, deposit, minimum],
    );
    b.transfer_arg(h.sender, shares);
    Ok(())
}

/// Deposits 1 SUI directly and returns the delivered shares.
fn deliver_instant(h: &mut Harness, stack: &BlastSui, pool: ObjectID, minimum: u64) -> Result<u64> {
    let mut b = ProgrammableTransactionBuilder::new();
    mint_instant(h, stack, &mut b, pool, MIST_PER_SUI, minimum)?;
    delivered_shares(h, stack, b.finish())
}

fn delivered_shares(h: &mut Harness, stack: &BlastSui, tx: ProgrammableTransaction) -> Result<u64> {
    Ok(execute_instant(h, stack, tx)?.0)
}

fn execute_instant(h: &mut Harness, stack: &BlastSui, tx: ProgrammableTransaction) -> Result<(u64, Outcome)> {
    let held = stack.coins_of(h, "blast_sui::BLAST_SUI");
    let outcome = h.execute(tx)?;
    outcome.assert_success();
    assert_eq!(emitted(&outcome, "BlastSuiInstantMinted"), 1);
    assert!(receipts(h).is_empty());

    let mut coins = stack.coins_of(h, "blast_sui::BLAST_SUI");
    coins.retain(|coin| !held.contains(coin));
    assert_eq!(coins.len(), 1);
    Ok((h.object(coins[0]).get_coin_value_unsafe(), outcome))
}

#[test]
fn launch_applies_zero_flat_fee_before_opening_instant_mints() -> Result<()> {
    let mut h = Harness::with_committee(LISTED + 2)?;
    advance_epoch(&mut h);
    let pools = active_pools(&h);
    let stack = BlastSui::deploy(
        &mut h, &test_work_dir().join("blast_sui_zero_fee"), &pools[..LISTED],
        Some([0, 1_000, 10_500, 30]),
    )?;
    let pool = pools[0].pool_id;
    deepen_backing(&mut h, &stack, pool)?;
    let mut b = ProgrammableTransactionBuilder::new();
    mint_instant(&h, &stack, &mut b, pool, MIST_PER_SUI, 1)?;
    let (shares, outcome) = execute_instant(&mut h, &stack, b.finish())?;
    assert!(shares > 0);
    // Event<T> wraps only T. Its first fields are pool, deposit, fee_bps and fee_sui.
    let prefix = bcs::to_bytes(&(pool, MIST_PER_SUI, 0u64, 0u64))?;
    assert!(outcome.events.iter().any(|event| {
        matches!(event.type_.type_params.first(),
            Some(TypeTag::Struct(payload)) if payload.name.as_str() == "BlastSuiInstantMinted")
            && event.contents.starts_with(&prefix)
    }));
    Ok(())
}

#[test]
fn instant_mint_delivers_transferable_shares_without_waiting_for_an_epoch() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_instant")?;
    deepen_backing(&mut h, &stack, pools[0].pool_id)?;

    let shares = deliver_instant(&mut h, &stack, pools[0].pool_id, 1)?;
    // At one SUI per share the 2,000,000 MIST fee alone would leave 997,900,209. The simulator
    // posts staking rewards, so the price is higher and the next posting costs extra.
    assert!(shares > 0 && shares < 997_900_209);

    // Each deposit fits the limit on its own. The epoch's total does not.
    let mut b = ProgrammableTransactionBuilder::new();
    mint_instant(&h, &stack, &mut b, pools[0].pool_id, MIST_PER_SUI + 1_000_000, 0)?;
    h.assert_rolled_back(
        b.finish(),
        Expected::Abort { package: stack.package, module: "vault", code: 26 }, // EInstantDepositLimitExceeded
        &[stack.vault, stack.version, sui_types::SUI_SYSTEM_STATE_OBJECT_ID],
        &[h.sender],
    )?;
    Ok(())
}

fn report(name: &str, outcome: &Outcome) {
    println!("{name}: {:?}", outcome.effects.gas_cost_summary());
}

/// Records one batch, which must record something.
fn record_batch(h: &mut Harness, stack: &BlastSui, name: &str, max_epochs: u64) -> Result<()> {
    let outcome = stack.record_reward_growth(h, max_epochs)?;
    outcome.assert_success();
    assert_eq!(emitted(&outcome, "RewardGrowthRecorded"), 1);
    report(name, &outcome);
    Ok(())
}

/// Nothing is left to record, so the call changes nothing.
fn assert_recorded(h: &mut Harness, stack: &BlastSui) -> Result<()> {
    let outcome = stack.record_reward_growth(h, 30)?;
    outcome.assert_success();
    assert_eq!(emitted(&outcome, "RewardGrowthRecorded"), 0);
    report("repeat", &outcome);
    Ok(())
}

/// The cap of fifteen listed pools. The first record takes three batches of ten epochs, then a
/// keeper adds one epoch a day. A deposit adds up to ten missed epochs itself and no more.
#[test]
fn reward_growth_is_recorded_in_batches_for_every_listed_pool() -> Result<()> {
    let (mut h, stack, pools) = deploy_listing("blast_sui_reward_growth", 15)?;
    deepen_backing(&mut h, &stack, pools[0].pool_id)?;
    for _ in 0..31 {
        advance_epoch(&mut h);
    }
    for name in ["first batch of 10", "second batch of 10", "third batch of 10"] {
        record_batch(&mut h, &stack, name, 10)?;
    }
    assert_recorded(&mut h, &stack)?;

    advance_epoch(&mut h);
    record_batch(&mut h, &stack, "daily", 1)?;
    deliver_instant(&mut h, &stack, pools[0].pool_id, 1)?;

    for _ in 0..10 {
        advance_epoch(&mut h);
    }
    let mut b = ProgrammableTransactionBuilder::new();
    mint_instant(&h, &stack, &mut b, pools[0].pool_id, MIST_PER_SUI, 1)?;
    let minted = h.execute(b.finish())?;
    minted.assert_success();
    assert_eq!(emitted(&minted, "RewardGrowthRecorded"), 1);
    report("deposit after ten missed epochs", &minted);

    for _ in 0..11 {
        advance_epoch(&mut h);
    }
    let mut b = ProgrammableTransactionBuilder::new();
    mint_instant(&h, &stack, &mut b, pools[0].pool_id, MIST_PER_SUI, 1)?;
    h.assert_rolled_back(
        b.finish(),
        Expected::Abort { package: stack.package, module: "vault", code: 27 }, // EMissingRewardHistory
        &[stack.vault, stack.version, sui_types::SUI_SYSTEM_STATE_OBJECT_ID],
        &[h.sender],
    )?;
    record_batch(&mut h, &stack, "one missed epoch", 1)?;
    deliver_instant(&mut h, &stack, pools[0].pool_id, 1)?;
    Ok(())
}

/// The same thirty epochs in one transaction, for comparison with three batches.
#[test]
fn reward_growth_reads_the_default_lookback_at_once() -> Result<()> {
    let (mut h, stack, _) = deploy_listing("blast_sui_reward_growth_once", 15)?;
    for _ in 0..31 {
        advance_epoch(&mut h);
    }
    record_batch(&mut h, &stack, "30 at once", 30)?;
    assert_recorded(&mut h, &stack)
}

/// The longest lookback and the cap of pools need 1,365 entries. Batches stay within the limits
/// of one transaction, and so does each daily call after them.
#[test]
fn the_longest_lookback_is_recorded_in_batches() -> Result<()> {
    let (mut h, stack, pools) = deploy_listing("blast_sui_longest_lookback", 15)?;
    deepen_backing(&mut h, &stack, pools[0].pool_id)?;
    for _ in 0..92 {
        advance_epoch(&mut h);
    }
    stack.set_instant_terms(&mut h, [20, 1_000, 10_500, 90])?;
    let at_once = stack.record_reward_growth(&mut h, 90)?;
    // One transaction may load 1,000 dynamic fields. The lookup past that fails in the runtime,
    // unlike an abort in the vault or a lack of gas.
    assert_failed_with(&at_once, "MovePrimitiveRuntimeError");
    assert_failed_with(&at_once, "has_child_object_with_ty");
    for _ in 0..3 {
        record_batch(&mut h, &stack, "30 out of 90", 30)?;
    }
    assert_recorded(&mut h, &stack)?;
    deliver_instant(&mut h, &stack, pools[0].pool_id, 1)?;

    advance_epoch(&mut h);
    record_batch(&mut h, &stack, "daily at 90", 1)
}

#[test]
fn split_gas_can_fund_both_rounding_reserves_without_admin_or_system_state() -> Result<()> {
    let (mut h, stack, _) = deploy("blast_sui_reserves")?;
    let mut b = ProgrammableTransactionBuilder::new();
    let vault = b.obj(h.shared(stack.vault, true))?;
    let version = b.obj(h.shared(stack.version, false))?;
    for function in ["top_up_fun_reserve", "top_up_blast_reserve"] {
        let contribution = split_gas(&mut b, 1)?;
        call(&mut b, stack.package, "vault", function, vec![], vec![vault, version, contribution]);
    }
    let outcome = h.execute(b.finish())?;
    outcome.assert_success();
    assert_eq!(emitted(&outcome, "FunReserveToppedUp"), 1);
    assert_eq!(emitted(&outcome, "BlastReserveToppedUp"), 1);
    Ok(())
}

fn instant_after_top_ups(
    h: &Harness, stack: &BlastSui, pool: ObjectID, minimum: u64,
) -> Result<ProgrammableTransaction> {
    let mut b = ProgrammableTransactionBuilder::new();
    let (vault, version, _) = stack.inputs(h, &mut b)?;
    // A failed mint must also roll back both earlier contributions.
    for function in ["top_up_fun_reserve", "top_up_blast_reserve"] {
        let top_up = split_gas(&mut b, 1)?;
        call(&mut b, stack.package, "vault", function, vec![], vec![vault, version, top_up]);
    }
    mint_instant(h, stack, &mut b, pool, MIST_PER_SUI, minimum)?;
    Ok(b.finish())
}

#[test]
fn instant_mint_one_unit_below_minimum_rolls_back_the_whole_transaction() -> Result<()> {
    // The simulator is seeded, so an identical deployment quotes the exact output.
    let quote = {
        let (mut h, stack, pools) = deploy("blast_sui_instant_quote")?;
        deepen_backing(&mut h, &stack, pools[0].pool_id)?;
        let tx = instant_after_top_ups(&h, &stack, pools[0].pool_id, 0)?;
        delivered_shares(&mut h, &stack, tx)?
    };

    let (mut h, stack, pools) = deploy("blast_sui_instant_minimum")?;
    deepen_backing(&mut h, &stack, pools[0].pool_id)?;
    let rejected = instant_after_top_ups(&h, &stack, pools[0].pool_id, quote + 1)?;
    h.assert_rolled_back(
        rejected,
        Expected::Abort { package: stack.package, module: "vault", code: 7 }, // ESlippageExceeded
        &[stack.vault, stack.version, sui_types::SUI_SYSTEM_STATE_OBJECT_ID],
        &[h.sender],
    )?;

    // The exact output still passes, so the rejected minimum was one unit too high.
    let accepted = instant_after_top_ups(&h, &stack, pools[0].pool_id, quote)?;
    assert_eq!(delivered_shares(&mut h, &stack, accepted)?, quote);
    Ok(())
}

#[test]
fn misuse_rolls_back_and_leaves_the_vault_unchanged() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_negatives")?;
    let before = h.contents(stack.vault);

    // A pick outside the list aborts in the vault.
    let unlisted = stack.request_and_keep(&mut h, pools[LISTED].pool_id, 2 * MIST_PER_SUI)?;
    assert_failed_with(&unlisted, "MoveAbort");
    assert_eq!(h.contents(stack.vault), before);
    assert!(receipts(&h).is_empty());

    let unlisted = stack.mint_and_keep(&mut h, pools[LISTED].pool_id, 2 * MIST_PER_SUI)?;
    assert_failed_with(&unlisted, "MoveAbort");
    assert_eq!(h.contents(stack.vault), before);

    // A receipt is linear: leaving it unused fails the transaction.
    let mut b = ProgrammableTransactionBuilder::new();
    stack.request_blast(&h, &mut b, pools[0].pool_id, 2 * MIST_PER_SUI)?;
    let unused = h.execute(b.finish())?;
    assert_failed_with(&unused, "UnusedValueWithoutDrop");
    assert_eq!(h.contents(stack.vault), before);

    // A receipt has no `store`: only `deposit_receipt::keep` can deliver it.
    let mut b = ProgrammableTransactionBuilder::new();
    let receipt = stack.request_blast(&h, &mut b, pools[0].pool_id, 2 * MIST_PER_SUI)?;
    b.transfer_arg(h.sender, receipt);
    let transferred = h.execute(b.finish())?;
    assert_failed_with(&transferred, "InvalidTransferObject");
    assert_eq!(h.contents(stack.vault), before);
    assert!(receipts(&h).is_empty());

    Ok(())
}

#[test]
fn a_departed_validator_leaves_the_list_and_the_rest_keep_running() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_departure")?;

    stack.mint_and_keep(&mut h, pools[1].pool_id, 3 * MIST_PER_SUI)?.assert_success();
    advance_epoch(&mut h);
    stack.sync(&mut h)?.assert_success();
    stack.remove_from_active_set(&mut h, pools[1].validator)?;
    advance_epoch(&mut h);

    let synced = stack.sync(&mut h)?;
    synced.assert_success();
    assert_eq!(emitted(&synced, "PoolUnwound"), 0);

    let departed = stack.mint_and_keep(&mut h, pools[1].pool_id, 2 * MIST_PER_SUI)?;
    assert_failed_with(&departed, "MoveAbort");
    stack.mint_and_keep(&mut h, pools[2].pool_id, 2 * MIST_PER_SUI)?.assert_success();

    // Anyone can take at least half of the stake first. The pool stays listed until it is retired.
    let live = stack.withdraw_departed(&mut h, pools[2].pool_id, MIST_PER_SUI)?;
    assert_failed_with(&live, "MoveAbort");
    let below_half = stack.withdraw_departed(&mut h, pools[1].pool_id, MIST_PER_SUI)?;
    assert_failed_with(&below_half, "MoveAbort");
    let partial = stack.withdraw_departed(&mut h, pools[1].pool_id, 2 * MIST_PER_SUI)?;
    partial.assert_success();
    assert_eq!(emitted(&partial, "VaultSynced"), 1);
    assert_eq!(emitted(&partial, "PoolUnwound"), 0);

    let retired = stack.retire_departed(&mut h, pools[1].pool_id)?;
    retired.assert_success();
    assert_eq!(emitted(&retired, "PoolUnwound"), 1);
    let retry = stack.retire_departed(&mut h, pools[1].pool_id)?;
    assert_failed_with(&retry, "MoveAbort");
    stack.sync(&mut h)?.assert_success();

    Ok(())
}

#[test]
fn recovery_and_a_healthy_mint_compose_and_replay_rolls_back() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_recovery")?;
    let departed = pools[1].pool_id;
    stack.mint_and_keep(&mut h, departed, 3 * MIST_PER_SUI)?.assert_success();
    advance_epoch(&mut h);
    stack.sync(&mut h)?.assert_success();
    stack.remove_from_active_set(&mut h, pools[1].validator)?;
    advance_epoch(&mut h);

    let recover = |h: &Harness, b: &mut ProgrammableTransactionBuilder| -> Result<()> {
        let (vault, version, system) = stack.inputs(h, b)?;
        let pool = b.pure(departed)?;
        let limit = b.pure(u64::MAX)?;
        call(
            b, stack.package, "vault", "recover_departed_validator", vec![],
            vec![vault, version, system, pool, limit],
        );
        Ok(())
    };

    // The second command targets a pool the first command just removed.
    let mut b = ProgrammableTransactionBuilder::new();
    recover(&h, &mut b)?;
    recover(&h, &mut b)?;
    h.assert_rolled_back(
        b.finish(),
        Expected::Abort { package: stack.package, module: "vault", code: 4 }, // EValidatorNotAccepted
        &[stack.vault, stack.version, sui_types::SUI_SYSTEM_STATE_OBJECT_ID],
        &[h.sender],
    )?;

    let mut b = ProgrammableTransactionBuilder::new();
    recover(&h, &mut b)?;
    let coin = stack.mint_fun(&h, &mut b, pools[2].pool_id, 2 * MIST_PER_SUI)?;
    b.transfer_arg(h.sender, coin);
    let outcome = h.execute(b.finish())?;
    outcome.assert_success();
    assert_eq!(emitted(&outcome, "PoolUnwound"), 1);
    assert_eq!(emitted(&outcome, "VaultSynced"), 1);
    assert_eq!(emitted(&outcome, "FunSuiMinted"), 1);
    assert_eq!(stack.coins_of(&h, "fun_sui::FUN_SUI").len(), 2);

    Ok(())
}

#[test]
fn a_recorded_departure_and_its_retirement_compose_or_roll_back_together() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_record_departure")?;
    let (departed, live, unlisted) = (pools[1].pool_id, pools[2].pool_id, pools[LISTED].pool_id);
    stack.mint_and_keep(&mut h, departed, 3 * MIST_PER_SUI)?.assert_success();
    advance_epoch(&mut h);
    stack.sync(&mut h)?.assert_success();
    stack.remove_from_active_set(&mut h, pools[1].validator)?;
    // The pool's last entry can land in the epoch it leaves.
    advance_epoch(&mut h);
    advance_epoch(&mut h);

    let record = |h: &Harness, b: &mut ProgrammableTransactionBuilder, pool: ObjectID, witness: ObjectID| -> Result<()> {
        let (vault, version, system) = stack.inputs(h, b)?;
        let pool = b.pure(pool)?;
        let witness = b.pure(witness)?;
        call(b, stack.package, "vault", "record_departure", vec![], vec![vault, version, system, pool, witness]);
        Ok(())
    };

    // The second command accuses a live pool, so the first record rolls back with it.
    let mut b = ProgrammableTransactionBuilder::new();
    record(&h, &mut b, departed, unlisted)?;
    record(&h, &mut b, live, unlisted)?;
    h.assert_rolled_back(
        b.finish(),
        Expected::Abort { package: stack.package, module: "vault", code: 21 }, // EValidatorStillActive
        &[stack.vault, stack.version, sui_types::SUI_SYSTEM_STATE_OBJECT_ID],
        &[h.sender],
    )?;

    let mut b = ProgrammableTransactionBuilder::new();
    record(&h, &mut b, departed, unlisted)?;
    let (vault, version, system) = stack.inputs(&h, &mut b)?;
    let pool = b.pure(departed)?;
    call(&mut b, stack.package, "vault", "retire_departed_validator", vec![], vec![vault, version, system, pool]);
    let outcome = h.execute(b.finish())?;
    outcome.assert_success();
    assert_eq!(emitted(&outcome, "VaultSynced"), 1);
    assert_eq!(emitted(&outcome, "PoolUnwound"), 1);

    Ok(())
}
