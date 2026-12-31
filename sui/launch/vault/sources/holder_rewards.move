// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the rewards module's abort location.
#[allow(lint(abort_without_constant))]
/// Holder rewards: rounds funded from a vault's holder-reward route and paid by Merkle proof.
///
/// Blast's off-chain system turns checkpointed holder balances into a Merkle allocation, and a
/// `RewardsAdmin` schedules it as a round on the vault. Once the vault's round delay has elapsed,
/// anyone publishes it, reserving its Meme and Quote budget from the vault. The root commits a
/// Merkle-sum tree (`reward_tree`), and scheduling opens its last leaf to prove the round's leaf
/// count and totals, so the leaves that verify can never add up to more than the budget. It does not
/// open the other leaves: whoever builds the tree must open every leaf off chain first, because one
/// that does not verify is never paid. Anyone can relay a proof afterwards; each leaf pays its committed beneficiary once, and anyone closes the round at
/// its deadline, returning what is left to the vault.
///
/// Allocate only to accounts that can receive Meme and withdraw Quote credits. A claimed
/// leaf never returns to the vault. Exclude object-held balances when building the tree, and check
/// every leaf during the round's notice, while `cancel_round` can still stop it.
module blast_vault::holder_rewards;

// === Public Types ===

/// Marks a round whose root commits a Merkle-sum tree. A round without it was published by version
/// 1 and keeps paying proofs of its plain Merkle tree.
public struct SumTreeKey() has copy, drop, store;

/// A published round: independently funded claims with optional, one-shot gas custody that claims
/// never touch, returned to its vault at the claim deadline.
public struct Round<phantom Meme, phantom Quote> has key {
    id: UID,
    vault_id: ID,
    number: u64,
    claim_deadline_at_ms: u64,
    root: vector<u8>,
    leaf_count: u64,
    claimed_bitmap: vector<u256>,
    meme: Balance<Meme>,
    quote: Balance<Quote>,
    treasury: address,
    gas_reserve: Option<Balance<Quote>>,
}

// === Public Functions ===

/// Deprecated: always aborts. A round scheduled here could promise more than its budget.
#[deprecated(note = b"Use `schedule_proven_round`, which checks the round's total.")]
public fun schedule_round<Meme, Quote>(
    _: &mut Vault<Meme, Quote>,
    _: &AdminWitness<RewardsAdmin>,
    _: &PackageVersion<BLAST_VAULT_PACKAGE>,
    _: u64,
    _: u64,
    _: u64,
    _: vector<u8>,
    _: vector<u8>,
    _: u64,
    _: u64,
    _: u64,
    _: u64,
    _: u64,
    _: address,
    _: &Clock,
) {
    abort blast_vault::errors::unproven_round!()
}

