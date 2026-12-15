// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Irreversible community donations. The executor fronts the launch and has no access to the vault.
/// A separate verifier certifies the locked position and matching inventory before reimbursement.
module blast_robinhood::blast_robinhood;

// === Constants ===

const USDC_TYPE: vector<u8> = b"dba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC";
const MINIMUM: u64 = 1_000_000;
const LIQUIDITY: u64 = 200_000_000;
const INVENTORY: u64 = 100_000_000;
const SERVICE: u64 = 25_000_000;
const TARGET: u64 = LIQUIDITY + INVENTORY + SERVICE;

// === Public Types ===

public struct Registry has key { id: UID }

/// Consumed once when setting the independent verification wallet and fixed recipients.
public struct BootstrapCap has key { id: UID }

public struct Policy has key {
    id: UID,
    provider: address,
    inventory: address,
    treasury: address,
}

public struct VerifierCap has key { id: UID }

public struct CampaignKey<phantom Meme>() has copy, drop, store;

public struct Campaign<phantom Meme, phantom Usdc> has key {
    id: UID,
    vault: ID,
    funds: Balance<Usdc>,
    settlement: Option<Settlement>,
}

/// The verifier signs a transaction binding all outputs to this specific campaign.
/// The digest commits to the off-chain finality, bridge, LP and inventory evidence.
public struct Settlement has copy, drop, store {
    token: vector<u8>,
    pool: vector<u8>,
    evidence: vector<u8>,
}

public struct Opened<phantom Meme> has copy, drop {
    campaign: ID,
    vault: ID,
    pool: ID,
}

public struct Donated has copy, drop {
    campaign: ID,
    amount: u64,
    raised: u64,
}

public struct Settled has copy, drop {
    campaign: ID,
    result: Settlement,
}

public struct TokenKey(vector<u8>) has copy, drop, store;

// === Private Initialization ===

fun init(ctx: &mut TxContext) {
    transfer::transfer(BootstrapCap { id: object::new(ctx) }, ctx.sender());
}

// === Public Functions ===

/// Freeze the pilot's terms before any campaign can open.
public fun configure(
    cap: BootstrapCap,
    verifier: address,
    provider: address,
    inventory: address,
    treasury: address,
    ctx: &mut TxContext,
) {
    assert!(
        verifier != @0x0 && provider != @0x0 && inventory != @0x0 && treasury != @0x0
        && verifier != provider && verifier != inventory && verifier != treasury
        && provider != inventory && provider != treasury && inventory != treasury,
        EInvalidPolicy,
    );

    let BootstrapCap { id } = cap;
    id.delete();
    transfer::transfer(VerifierCap { id: object::new(ctx) }, verifier);
    transfer::freeze_object(Policy { id: object::new(ctx), provider, inventory, treasury });
    transfer::share_object(Registry { id: object::new(ctx) });
}

/// Only a real migrated Blast vault can witness the source market. Never borrow its LP.
public fun open<Meme, Quote, Usdc>(registry: &mut Registry, vault: &Vault<Meme, Quote>) {
    check_asset<Usdc>();

    let campaign = create<Meme, Usdc>(registry, object::id(vault));
    sui::event::emit(Opened<Meme> { campaign: campaign.id.to_inner(), vault: object::id(vault), pool: vault.pool_id() });
    transfer::share_object(campaign);
}

/// The final donor may fill a remainder below the usual minimum. Reject stale overfills.
public fun donate<Meme, Usdc>(campaign: &mut Campaign<Meme, Usdc>, payment: Coin<Usdc>) {
    let previous = campaign.funds.value();
    assert!(campaign.settlement.is_none() && previous < TARGET, EClosed);
    let amount = payment.value();
    let remaining = TARGET - previous;
    assert!(amount <= remaining && (amount >= MINIMUM || amount == remaining), EBadAmount);

    coin::put(&mut campaign.funds, payment);
    sui::event::emit(Donated { campaign: campaign.id.to_inner(), amount, raised: previous + amount });
}

