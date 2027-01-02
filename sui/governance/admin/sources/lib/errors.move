// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[allow(unused_const)]
/// Package error registry: numeric macros and matching test-only constants.
module blast_admin::errors;

// === Errors ===

#[test_only]
const EInvalidSuperAdminCap: u64 = 0;

#[test_only]
const EInvalidAdminCap: u64 = 1;

#[test_only]
const EInvalidAdminRecipient: u64 = 2;

#[test_only]
const EAdminRoleCapacityReached: u64 = 3;

#[test_only]
const EAdminRoleAlreadyGranted: u64 = 4;

#[test_only]
const EAdminRoleNotGranted: u64 = 5;

#[test_only]
const EInvalidSuperAdminRecipient: u64 = 6;

#[test_only]
const ENotPendingSuperAdminRecipient: u64 = 7;

#[test_only]
const ESuperAdminCapStillActive: u64 = 8;

#[test_only]
const EVersionMismatch: u64 = 9;

#[test_only]
const EInvalidUpgradeCap: u64 = 10;

#[test_only]
const EInvalidPackageDigest: u64 = 11;

#[test_only]
const EUpgradeCapUnavailable: u64 = 12;

#[test_only]
const ENotReady: u64 = 13;

#[test_only]
const ENoPending: u64 = 14;

#[test_only]
const EInvalidDelay: u64 = 15;

#[test_only]
const EUnchanged: u64 = 16;

#[test_only]
const EProposalPending: u64 = 17;

#[test_only]
const EWrongChange: u64 = 18;

#[test_only]
const EInvalidPauseBits: u64 = 19;

#[test_only]
const EPauseUnchanged: u64 = 20;

#[test_only]
const EPaused: u64 = 21;

#[test_only]
const EWrongUpgradeAction: u64 = 22;

#[test_only]
const EUnguardedUpgradeDelay: u64 = 23;

#[test_only]
const EInvalidPackageWitness: u64 = 24;

#[test_only]
const EWrongUnpauseWitness: u64 = 25;

#[test_only]
const EWrongPackageWitness: u64 = 26;

#[test_only]
const EVersionNotHigher: u64 = 27;

#[test_only]
const EDeprecatedFunction: u64 = 28;

#[test_only]
const ENotPendingRestrictedAdminRecipient: u64 = 29;

#[test_only]
const ENotPendingRestrictedAdminSender: u64 = 30;

#[test_only]
const EAdminCapStillActive: u64 = 31;

#[test_only]
const ERecoveryDisabled: u64 = 32;

#[test_only]
const EInvalidRecoveryAuthority: u64 = 33;

#[test_only]
const EPendingEntryCapacityReached: u64 = 34;

#[test_only]
const EUpgradeNotActivated: u64 = 35;

#[test_only]
const ERestrictedAdminCap: u64 = 36;

#[test_only]
const ENotRestrictedAdminHolder: u64 = 37;

#[test_only]
const ENominationExpired: u64 = 38;

#[test_only]
const EVersionStepTooLarge: u64 = 39;

macro public(package) fun invalid_super_admin_cap(): u64 { 0 }

macro public(package) fun invalid_admin_cap(): u64 { 1 }

macro public(package) fun invalid_admin_recipient(): u64 { 2 }

macro public(package) fun admin_role_capacity_reached(): u64 { 3 }

macro public(package) fun admin_role_already_granted(): u64 { 4 }

macro public(package) fun admin_role_not_granted(): u64 { 5 }

macro public(package) fun invalid_super_admin_recipient(): u64 { 6 }

macro public(package) fun not_pending_super_admin_recipient(): u64 { 7 }

macro public(package) fun super_admin_cap_still_active(): u64 { 8 }

macro public(package) fun version_mismatch(): u64 { 9 }

macro public(package) fun invalid_upgrade_cap(): u64 { 10 }

macro public(package) fun invalid_package_digest(): u64 { 11 }

macro public(package) fun upgrade_cap_unavailable(): u64 { 12 }

macro public(package) fun not_ready(): u64 { 13 }

macro public(package) fun no_pending(): u64 { 14 }

macro public(package) fun invalid_delay(): u64 { 15 }

macro public(package) fun unchanged(): u64 { 16 }

macro public(package) fun proposal_pending(): u64 { 17 }

macro public(package) fun wrong_change(): u64 { 18 }

macro public(package) fun invalid_pause_bits(): u64 { 19 }

macro public(package) fun pause_unchanged(): u64 { 20 }

macro public(package) fun paused(): u64 { 21 }

macro public(package) fun wrong_upgrade_action(): u64 { 22 }

macro public(package) fun unguarded_upgrade_delay(): u64 { 23 }

macro public(package) fun invalid_package_witness(): u64 { 24 }

macro public(package) fun wrong_unpause_witness(): u64 { 25 }

macro public(package) fun wrong_package_witness(): u64 { 26 }

macro public(package) fun version_not_higher(): u64 { 27 }

macro public(package) fun deprecated_function(): u64 { 28 }

macro public(package) fun not_pending_restricted_admin_recipient(): u64 { 29 }

macro public(package) fun not_pending_restricted_admin_sender(): u64 { 30 }

macro public(package) fun admin_cap_still_active(): u64 { 31 }

macro public(package) fun recovery_disabled(): u64 { 32 }

macro public(package) fun invalid_recovery_authority(): u64 { 33 }

macro public(package) fun pending_entry_capacity_reached(): u64 { 34 }

macro public(package) fun upgrade_not_activated(): u64 { 35 }

macro public(package) fun restricted_admin_cap(): u64 { 36 }

macro public(package) fun not_restricted_admin_holder(): u64 { 37 }

macro public(package) fun nomination_expired(): u64 { 38 }

macro public(package) fun version_step_too_large(): u64 { 39 }