/// Schedules a round's terms for publication after the vault's applied round delay, replacing
/// any scheduled round or delay change. The terms' static checks run now; the round number,
/// interval, and budget are checked against the vault now to fail fast and again at publication.
/// `end_checkpoint` becomes the vault's cursor that every later round must start at or after, so it
/// must not exceed a ceiling the `Clock` implies.
/// A zero reserve disables gas reimbursement. Gas attribution remains off chain.
///
/// `expected_treasury` must be the treasury's destination now or its pending one, and must be its
/// destination at publication.
///
/// The last three arguments open the tree's last leaf, at index `leaf_count - 1`: its beneficiary
/// and amounts, and its `proof` of 48-byte `reward_tree` entries. They must show that `root`
/// commits exactly `leaf_count` leaves adding up to `meme_amount` and `quote_amount`.
public fun schedule_proven_round<Meme, Quote>(
    vault: &mut Vault<Meme, Quote>,
    _: &AdminWitness<RewardsAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    number: u64,
    start_checkpoint: u64,
    end_checkpoint: u64,
    root: vector<u8>,
    manifest_digest: vector<u8>,
    leaf_count: u64,
    meme_amount: u64,
    quote_amount: u64,
    gas_reserve_amount: u64,
    claim_window_duration_ms: u64,
    expected_treasury: address,
    last_beneficiary: address,
    last_meme_amount: u64,
    last_quote_amount: u64,
    last_proof: vector<vector<u8>>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::admin_pause_bit!());
    let terms = vault::new_round_terms(
        number,
        start_checkpoint,
        end_checkpoint,
        root,
        manifest_digest,
        leaf_count,
        meme_amount,
        quote_amount,
        gas_reserve_amount,
        claim_window_duration_ms,
        expected_treasury,
    );
    assert!(
        end_checkpoint <= clock.timestamp_ms() / constants::min_ms_per_checkpoint!(),
        blast_vault::errors::future_checkpoint!(),
    );
    assert!(
        expected_treasury == treasury.destination()
            || treasury.pending_destination().is_some_and!(|proposal| {
                proposal.proposal_value() == expected_treasury
            }),
        blast_vault::errors::treasury_changed!(),
    );
    assert_fundable(vault, &terms);

    let last_index = leaf_count - 1;
    let last_leaf = reward_leaf(
        constants::proven_reward_leaf_domain!(),
        object::id(vault),
        number,
        last_index,
        last_beneficiary,
        last_meme_amount,
        last_quote_amount,
    );
    let totals = reward_tree::open(
        root,
        last_leaf,
        last_index,
        leaf_count,
        last_meme_amount,
        last_quote_amount,
        &last_proof,
    );
    assert!(
        totals.is_some_and!(|totals| {
            totals.meme_amount() == meme_amount && totals.quote_amount() == quote_amount
        }),
        blast_vault::errors::round_mismatch!(),
    );

    vault.set_proven_root(root);
    vault.schedule_round_publication(terms, clock);
}

/// Publishes the scheduled round once its delay has elapsed: its root must be the one
/// `schedule_proven_round` checked, the treasury must still be the expected one, and the round's
/// number, interval, and budget must still fit the vault. A round left scheduled by version 1 was
/// never checked, so it must be scheduled again. Funds
/// holder claims and optional gas custody separately, with claims open for the scheduled window
/// from now, and shares the round. Anyone may call it.
public fun publish_round<Meme, Quote>(
    vault: &mut Vault<Meme, Quote>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::admin_pause_bit!());
    let terms = vault.take_round_publication(clock);
    assert!(vault.take_proven_root() == option::some(terms.root()), blast_vault::errors::unproven_round!());
    let treasury_address = treasury.destination();
    assert!(
        treasury_address == terms.expected_treasury(),
        blast_vault::errors::treasury_changed!(),
    );
    assert_fundable(vault, &terms);
    let claim_deadline_at_ms = clock
        .timestamp_ms()
        .checked_add(terms.claim_window_duration_ms())
        .destroy_or!(abort blast_vault::errors::claim_deadline_overflow!());

    let vault_id = object::id(vault);
    let gas_reserve_amount = terms.gas_reserve_amount();
    let (meme, mut quote) = vault.fund_round(
        terms.end_checkpoint(),
        terms.meme_amount(),
        terms.quote_amount() + gas_reserve_amount,
    );
    let gas_reserve = if (gas_reserve_amount > 0) option::some(quote.split(gas_reserve_amount))
    else option::none();
    let mut round = Round<Meme, Quote> {
        id: object::new(ctx),
        vault_id,
        number: terms.number(),
        claim_deadline_at_ms,
        root: terms.root(),
        leaf_count: terms.leaf_count(),
        claimed_bitmap: vector::tabulate!(terms.leaf_count().div_ceil(256), |_| 0u256),
        meme,
        quote,
        treasury: treasury_address,
        gas_reserve,
    };
    dynamic_field::add(&mut round.id, SumTreeKey(), true);
    let (meme_unallocated, quote_unallocated) = vault.rewards_balances();

    blast_vault_events::round_published<Meme, Quote>(
        vault_id,
        round.id.to_inner(),
        terms.number(),
        terms.start_checkpoint(),
        terms.end_checkpoint(),
        claim_deadline_at_ms,
        terms.root(),
        terms.manifest_digest(),
        terms.leaf_count(),
        terms.meme_amount(),
        terms.quote_amount(),
        meme_unallocated,
        quote_unallocated,
        treasury_address,
        gas_reserve_amount,
    );
    transfer::share_object(round);
}