/// One trusted attestation. This does not independently verify a foreign chain proof.
public fun settle<Meme, Usdc>(
    _: &VerifierCap,
    registry: &mut Registry,
    policy: &Policy,
    campaign: &mut Campaign<Meme, Usdc>,
    token: vector<u8>,
    pool: vector<u8>,
    evidence: vector<u8>,
    ctx: &mut TxContext,
) {
    assert!(campaign.settlement.is_none(), EClosed);
    assert!(campaign.funds.value() == TARGET, ENotFunded);
    assert!(
        token.length() == 20 && pool.length() == 20 && evidence.length() == 32
        && token != pool && token != x"0000000000000000000000000000000000000000"
        && pool != x"0000000000000000000000000000000000000000"
        && evidence != x"0000000000000000000000000000000000000000000000000000000000000000",
        EBadSettlement,
    );
    let key = TokenKey(token);
    assert!(!sui::dynamic_field::exists(&registry.id, key), ETokenUsed);

    let result = Settlement { token, pool, evidence };
    let id = campaign.id.to_inner();
    sui::dynamic_field::add(&mut registry.id, key, id);
    campaign.settlement.fill(result);
    transfer::public_transfer(coin::take(&mut campaign.funds, LIQUIDITY, ctx), policy.provider);
    transfer::public_transfer(coin::take(&mut campaign.funds, INVENTORY, ctx), policy.inventory);
    transfer::public_transfer(coin::take(&mut campaign.funds, SERVICE, ctx), policy.treasury);
    sui::event::emit(Settled { campaign: id, result });
}

// === Private Functions ===

fun check_asset<Usdc>() {
    assert!(std::type_name::with_original_ids<Usdc>().into_string().into_bytes() == USDC_TYPE, EWrongAsset);
}

fun create<Meme, Usdc>(registry: &mut Registry, vault: ID): Campaign<Meme, Usdc> {
    let key = CampaignKey<Meme>();
    assert!(!sui::derived_object::exists(&registry.id, key), EAlreadyOpened);

    Campaign {
        id: sui::derived_object::claim(&mut registry.id, key),
        vault,
        funds: sui::balance::zero(),
        settlement: option::none(),
    }
}

// === Test-Only Functions ===

#[test_only]
#[test]
fun final_donor_can_fill_one_atom_and_settle_once() {
    let mut scenario = sui::test_scenario::begin(@1);
    let ctx_ref = scenario.ctx();
    let mut registry = Registry { id: object::new(ctx_ref) };
    let mut campaign = create<u8, u16>(&mut registry, object::id_from_address(@0x42));
    let id = campaign.id.to_inner();

    campaign.donate(coin::mint_for_testing(TARGET - 1, ctx_ref));
    campaign.donate(coin::mint_for_testing(1, ctx_ref));
    assert!(campaign.funds.value() == TARGET);
    let events = sui::event::events_by_type<Donated>();
    assert!(events.length() == 2);
    assert!(events[0] == Donated { campaign: id, amount: TARGET - 1, raised: TARGET - 1 });
    assert!(events[1] == Donated { campaign: id, amount: 1, raised: TARGET });

    certify(&mut registry, &mut campaign, ctx_ref);
    assert!(campaign.funds.value() == 0);
    let settlements = sui::event::events_by_type<Settled>();
    assert!(settlements.length() == 1);
    assert!(settlements[0].campaign == id && settlements[0].result == *campaign.settlement.borrow());
    std::unit_test::destroy(campaign);
    std::unit_test::destroy(registry);
    scenario.next_tx(@1);
    assert!(coin::burn_for_testing(scenario.take_from_address<Coin<u16>>(@2)) == 200_000_000);
    assert!(coin::burn_for_testing(scenario.take_from_address<Coin<u16>>(@3)) == 100_000_000);
    assert!(coin::burn_for_testing(scenario.take_from_address<Coin<u16>>(@4)) == 25_000_000);
    scenario.end();
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EWrongAsset, location = blast_robinhood::blast_robinhood)]
fun rejects_impostor() {
    check_asset<u16>();
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EBadSettlement, location = blast_robinhood::blast_robinhood)]
fun rejects_empty_proof() {
    let mut ctx = tx_context::dummy();
    let mut registry = Registry { id: object::new(&mut ctx) };
    let mut campaign = create<u8, u16>(&mut registry, object::id_from_address(@1));
    campaign.donate(coin::mint_for_testing(TARGET, &mut ctx));
    let verifier = VerifierCap { id: object::new(&mut ctx) };
    let policy = Policy { id: object::new(&mut ctx), provider: @2, inventory: @3, treasury: @4 };
    settle(&verifier, &mut registry, &policy, &mut campaign,
        x"0101010101010101010101010101010101010101",
        x"0202020202020202020202020202020202020202", vector[], &mut ctx);
    abort 99
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::ETokenUsed, location = blast_robinhood::blast_robinhood)]
fun forbids_reusing_a_destination() {
    let mut ctx = tx_context::dummy();
    let mut registry = Registry { id: object::new(&mut ctx) };
    let mut first = create<u8, u16>(&mut registry, object::id_from_address(@1));
    let mut other = create<u32, u16>(&mut registry, object::id_from_address(@2));
    first.donate(coin::mint_for_testing(TARGET, &mut ctx));
    other.donate(coin::mint_for_testing(TARGET, &mut ctx));
    certify(&mut registry, &mut first, &mut ctx);
    certify(&mut registry, &mut other, &mut ctx);
    abort 99
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EBadAmount, location = blast_robinhood::blast_robinhood)]
fun rejects_small_donation() {
    exercise(MINIMUM - 1, 0, false);
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EBadAmount, location = blast_robinhood::blast_robinhood)]
fun rejects_competing_final_donation() {
    exercise(TARGET - 1, MINIMUM, false);
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EClosed, location = blast_robinhood::blast_robinhood)]
fun rejects_closed_before_amount_check() {
    exercise(TARGET, 0, false);
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::ENotFunded, location = blast_robinhood::blast_robinhood)]
fun rejects_early_payment() {
    exercise(TARGET - 1, 0, true);
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EClosed, location = blast_robinhood::blast_robinhood)]
fun rejects_repeat_payment() {
    exercise(TARGET, 0, true);
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EInvalidPolicy, location = blast_robinhood::blast_robinhood)]
fun verifier_cannot_be_paid() {
    let mut ctx = tx_context::dummy();
    configure(BootstrapCap { id: object::new(&mut ctx) }, @1, @2, @3, @1, &mut ctx);
}

