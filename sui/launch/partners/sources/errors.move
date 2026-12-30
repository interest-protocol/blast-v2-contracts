// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[allow(unused_const)]
/// Package error registry: numeric macros and matching test-only constants.
module blast_partners::errors;

// === Errors ===

#[test_only]
/// A partner's recipient must not be the zero address.
const EInvalidRecipient: u64 = 0;

#[test_only]
/// A partner's share must be at most 80% of Blast's fee.
const EShareAboveMax: u64 = 1;

#[test_only]
/// An update must change the value it sets or proposes.
const EUnchanged: u64 = 2;

#[test_only]
/// Only the partner's applied cap may set its recipient.
const ENotLiveCap: u64 = 3;

#[test_only]
/// The partner list does not accept the partner now.
const EPartnerNotAccepted: u64 = 4;

#[test_only]
/// The credit owner is restricted or the issuer has paused this asset.
const EWithdrawalRestricted: u64 = 5;

#[test_only]
/// The partner has no nominated cap to confirm.
const ENoCapNomination: u64 = 6;

#[test_only]
/// Only the nominated cap confirms the nomination.
const ENotNominatedCap: u64 = 7;

#[test_only]
/// Only the address Blast named as the cap's holder may confirm it.
const ENotNominatedHolder: u64 = 8;

#[test_only]
/// The function is deprecated and always aborts. Its documentation names the replacement.
const EDeprecatedFunction: u64 = 9;

#[test_only]
/// A nominated PartnerCap must have a nonzero ID.
const EInvalidCapId: u64 = 10;

#[test_only]
/// The nominated holder must have a nonzero address.
const EInvalidHolder: u64 = 11;

macro public(package) fun invalid_recipient(): u64 { 0 }

macro public(package) fun share_above_max(): u64 { 1 }

macro public(package) fun unchanged(): u64 { 2 }

macro public(package) fun not_live_cap(): u64 { 3 }

macro public(package) fun partner_not_accepted(): u64 { 4 }

macro public(package) fun withdrawal_restricted(): u64 { 5 }

macro public(package) fun no_cap_nomination(): u64 { 6 }

macro public(package) fun not_nominated_cap(): u64 { 7 }

macro public(package) fun not_nominated_holder(): u64 { 8 }

macro public(package) fun deprecated_function(): u64 { 9 }

macro public(package) fun invalid_cap_id(): u64 { 10 }

macro public(package) fun invalid_holder(): u64 { 11 }