/// Cancels the scheduled round, even a ready one; nothing was reserved, so no balance moves.
public fun cancel_round<Meme, Quote>(
    vault: &mut Vault<Meme, Quote>,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    vault.cancel_round_publication();
}

/// Schedules a new round delay after the applied one, replacing any scheduled round.
public fun schedule_round_delay<Meme, Quote>(
    vault: &mut Vault<Meme, Quote>,
    _: &AdminWitness<RewardsAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    delay_ms: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::admin_pause_bit!());

    vault.schedule_round_publication_delay(delay_ms, clock);
}

/// Applies a ready round-delay change; anyone may call it.
public fun apply_round_delay<Meme, Quote>(
    vault: &mut Vault<Meme, Quote>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::admin_pause_bit!());

    vault.apply_round_publication_delay(clock);
}

/// Cancels the pending round-delay change, even a ready one.
public fun cancel_round_delay<Meme, Quote>(
    vault: &mut Vault<Meme, Quote>,
    _: &AdminWitness<CancelAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
) {
    package_version.assert_current(constants::version!());

    vault.cancel_round_publication_delay();
}

/// Sends Meme and credits Quote to the committed beneficiary before the claim deadline.
/// A Quote restriction affects only withdrawal of the credit, which survives round closure.
/// A round version 1 published pays Quote as a coin, as its leaves may name objects or other
/// addresses that cannot redeem a credit; there a restriction aborts the claim.
/// Anyone may relay an unchanged proof. `proof` holds the 48-byte `reward_tree` entries beside the
/// leaf's path, or the 32-byte siblings of a round version 1 published. Claims never pause.
public fun claim<Meme, Quote>(
    self: &mut Round<Meme, Quote>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
    proof: vector<vector<u8>>,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    assert!(
        clock.timestamp_ms() < self.claim_deadline_at_ms,
        blast_vault::errors::claims_closed!(),
    );
    assert!(index < self.leaf_count, blast_vault::errors::invalid_index!());
    let (word, bit) = claim_bit(index);
    assert!(self.claimed_bitmap[word] & bit == 0, blast_vault::errors::already_claimed!());
    assert!(beneficiary != @0x0, blast_vault::errors::invalid_beneficiary!());
    assert!(meme_amount > 0 || quote_amount > 0, blast_vault::errors::empty_claim!());
    assert!(
        self.commits_allocation(index, beneficiary, meme_amount, quote_amount, &proof),
        blast_vault::errors::invalid_proof!(),
    );

    let claimed_word = &mut self.claimed_bitmap[word];
    *claimed_word = *claimed_word | bit;
    payout::pay(&mut self.meme, meme_amount, beneficiary, ctx);
    let is_sum_tree = self.is_sum_tree();
    pay_quote(&mut self.quote, quote_amount, beneficiary, is_sum_tree, ctx);

    blast_vault_events::reward_claimed<Meme, Quote>(
        self.id.to_inner(),
        index,
        beneficiary,
        meme_amount,
        quote_amount,
        self.meme.value(),
        self.quote.value(),
    );
}