#[test_only]
#[test]
#[expected_failure(abort_code = blast_robinhood::blast_robinhood::EAlreadyOpened, location = blast_robinhood::blast_robinhood)]
fun cannot_split_one_coin_across_vaults() {
    let mut ctx = tx_context::dummy();
    let mut registry = Registry { id: object::new(&mut ctx) };
    std::unit_test::destroy(create<u8, u16>(&mut registry, object::id_from_address(@1)));
    std::unit_test::destroy(create<u8, u16>(&mut registry, object::id_from_address(@2)));
    std::unit_test::destroy(registry);
}

#[test_only]
fun exercise(first: u64, second: u64, pay: bool) {
    let mut ctx = tx_context::dummy();
    let mut registry = Registry { id: object::new(&mut ctx) };
    let mut campaign = create<u8, u16>(&mut registry, object::id_from_address(@0x42));
    campaign.donate(coin::mint_for_testing(first, &mut ctx));
    if (pay) {
        certify(&mut registry, &mut campaign, &mut ctx);
        certify(&mut registry, &mut campaign, &mut ctx);
    } else {
        campaign.donate(coin::mint_for_testing(second, &mut ctx));
    };
    std::unit_test::destroy(campaign);
    std::unit_test::destroy(registry);
}

#[test_only]
fun certify<Meme, Usdc>(registry: &mut Registry, campaign: &mut Campaign<Meme, Usdc>, ctx: &mut TxContext) {
    let verifier = VerifierCap { id: object::new(ctx) };
    let policy = Policy { id: object::new(ctx), provider: @2, inventory: @3, treasury: @4 };
    settle(
        &verifier,
        registry,
        &policy,
        campaign,
        x"0101010101010101010101010101010101010101",
        x"0202020202020202020202020202020202020202",
        x"0303030303030303030303030303030303030303030303030303030303030303",
        ctx,
    );
    std::unit_test::destroy(verifier);
    std::unit_test::destroy(policy);
}

// === Errors ===

#[error(code = 0)]
const EInvalidPolicy: vector<u8> = b"All four destinations must be different and nonzero.";
#[error(code = 1)]
const EWrongAsset: vector<u8> = b"Only native Sui USDC is supported.";
#[error(code = 2)]
const EClosed: vector<u8> = b"Campaign already funded or settled.";
#[error(code = 3)]
const EBadAmount: vector<u8> = b"Donation outside remaining bounds.";
#[error(code = 4)]
const ENotFunded: vector<u8> = b"Funding is incomplete.";
#[error(code = 5)]
const EBadSettlement: vector<u8> = b"Invalid destination identifiers or evidence.";
#[error(code = 6)]
const ETokenUsed: vector<u8> = b"Robinhood token already registered.";
#[error(code = 7)]
const EAlreadyOpened: vector<u8> = b"A campaign for this coin already exists.";

// === Imports ===

use blast_vault::vault::Vault;
use sui::{balance::Balance, coin::{Self, Coin}};
