// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[allow(unused_const)]
/// Abort codes shared by route configuration and campaign custody.
module blast_expansion::errors;

// === Errors ===

#[test_only]
/// Use a foreign Wormhole domain and a nonzero quote token.
const EInvalidDestination: u64 = 0;
#[test_only]
/// Choose distinct nonzero worker, verifier and treasury addresses.
const EInvalidRecipients: u64 = 1;
#[test_only]
/// Liquidity must be positive and the target must fit in u64.
const EInvalidBudget: u64 = 2;
#[test_only]
/// The minimum must be between one atom and the target.
const EInvalidMinimum: u64 = 3;
#[test_only]
/// The route already has these terms and payment type.
const EUnchangedRoute: u64 = 4;
#[test_only]
/// The destination has no approved route.
const EMissingRoute: u64 = 5;
#[test_only]
/// Use the configured payment coin type.
const EWrongPayment: u64 = 6;
#[test_only]
/// This coin already has a campaign on this destination.
const EAlreadyOpened: u64 = 7;
#[test_only]
/// The campaign no longer accepts this operation.
const EClosed: u64 = 8;
#[test_only]
/// Give at least the minimum or the exact remainder without overfilling.
const EBadAmount: u64 = 9;
#[test_only]
/// The capability belongs to a different campaign.
const EWrongCampaign: u64 = 10;
#[test_only]
/// The worker can only collect a fully funded budget.
const ENotFunded: u64 = 11;
#[test_only]
/// Settlement requires a dispatched campaign.
const ENotDispatched: u64 = 12;
#[test_only]
/// Supply distinct nonzero destination identifiers and a nonzero 32-byte evidence digest.
const EBadSettlement: u64 = 13;
#[test_only]
/// This token already identifies a campaign on the destination.
const ETokenUsed: u64 = 14;

macro public(package) fun invalid_destination(): u64 { 0 }
macro public(package) fun invalid_recipients(): u64 { 1 }
macro public(package) fun invalid_budget(): u64 { 2 }
macro public(package) fun invalid_minimum(): u64 { 3 }
macro public(package) fun unchanged_route(): u64 { 4 }
macro public(package) fun missing_route(): u64 { 5 }
macro public(package) fun wrong_payment(): u64 { 6 }
macro public(package) fun already_opened(): u64 { 7 }
macro public(package) fun closed(): u64 { 8 }
macro public(package) fun bad_amount(): u64 { 9 }
macro public(package) fun wrong_campaign(): u64 { 10 }
macro public(package) fun not_funded(): u64 { 11 }
macro public(package) fun not_dispatched(): u64 { 12 }
macro public(package) fun bad_settlement(): u64 { 13 }
macro public(package) fun token_used(): u64 { 14 }