/// Credits the round's treasury once for measured gas costs and returns the unused reserve
/// to the vault immediately, even when the treasury cannot yet withdraw Quote. A round version 1
/// published pays its treasury a coin.
public fun settle_gas_reserve<Meme, Quote>(
    self: &mut Round<Meme, Quote>,
    _: &AdminWitness<RewardsAdmin>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    vault: &mut Vault<Meme, Quote>,
    reimbursement_amount: u64,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    // A one-shot, budgeted reimbursement remains available during an admin pause.
    assert!(self.vault_id == object::id(vault), blast_vault::errors::wrong_vault!());
    assert!(self.gas_reserve.is_some(), blast_vault::errors::reserve_settled!());
    assert!(
        reimbursement_amount <= self.gas_reserve.borrow().value(),
        blast_vault::errors::over_reserve!(),
    );

    let mut reserve = self.gas_reserve.extract();
    let reserve_returned = reserve.value() - reimbursement_amount;
    pay_quote(&mut reserve, reimbursement_amount, self.treasury, self.is_sum_tree(), ctx);
    vault.restore_rewards(balance::zero(), reserve);
    let (_, quote_unallocated) = vault.rewards_balances();

    blast_vault_events::gas_reserve_settled<Meme, Quote>(
        self.vault_id,
        self.id.to_inner(),
        self.number,
        self.treasury,
        reimbursement_amount,
        reserve_returned,
        quote_unallocated,
    );
}

/// Closes the round at or after its claim deadline, returning every unclaimed holder balance and
/// any unsettled reserve to its vault, so missing settlement authority cannot strand custody.
/// Anyone may call it.
public fun close_round<Meme, Quote>(
    self: Round<Meme, Quote>,
    package_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    vault: &mut Vault<Meme, Quote>,
    clock: &Clock,
    _: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    assert!(self.vault_id == object::id(vault), blast_vault::errors::wrong_vault!());
    assert!(
        clock.timestamp_ms() >= self.claim_deadline_at_ms,
        blast_vault::errors::claims_still_open!(),
    );

    let Round { mut id, vault_id, number, meme, mut quote, gas_reserve, .. } = self;
    let _: Option<bool> = dynamic_field::remove_opt(&mut id, SumTreeKey());
    let (meme_returned, quote_returned) = (meme.value(), quote.value());
    let reserve = gas_reserve.destroy_or!(balance::zero());
    let gas_reserve_returned = reserve.value();
    quote.join(reserve);
    vault.restore_rewards(meme, quote);

    blast_vault_events::round_closed<Meme, Quote>(
        vault_id,
        id.to_inner(),
        number,
        meme_returned,
        quote_returned,
        gas_reserve_returned,
    );
    id.delete();
}

// === Private Functions ===

/// Checks `terms` against the vault: the next round number, an interval at or after the previous
/// round's end, and a holder budget plus gas reserve within the unreserved rewards.
fun assert_fundable<Meme, Quote>(vault: &Vault<Meme, Quote>, terms: &RoundTerms) {
    assert!(terms.number() == vault.next_round(), blast_vault::errors::wrong_round!());
    assert!(
        vault.last_checkpoint().is_none_or!(|prior_end| *prior_end <= terms.start_checkpoint()),
        blast_vault::errors::overlapping_interval!(),
    );
    let (available_meme, available_quote) = vault.rewards_balances();
    assert!(
        terms.meme_amount() <= available_meme
            && terms.quote_amount() <= available_quote
            && terms.gas_reserve_amount() <= available_quote - terms.quote_amount(),
        blast_vault::errors::insufficient_budget!(),
    );
}

/// Whether `schedule_proven_round` built the round; otherwise version 1 published it.
fun is_sum_tree<Meme, Quote>(self: &Round<Meme, Quote>): bool {
    dynamic_field::exists(&self.id, SumTreeKey())
}

/// Pays `amount` to `recipient` as a payout credit, or as a coin for a round version 1 published.
fun pay_quote<Quote>(
    balance: &mut Balance<Quote>,
    amount: u64,
    recipient: address,
    is_credit: bool,
    ctx: &mut TxContext,
) {
    if (is_credit) blast_partners::blast_partners::credit(balance.split(amount), recipient, ctx)
    else payout::pay(balance, amount, recipient, ctx)
}

