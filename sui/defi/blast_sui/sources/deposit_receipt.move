// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `blast_sui::errors` centralizes package abort codes through zero-cost macros. This narrow
// suppression preserves caller-local abort locations and stable package error codes.
#[allow(lint(abort_without_constant))]
/// Self-custodial native stake waiting to enter blast custody after activation.
module blast_sui::deposit_receipt;

// === Public Types ===

/// An owned blastSUI deposit that has not entered vault custody or coin supply.
///
/// `key` is the only ability. The receipt cannot be generically transferred,
/// wrapped, or deleted. Callers can compose with the returned object, then use
/// `keep` to place it in the transaction sender's account.
public struct BlastSuiDepositReceipt has key {
    id: UID,
    vault_id: ID,
    staked_sui: StakedSui,
}

// === Public Functions ===

/// Keeps a returned receipt in the transaction sender's account.
public fun keep(self: BlastSuiDepositReceipt, ctx: &mut TxContext) {
    transfer::transfer(self, ctx.sender());
}

/// Returns the unclaimed principal in full. The framework caps rewards at
/// the pool's available rewards, which can fall below the exchange-rate quote.
/// No minimum blocks this independent exit.
///
/// This exit deliberately needs neither the shared vault nor its package-version
/// object. Native withdrawal works before activation and after validator removal.
public fun cancel(
    self: BlastSuiDepositReceipt,
    system_state: &mut SuiSystemState,
    ctx: &mut TxContext,
): Coin<SUI> {
    let BlastSuiDepositReceipt { id, vault_id, staked_sui } = self;
    let receipt_id = id.to_inner();
    let principal_sui = staked_sui.amount();

    let sui_out = system_state.request_withdraw_stake_non_entry(staked_sui, ctx).into_coin(ctx);
    id.delete();

    events::blast_sui_deposit_cancelled(
        receipt_id,
        vault_id,
        principal_sui,
        sui_out.value(),
    );

    sui_out
}

// === Package Functions ===

/// Creates and shares the receipt Display V2 and returns its update cap for vault custody.
///
/// Only `vault::create` calls this, and only the holder of both treasury caps can reach it:
/// the system registry derives one canonical display per type and rejects every later
/// creation, so a public call would let anyone take the cap and block the deployment.
public(package) fun create_display(
    registry: &mut DisplayRegistry,
    ctx: &mut TxContext,
): DisplayCap<BlastSuiDepositReceipt> {
    let (mut display, cap) = display_registry::new<BlastSuiDepositReceipt>(
        registry,
        internal::permit<BlastSuiDepositReceipt>(),
        ctx,
    );
    display.configure(&cap, default_display_values());

    display.share();

    cap
}

/// Wraps native stake in a key-only receipt without transferring it.
public(package) fun new(
    vault_id: ID,
    staked_sui: StakedSui,
    ctx: &mut TxContext,
): BlastSuiDepositReceipt {
    BlastSuiDepositReceipt {
        id: object::new(ctx),
        vault_id,
        staked_sui,
    }
}

/// Returns the receipt object identifier.
public(package) fun id(self: &BlastSuiDepositReceipt): ID {
    self.id.to_inner()
}

/// Returns the immutable native principal delegated by this receipt.
public(package) fun principal_sui(self: &BlastSuiDepositReceipt): u64 {
    self.staked_sui.amount()
}

/// Returns the first epoch in which this receipt can enter blast custody.
public(package) fun activation_epoch(self: &BlastSuiDepositReceipt): u64 {
    self.staked_sui.activation_epoch()
}

/// Returns the immutable validator-pool identifier bound to this receipt.
public(package) fun pool_id(self: &BlastSuiDepositReceipt): ID {
    self.staked_sui.pool_id()
}

/// Validates the receipt's immutable vault binding.
public(package) fun assert_vault(self: &BlastSuiDepositReceipt, expected_vault_id: ID) {
    assert!(self.vault_id == expected_vault_id, blast_sui::errors::wrong_receipt_vault!());
}

/// Deletes a validated receipt wrapper and releases its native stake.
public(package) fun destroy(self: BlastSuiDepositReceipt): StakedSui {
    let BlastSuiDepositReceipt { id, vault_id: _, staked_sui } = self;
    id.delete();

    staked_sui
}

/// Creation and corrections use the same four wallet fields in the same order, under the
/// same rules: a name and description, then an image URL and a link.
public(package) fun configure_display(
    display: &mut Display<BlastSuiDepositReceipt>,
    cap: &DisplayCap<BlastSuiDepositReceipt>,
    values: vector<String>,
) {
    metadata::assert_text(&values[0]);
    metadata::assert_text(&values[1]);
    metadata::assert_image_url(&values[2]);
    metadata::assert_url(&values[3]);

    display_fields().zip_do!(values, |field, value| display.set(cap, field, value));
}

// === Private Functions ===

fun display_fields(): vector<String> {
    vector[
        b"name".to_string(),
        b"description".to_string(),
        b"image_url".to_string(),
        b"link".to_string(),
    ]
}

fun default_display_values(): vector<String> {
    vector[
        b"blastSUI Deposit Receipt".to_string(),
        b"SUI delegated to a Blast validator. Claim blastSUI after activation, or cancel for SUI at any time.".to_string(),
        // Wallets replace {id} with the receipt's own ID. The server draws the time left to claim.
        b"https://www.blast.fun/api/v1/lst/receipts/{id}/image".to_string(),
        b"https://www.blast.fun".to_string(),
    ]
}

// === Test-Only Functions ===

#[test_only]
public fun display_metadata_for_testing(): (vector<String>, vector<String>) {
    (display_fields(), default_display_values())
}

#[test_only]
public fun fields_for_testing(self: &BlastSuiDepositReceipt): (ID, ID, ID, u64, u64) {
    (
        self.id.to_inner(),
        self.vault_id,
        self.staked_sui.pool_id(),
        self.staked_sui.amount(),
        self.staked_sui.activation_epoch(),
    )
}

// === Imports ===

use blast_sui::{events, metadata};

use std::string::String;

use sui::{
    coin::Coin,
    display_registry::{Self, Display, DisplayCap, DisplayRegistry},
    sui::SUI,
};

use sui_system::{
    staking_pool::StakedSui,
    sui_system::SuiSystemState,
};

use fun configure_display as Display.configure;
