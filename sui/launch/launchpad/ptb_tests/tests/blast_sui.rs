//! `blast_sui` composition through the transaction runtime, on a several-validator simulator:
//! each changed entry point's result feeds a later command, and each misuse rolls back.

use anyhow::Result;
use blast_launchpad_ptb_tests::{Expected, Harness, Outcome, blast_sui::*, call, test_work_dir};
use sui_types::{
    SUI_COIN_REGISTRY_OBJECT_ID, SUI_FRAMEWORK_PACKAGE_ID, TypeTag,
    base_types::ObjectID, effects::TransactionEffectsAPI, gas_coin::MIST_PER_SUI,
    execution_status::{ExecutionFailureStatus, ExecutionStatus},
    parse_sui_type_tag, transaction::{ObjectArg, ProgrammableTransaction},
    programmable_transaction_builder::ProgrammableTransactionBuilder,
};

const LISTED: usize = 3;

/// A deployment listing the first three of five validators, enough that one can still leave
/// the minimum committee; the others stay unlisted.
fn deploy(name: &str) -> Result<(Harness, BlastSui, Vec<Pool>)> {
    let mut h = Harness::with_committee(LISTED + 2)?;
    advance_epoch(&mut h);
    let pools = active_pools(&h);
    let stack = BlastSui::deploy(&mut h, &test_work_dir().join(name), &pools[..LISTED])?;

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

#[test]
fn conflicting_validator_grants_roll_back_in_both_orders() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_roles")?;
    let publication = &stack.admin_publication;
    let acl = publication.created(&h, "blast_acl", "ACL")[0];
    let root = publication.created(&h, "blast_acl", "SuperAdminCap")[0];
    let role = |name: &str| parse_sui_type_tag(&format!("{}::blast_sui_domain::{name}", stack.package));
    let cap = h.grant_roles(stack.admin, publication, &[role("MetadataAdmin")?])?;
    for grants in [
        ["grant_validator_admin", "grant_cancel_admin"],
        ["grant_cancel_admin", "grant_validator_admin"],
    ] {
        let mut b = ProgrammableTransactionBuilder::new();
        let acl_arg = b.obj(h.shared(acl, true))?;
        let root_arg = b.obj(h.owned(root))?;
        let id = b.pure(cap)?;
        for grant in grants {
            call(&mut b, stack.package, "blast_sui_domain", grant, vec![], vec![acl_arg, root_arg, id]);
        }
        let rejected = h.impersonate_cap_owner(root, b.finish())?;
        let ExecutionStatus::Failure(failure) = rejected.effects.status() else {
            panic!("conflicting grants succeeded");
        };
        assert_eq!(failure.command, Some(1), "only the second grant should fail");
        let ExecutionFailureStatus::MoveAbort(location, code) = &failure.error else {
            panic!("unexpected failure {:?}", failure.error);
        };
        assert_eq!(location.module.name().as_str(), "blast_sui_domain");
        assert_eq!(*code, 25); // EConflictingValidatorRoles
        assert!(rejected.events.is_empty());
        // Probe the ACL's dynamic fields directly. The shared object's bytes alone cannot prove rollback.
        for name in ["ValidatorAdmin", "CancelAdmin"] {
            let mut b = ProgrammableTransactionBuilder::new();
            h.sign_in_as(&mut b, stack.admin, publication, cap, role(name)?)?;
            h.assert_rolled_back(
                b.finish(),
                Expected::Abort { package: stack.admin, module: "blast_acl", code: 5 },
                &[acl, cap],
                &[h.sender],
            )?;
        }
    }
    let mut b = ProgrammableTransactionBuilder::new();
    h.sign_in_as(&mut b, stack.admin, publication, cap, role("MetadataAdmin")?)?;
    h.execute(b.finish())?.assert_success();

    // Setup exercised admission and delay scheduling. Check the third privileged call too.
    let mut b = ProgrammableTransactionBuilder::new();
    let witness = stack.validator_witness(&h, &mut b)?;
    let (vault, version, system) = stack.inputs(&h, &mut b)?;
    let pool = b.pure(pools[1].pool_id)?;
    call(&mut b, stack.package, "vault", "remove_validator", vec![], vec![vault, version, witness, system, pool]);
    let removed = h.execute(b.finish())?;
    removed.assert_success();
    assert_eq!(emitted(&removed, "VaultSynced"), 1);
    Ok(())
}

#[test]
fn only_a_metadata_grant_corrects_the_registered_currencies_and_receipt_display() -> Result<()> {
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
        let image = b.pure(b"https://www.blast.fun/icon.png".to_vec())?;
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

#[test]
fn instant_mint_stays_paused_after_bootstrap_and_rolls_back_the_whole_transaction() -> Result<()> {
    let (mut h, stack, pools) = deploy("blast_sui_instant_locked")?;
    let mut b = ProgrammableTransactionBuilder::new();
    let (vault, version, system) = stack.inputs(&h, &mut b)?;
    // Include a preceding accounting change to check transaction-wide rollback.
    let top_up = split_gas(&mut b, 1)?;
    call(&mut b, stack.package, "vault", "top_up_fun_reserve", vec![], vec![vault, version, top_up]);
    let pool = b.pure(pools[0].pool_id)?;
    let deposit = split_gas(&mut b, MIST_PER_SUI)?;
    let minimum = b.pure(1u64)?;
    let shares = call(
        &mut b, stack.package, "vault", "mint_blast_sui_instant", vec![],
        vec![vault, version, system, pool, deposit, minimum],
    );
    b.transfer_arg(h.sender, shares);
    h.assert_rolled_back(
        b.finish(),
        Expected::Abort { package: stack.admin, module: "package_version", code: 21 }, // EPaused
        &[stack.vault, stack.version, sui_types::SUI_SYSTEM_STATE_OBJECT_ID],
        &[h.sender],
    )?;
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

    let retired = stack.retire_departed(&mut h, pools[1].pool_id)?;
    retired.assert_success();
    assert_eq!(emitted(&retired, "PoolUnwound"), 1);
    let retry = stack.retire_departed(&mut h, pools[1].pool_id)?;
    assert_failed_with(&retry, "MoveAbort");
    stack.sync(&mut h)?.assert_success();

    Ok(())
}