/// Whether the round's root commits this allocation at `index`, under the tree it was published
/// with.
fun commits_allocation<Meme, Quote>(
    self: &Round<Meme, Quote>,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
    proof: &vector<vector<u8>>,
): bool {
    let is_sum_tree = self.is_sum_tree();
    let domain = if (is_sum_tree) constants::proven_reward_leaf_domain!()
    else constants::reward_leaf_domain!();
    let digest = reward_leaf(
        domain,
        self.vault_id,
        self.number,
        index,
        beneficiary,
        meme_amount,
        quote_amount,
    );

    if (is_sum_tree) {
        reward_tree::open(
            self.root,
            digest,
            index,
            self.leaf_count,
            meme_amount,
            quote_amount,
            proof,
        ).is_some()
    } else merkle::verify(self.root, digest, index, self.leaf_count, proof)
}

/// Locates leaf `index` in the claim bitmap as its word and the bit within that word, 256 leaves
/// per word.
fun claim_bit(index: u64): (u64, u256) {
    (index / 256, 1u256 << ((index % 256) as u8))
}

/// The digest of one beneficiary's allocation; the unique vault ID and its increasing round
/// number separate every round's leaves, and `domain` the two kinds of tree.
fun reward_leaf(
    domain: vector<u8>,
    vault_id: ID,
    round_number: u64,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
): vector<u8> {
    let mut payload = bcs::to_bytes(&vault_id);
    payload.append(bcs::to_bytes(&round_number));
    payload.append(bcs::to_bytes(&index));
    payload.append(bcs::to_bytes(&beneficiary));
    payload.append(bcs::to_bytes(&meme_amount));
    payload.append(bcs::to_bytes(&quote_amount));

    merkle::leaf(domain, payload)
}

// === Test-Only Functions ===

#[test_only]
/// The leaf digest a claim on a proven round verifies, for building expected roots.
public fun proven_reward_leaf_for_testing(
    vault_id: ID,
    round_number: u64,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
): vector<u8> {
    reward_leaf(
        constants::proven_reward_leaf_domain!(),
        vault_id,
        round_number,
        index,
        beneficiary,
        meme_amount,
        quote_amount,
    )
}

#[test_only]
/// Turns a published round into one version 1 published: a plain Merkle root and no marker.
public fun as_version_1_for_testing<Meme, Quote>(self: &mut Round<Meme, Quote>, root: vector<u8>) {
    let _: bool = dynamic_field::remove(&mut self.id, SumTreeKey());
    self.root = root;
}

#[test_only]
/// The leaf digest a claim on a version 1 round verifies, for building expected roots.
public fun reward_leaf_for_testing(
    vault_id: ID,
    round_number: u64,
    index: u64,
    beneficiary: address,
    meme_amount: u64,
    quote_amount: u64,
): vector<u8> {
    reward_leaf(
        constants::reward_leaf_domain!(),
        vault_id,
        round_number,
        index,
        beneficiary,
        meme_amount,
        quote_amount,
    )
}

#[test_only]
/// The Meme and Quote the round still holds for unpaid leaves, and its pending gas reserve.
public fun round_balances_for_testing<Meme, Quote>(
    self: &Round<Meme, Quote>,
): (u64, u64, Option<u64>) {
    (self.meme.value(), self.quote.value(), self.gas_reserve.map_ref!(|reserve| reserve.value()))
}

#[test_only]
/// Whether leaf `index` has been paid.
public fun is_claimed_for_testing<Meme, Quote>(self: &Round<Meme, Quote>, index: u64): bool {
    let (word, bit) = claim_bit(index);
    self.claimed_bitmap[word] & bit != 0
}

// === Imports ===

use blast_admin::{blast_acl::AdminWitness, package_version::PackageVersion};

use blast_core::{
    blast_domain::{CancelAdmin, RewardsAdmin},
    blast_treasury::Treasury,
    merkle,
    payout
};

use blast_vault::{
    blast_vault_events,
    blast_vault_package::BLAST_VAULT_PACKAGE,
    constants,
    reward_tree,
    vault::{Self, RoundTerms, Vault}
};

use std::bcs;

use sui::{balance::{Self, Balance}, clock::Clock, dynamic_field};
