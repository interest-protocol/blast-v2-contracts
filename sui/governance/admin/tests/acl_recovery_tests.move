// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// A separate signer can propose a new root only while the current root opts in.
module blast_admin::acl_recovery_tests;

// === Constants ===

const ROOT: address = @0xA;
const RECOVERY: address = @0xB;
const NOMINEE: address = @0xC;
const OTHER: address = @0xD;
const HOLDER: address = @0xE;
const START_AT_MS: u64 = 123;
const DELAY_MS: u64 = 30 * 24 * 60 * 60 * 1_000;
const READY_AT_MS: u64 = START_AT_MS + DELAY_MS;
const WINDOW_MS: u64 = 7 * 24 * 60 * 60 * 1_000;

// === Test-Only Types ===

public struct Fixture {
    scenario: Scenario,
    acl: ACL,
    root: SuperAdminCap,
    clock: Clock,
}

// === Tests ===

#[test]
fun recovery_is_absent_until_the_root_opts_in() {
    let mut f = start();
    assert_eq!(f.acl.recovery_authority_for_testing(), option::none());
    assert!(f.acl.pending_recovery_for_testing().is_none());
    f.enroll(RECOVERY);
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    assert!(f.acl.pending_recovery_for_testing().is_none());
    let created = events::collect_one<ActionCreated<SuperAdminRecovery, address>>(0);
    let (parent, key, delay) = created.action_created_fields();
    assert_eq!(parent, object::id(&f.acl));
    let (root_id, authority) = key.recovery_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(authority, RECOVERY);
    assert_eq!(delay, DELAY_MS);
    f.set(option::none());
    assert_eq!(f.acl.recovery_authority_for_testing(), option::none());
    f.end();
}

#[test]
fun nominee_accepts_at_deadline_without_root_and_clears_both_paths() {
    let mut f = enrolled();
    f.nominate_other();
    f.confirm_ordinary(OTHER);
    f.propose(RECOVERY, NOMINEE);
    let scheduled = events::collect_one<ActionScheduled<SuperAdminRecovery, address>>(0);
    let (parent, key, change, delay, ready) = scheduled.action_scheduled_fields();
    assert_eq!(parent, object::id(&f.acl));
    let (root_id, authority) = key.recovery_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(authority, RECOVERY);
    assert_eq!(change.action(), option::some(NOMINEE));
    assert_eq!(delay, DELAY_MS);
    assert_eq!(ready, READY_AT_MS);
    let pending = f.acl.pending_recovery_for_testing().destroy_some();
    assert_eq!(pending.ready_at_ms(), ready);
    assert_eq!(pending.value().action(), change.action());
    assert_eq!(f.acl.super_admin_cap_id(), object::id(&f.root));

    f.accept(NOMINEE, READY_AT_MS);
    assert!(f.acl.super_admin_transfer().pending().is_none());
    assert!(f.acl.pending_recovery_for_testing().is_none());
    assert!(f.acl.recovery_authority_for_testing().is_none());
    let applied = events::collect_one<ActionApplied<SuperAdminRecovery, address>>(0);
    let (applied_parent, applied_key, applied_change, applied_delay) = applied.action_applied_fields();
    assert_eq!(applied_parent, parent);
    assert_eq!(applied_key, key);
    assert_eq!(applied_change, change);
    assert_eq!(applied_delay, delay);
    let removed = events::collect_one<ActionDestroyed<SuperAdminRecovery, address>>(0);
    let (removed_parent, removed_key) = removed.action_destroyed_fields();
    assert_eq!(removed_parent, parent);
    assert_eq!(removed_key, key);
    let event = events::collect_one<SuperAdminTransferred>(0);
    let (old_id, new_id, recipient) = event.super_admin_transferred_fields();
    assert_eq!(old_id, object::id(&f.root));
    assert_eq!(recipient, NOMINEE);
    assert_eq!(new_id, f.acl.super_admin_cap_id());
    assert!(new_id != old_id);
    let root = f.take_root(NOMINEE);
    assert_eq!(object::id(&root), new_id);
    f.enroll_new_root(&root, OTHER);
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(OTHER));
    destroy(root);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun ordinary_nominee_cannot_accept_after_recovery() {
    let mut f = pending();
    f.nominate_other();
    f.confirm_ordinary(OTHER);
    f.accept(NOMINEE, READY_AT_MS);
    f.accept_ordinary(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminCap, location = blast_admin::blast_acl)]
fun recovered_root_cannot_be_replaced_by_the_old_cap() {
    let mut f = pending();
    f.accept(NOMINEE, READY_AT_MS);
    f.nominate_other();
    f.end();
}

#[test]
fun restricted_handover_keeps_the_same_cap_across_recovery() {
    let mut f = pending();
    let id = f.start_restricted_handover();
    f.accept(NOMINEE, READY_AT_MS);
    let cap = f.claim_restricted(id, OTHER);
    assert_eq!(object::id(&cap), id);
    f.acl.destroy_restricted_admin_cap(cap);
    f.end();
}

#[test]
fun normal_rotation_retires_authority_and_pending_recovery() {
    let mut f = pending();
    f.rotate();
    assert!(f.acl.recovery_authority_for_testing().is_none());
    assert!(f.acl.pending_recovery_for_testing().is_none());
    f.end();
}

#[test]
fun nominating_a_new_root_keeps_recovery_live_until_acceptance() {
    let mut f = pending();
    f.nominate_other();
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    assert!(f.acl.pending_recovery_for_testing().is_some());
    f.withdraw(RECOVERY);
    assert_eq!(f.acl.nominee_for_testing<SuperAdminTransfer>(), option::some(OTHER));
    assert!(f.acl.pending_recovery_for_testing().is_none());
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun recovery_nominee_cannot_withdraw_the_signers_proposal() {
    let mut f = pending();
    f.withdraw(NOMINEE);
    f.end();
}

#[test]
fun both_parties_can_cancel_even_after_the_deadline() {
    let mut f = pending();
    f.clock.set_for_testing(READY_AT_MS + 1);
    f.veto();
    let event = events::collect_one<ActionCancelled<SuperAdminRecovery, address>>(0);
    let (parent, key, change, delay, ready) = event.action_cancelled_fields();
    assert_eq!(parent, object::id(&f.acl));
    let (root_id, authority) = key.recovery_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(authority, RECOVERY);
    assert_eq!(change.action(), option::some(NOMINEE));
    assert_eq!(delay, DELAY_MS);
    assert_eq!(ready, READY_AT_MS);
    assert!(f.acl.pending_recovery_for_testing().is_none());
    f.propose(RECOVERY, OTHER);
    f.clock.set_for_testing(READY_AT_MS + DELAY_MS + 1);
    f.withdraw(RECOVERY);
    assert!(f.acl.pending_recovery_for_testing().is_none());
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERecoveryDisabled, location = blast_admin::blast_acl)]
fun disabled_recovery_cannot_start() {
    let mut f = start();
    f.propose(RECOVERY, NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERecoveryDisabled, location = blast_admin::blast_acl)]
fun disabled_recovery_cannot_accept() {
    let mut f = start();
    f.accept(NOMINEE, READY_AT_MS);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun zero_authority_is_rejected() {
    let mut f = start();
    f.set(option::some(@0x0));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun root_cannot_enroll_itself() {
    let mut f = start();
    f.set(option::some(ROOT));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EUnchanged, location = blast_admin::blast_acl)]
fun setting_same_authority_cannot_reset_pending() {
    let mut f = pending();
    f.set(option::some(RECOVERY));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun outsider_cannot_propose_even_with_bad_recipient() {
    let mut f = enrolled();
    f.propose(OTHER, @0x0);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminRecipient, location = blast_admin::blast_acl)]
fun recovery_cannot_nominate_itself() {
    let mut f = enrolled();
    f.propose(RECOVERY, RECOVERY);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminRecipient, location = blast_admin::blast_acl)]
fun zero_nominee_is_rejected() {
    let mut f = enrolled();
    f.propose(RECOVERY, @0x0);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun wrong_nominee_is_rejected_before_time_check() {
    let mut f = pending();
    f.accept(OTHER, READY_AT_MS - 1);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotReady, location = blast_admin::delayed)]
fun one_millisecond_early_is_rejected() {
    let mut f = pending();
    f.accept(NOMINEE, READY_AT_MS - 1);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun outsider_cannot_withdraw() {
    let mut f = pending();
    f.withdraw(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENoPending, location = blast_admin::delayed_action)]
fun no_proposal_cannot_be_cancelled() {
    let mut f = enrolled();
    f.veto();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun previous_authority_cannot_start_again() {
    let mut f = enrolled();
    f.enroll(OTHER);
    f.propose(RECOVERY, NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EProposalPending, location = blast_admin::blast_acl)]
/// After a root loss nobody could withdraw OTHER, so its late acceptance must not stop the recovery.
fun a_late_acceptance_cannot_stop_a_confirmed_recovery() {
    let mut f = enrolled();
    f.set(option::some(OTHER));
    f.propose(RECOVERY, NOMINEE);
    f.accept_authority(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EProposalPending, location = blast_admin::blast_acl)]
fun a_late_acceptance_cannot_stop_an_unconfirmed_recovery() {
    let mut f = enrolled();
    f.set(option::some(OTHER));
    f.nominate_successor(RECOVERY, NOMINEE);
    f.accept_authority(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EProposalPending, location = blast_admin::blast_acl)]
fun an_unconfirmed_recovery_blocks_a_new_signer_until_its_last_millisecond() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.clock.set_for_testing(START_AT_MS + WINDOW_MS - 1);
    f.set(option::some(OTHER));
    f.accept_authority(OTHER);
    f.end();
}

#[test]
/// With the root and the enrolled signer both lost, nobody else could clear the expired successor.
fun an_expired_recovery_nomination_does_not_block_a_new_signer() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.clock.set_for_testing(START_AT_MS + 1);
    f.set(option::some(OTHER));
    f.clock.set_for_testing(START_AT_MS + WINDOW_MS);
    f.accept_authority(OTHER);
    f.assert_successor_removed(NOMINEE);
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(OTHER));
    assert!(f.acl.nominee_for_testing<SuperAdminRecovery>().is_none());
    f.end();
}

#[test]
fun successor_nominations_are_recorded_when_made_replaced_confirmed_and_withdrawn() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, OTHER);
    let nominated = events::collect_one<SignerNominated<SuperAdminRecovery>>(0);
    let (root_id, nominee, expires_at_ms) = nominated.signer_nominated_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(nominee, OTHER);
    assert_eq!(expires_at_ms, START_AT_MS + WINDOW_MS);

    f.nominate_successor(RECOVERY, NOMINEE);
    f.assert_successor_removed(OTHER);
    let nominated = events::collect_one<SignerNominated<SuperAdminRecovery>>(0);
    let (_, nominee, _) = nominated.signer_nominated_fields();
    assert_eq!(nominee, NOMINEE);
    f.confirm(NOMINEE);
    f.assert_successor_removed(NOMINEE);

    f.nominate_successor(RECOVERY, OTHER);
    f.withdraw(RECOVERY);
    f.assert_successor_removed(OTHER);
    f.end();
}

#[test]
fun the_live_root_can_cancel_a_recovery_and_then_replace_its_signer() {
    let mut f = pending();
    f.set(option::some(OTHER));
    f.veto();
    f.accept_authority(OTHER);
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(OTHER));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENominationExpired, location = blast_admin::blast_acl)]
fun a_signer_nomination_lapses_at_the_end_of_its_window() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    f.clock.set_for_testing(START_AT_MS + WINDOW_MS);
    f.accept_authority(RECOVERY);
    f.end();
}

#[test]
fun a_signer_can_accept_in_the_last_millisecond_of_its_window() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    f.clock.set_for_testing(START_AT_MS + WINDOW_MS - 1);
    f.accept_authority(RECOVERY);
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    f.end();
}

#[test]
fun naming_the_enrolled_signer_withdraws_only_the_nomination() {
    let mut f = pending();
    f.set(option::some(OTHER));
    f.set(option::some(RECOVERY));
    let removed = events::collect_one<SignerNominationRemoved<RecoveryAuthority>>(0);
    let (root_id, nominee) = removed.signer_nomination_removed_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(nominee, OTHER);
    assert!(f.acl.nominee_for_testing<RecoveryAuthority>().is_none());
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    assert!(f.acl.pending_recovery_for_testing().is_some());
    f.accept(NOMINEE, READY_AT_MS);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun a_withdrawn_signer_cannot_accept() {
    let mut f = enrolled();
    f.set(option::some(OTHER));
    f.set(option::some(RECOVERY));
    f.accept_authority(OTHER);
    f.end();
}

#[test]
fun signer_nominations_are_recorded_when_made_replaced_and_dropped() {
    let mut f = start();
    f.set(option::some(OTHER));
    let nominated = events::collect_one<SignerNominated<RecoveryAuthority>>(0);
    let (root_id, nominee, expires_at_ms) = nominated.signer_nominated_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(nominee, OTHER);
    assert_eq!(expires_at_ms, START_AT_MS + WINDOW_MS);

    f.set(option::some(RECOVERY));
    let removed = events::collect_one<SignerNominationRemoved<RecoveryAuthority>>(0);
    let (_, replaced) = removed.signer_nomination_removed_fields();
    assert_eq!(replaced, OTHER);
    let nominated = events::collect_one<SignerNominated<RecoveryAuthority>>(0);
    let (_, nominee, _) = nominated.signer_nominated_fields();
    assert_eq!(nominee, RECOVERY);

    f.set(option::none());
    let removed = events::collect_one<SignerNominationRemoved<RecoveryAuthority>>(0);
    let (_, dropped) = removed.signer_nomination_removed_fields();
    assert_eq!(dropped, RECOVERY);
    f.end();
}

#[test]
/// The wait runs from the successor's own transaction, so an address nobody controls costs none.
fun the_recovery_delay_starts_when_the_successor_confirms() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, OTHER);
    assert!(f.acl.pending_recovery_for_testing().is_none());
    f.nominate_successor(RECOVERY, NOMINEE);
    f.clock.set_for_testing(START_AT_MS + 5);
    f.confirm(NOMINEE);
    let pending = f.acl.pending_recovery_for_testing().destroy_some();
    assert_eq!(pending.ready_at_ms(), READY_AT_MS + 5);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_recovery_cannot_be_accepted_before_it_is_confirmed() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.accept(NOMINEE, READY_AT_MS);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun an_outsider_cannot_confirm_a_recovery() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.confirm(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENominationExpired, location = blast_admin::blast_acl)]
fun a_recovery_nomination_lapses_at_the_end_of_its_window() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.clock.set_for_testing(START_AT_MS + WINDOW_MS);
    f.confirm(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun the_root_can_veto_a_recovery_before_it_is_confirmed() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.veto();
    f.confirm(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun the_signer_can_withdraw_a_recovery_before_it_is_confirmed() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    f.withdraw(RECOVERY);
    f.confirm(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun a_legacy_rotation_voids_an_unconfirmed_recovery() {
    let mut f = enrolled();
    f.nominate_successor(RECOVERY, NOMINEE);
    destroy(f.legacy_rotation());
    f.confirm(NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun an_accepted_recovery_drops_an_unconfirmed_root_transfer() {
    let mut f = pending();
    f.nominate_other();
    f.accept(NOMINEE, READY_AT_MS);
    assert!(f.acl.nominee_for_testing<SuperAdminTransfer>().is_none());
    f.confirm_ordinary(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun disabling_and_reenrolling_does_not_restore_the_nomination() {
    let mut f = pending();
    f.set(option::none());
    f.enroll(RECOVERY);
    f.accept(NOMINEE, READY_AT_MS);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotReady, location = blast_admin::delayed)]
fun replacement_restarts_the_full_delay() {
    let mut f = pending();
    f.clock.set_for_testing(START_AT_MS + 1);
    f.propose(RECOVERY, OTHER);
    f.accept(OTHER, READY_AT_MS);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ENotPendingSuperAdminRecipient, location = blast_admin::blast_acl)]
fun old_nominee_cannot_claim_a_replaced_recovery() {
    let mut f = pending();
    f.propose(RECOVERY, OTHER);
    f.accept(NOMINEE, READY_AT_MS);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminCap, location = blast_admin::blast_acl)]
fun retired_root_cannot_configure_recovery() {
    let mut f = pending();
    f.rotate();
    f.set(option::some(@0x0));
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidSuperAdminCap, location = blast_admin::blast_acl)]
fun retired_root_cannot_veto_recovery() {
    let mut f = pending();
    f.rotate();
    f.veto();
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERecoveryDisabled, location = blast_admin::blast_acl)]
fun accepted_recovery_cannot_be_replayed() {
    let mut f = pending();
    f.accept(NOMINEE, READY_AT_MS);
    f.accept(NOMINEE, READY_AT_MS + 1);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERecoveryDisabled, location = blast_admin::blast_acl)]
fun ordinary_handover_invalidates_recovery() {
    let mut f = pending();
    f.rotate();
    f.accept(NOMINEE, READY_AT_MS);
    f.end();
}

#[test]
fun legacy_rotation_hides_stale_state_and_the_successor_can_reenroll() {
    let mut f = pending();
    let root = f.legacy_rotation();
    assert!(f.acl.recovery_authority_for_testing().is_none());
    assert!(f.acl.pending_recovery_for_testing().is_none());
    f.enroll_new_root(&root, RECOVERY);
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    assert!(f.acl.pending_recovery_for_testing().is_none());
    destroy(root);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERecoveryDisabled, location = blast_admin::blast_acl)]
fun legacy_rotation_blocks_even_a_ready_nomination() {
    let mut f = pending();
    f.clock.set_for_testing(READY_AT_MS);
    destroy(f.legacy_rotation());
    f.accept(NOMINEE, READY_AT_MS + 1);
    f.end();
}

#[test]
fun recovery_after_the_deadline_works_without_an_ordinary_nomination() {
    let mut f = pending();
    f.accept(NOMINEE, READY_AT_MS + 1);
    assert!(f.acl.super_admin_cap_id() != object::id(&f.root));
    assert!(f.acl.recovery_authority_for_testing().is_none());
    f.end();
}

#[test]
fun a_nominated_signer_has_no_authority_and_leaves_the_enrolled_one_live() {
    let mut f = pending();
    f.set(option::some(OTHER));
    assert_eq!(f.acl.recovery_authority_for_testing(), option::some(RECOVERY));
    assert!(f.acl.pending_recovery_for_testing().is_some());
    f.accept(NOMINEE, READY_AT_MS);
    assert!(!f.acl.has_recovery_fields_for_testing());
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::ERecoveryDisabled, location = blast_admin::blast_acl)]
fun a_signer_that_never_accepted_cannot_propose() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    f.propose(RECOVERY, NOMINEE);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun an_outsider_cannot_accept_the_nomination() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    f.accept_authority(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun nobody_can_accept_without_a_nomination() {
    let mut f = start();
    f.accept_authority(RECOVERY);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun a_replaced_nominee_cannot_accept() {
    let mut f = start();
    f.set(option::some(OTHER));
    f.set(option::some(RECOVERY));
    f.accept_authority(OTHER);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun disabling_drops_the_nomination() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    f.set(option::none());
    assert!(!f.acl.has_recovery_fields_for_testing());
    f.accept_authority(RECOVERY);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun a_root_rotation_drops_the_nomination() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    f.rotate();
    assert!(!f.acl.has_recovery_fields_for_testing());
    f.accept_authority(RECOVERY);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EInvalidRecoveryAuthority, location = blast_admin::blast_acl)]
fun a_legacy_rotation_voids_the_nomination() {
    let mut f = start();
    f.set(option::some(RECOVERY));
    destroy(f.legacy_rotation());
    f.accept_authority(RECOVERY);
    f.end();
}

#[test]
fun the_new_root_can_clear_what_a_legacy_rotation_left() {
    let mut f = pending();
    let root = f.legacy_rotation();
    f.disable_as(&root);
    let cancelled = events::collect_one<ActionCancelled<SuperAdminRecovery, address>>(0);
    let (_, key, change, _, _) = cancelled.action_cancelled_fields();
    let (root_id, _) = key.recovery_fields();
    assert_eq!(root_id, object::id(&f.root));
    assert_eq!(change.action(), option::some(NOMINEE));
    assert!(!f.acl.has_recovery_fields_for_testing());
    destroy(root);
    f.end();
}

#[test]
#[expected_failure(abort_code = errors::EUnchanged, location = blast_admin::blast_acl)]
fun disabling_absent_recovery_is_rejected() {
    let mut f = start();
    f.set(option::none());
    f.end();
}

// === Test Helpers ===

fun start(): Fixture {
    let mut scenario = test_scenario::begin(ROOT);
    let (root, acl) = blast_acl::new_for_testing(scenario.ctx());
    let mut clock = clock::create_for_testing(scenario.ctx());
    clock.set_for_testing(START_AT_MS);
    Fixture { scenario, acl, root, clock }
}

fun end(self: Fixture) {
    let Fixture { scenario, root, acl, clock } = self;
    clock.destroy_for_testing();
    destroy(root);
    destroy(acl);
    scenario.end();
}

fun enrolled(): Fixture {
    let mut f = start();
    f.enroll(RECOVERY);
    f
}

fun pending(): Fixture {
    let mut f = enrolled();
    f.propose(RECOVERY, NOMINEE);
    f
}

fun set(self: &mut Fixture, authority: Option<address>) {
    self.scenario.next_tx(ROOT);
    self.acl.set_recovery_authority(&self.root, authority, &self.clock, self.scenario.ctx());
}

fun disable_as(self: &mut Fixture, root: &SuperAdminCap) {
    self.acl.set_recovery_authority(root, option::none(), &self.clock, self.scenario.ctx());
}

fun accept_authority(self: &mut Fixture, signer: address) {
    self.scenario.next_tx(signer);
    self.acl.accept_recovery_authority(&self.clock, self.scenario.ctx());
}

/// The root nominates `signer`, which accepts in its own transaction.
fun enroll(self: &mut Fixture, signer: address) {
    self.set(option::some(signer));
    self.accept_authority(signer);
}

fun take_root(self: &mut Fixture, recipient: address): SuperAdminCap {
    self.scenario.next_tx(recipient);
    self.scenario.take_from_sender<SuperAdminCap>()
}

fun legacy_rotation(self: &mut Fixture): SuperAdminCap {
    self.scenario.next_tx(NOMINEE);
    self.acl.legacy_rotation_for_testing(self.scenario.ctx())
}

fun enroll_new_root(self: &mut Fixture, root: &SuperAdminCap, authority: address) {
    self.acl.set_recovery_authority(root, option::some(authority), &self.clock, self.scenario.ctx());
    self.accept_authority(authority);
}

fun withdraw(self: &mut Fixture, sender: address) {
    self.scenario.next_tx(sender);
    self.acl.withdraw_super_admin_recovery(self.scenario.ctx());
}

/// The signer nominates `nominee`, which confirms in its own transaction.
fun propose(self: &mut Fixture, sender: address, nominee: address) {
    self.nominate_successor(sender, nominee);
    self.confirm(nominee);
}

fun nominate_successor(self: &mut Fixture, sender: address, nominee: address) {
    self.scenario.next_tx(sender);
    self.acl.begin_super_admin_recovery(nominee, &self.clock, self.scenario.ctx());
}

/// Exactly one successor nomination ended in this transaction, and it named `nominee`.
fun assert_successor_removed(self: &Fixture, nominee: address) {
    let removed = events::collect_one<SignerNominationRemoved<SuperAdminRecovery>>(0);
    let (root_id, removed_nominee) = removed.signer_nomination_removed_fields();
    assert_eq!(root_id, object::id(&self.root));
    assert_eq!(removed_nominee, nominee);
}

fun confirm(self: &mut Fixture, nominee: address) {
    self.scenario.next_tx(nominee);
    self.acl.confirm_super_admin_recovery(&self.clock, self.scenario.ctx());
}

fun accept(self: &mut Fixture, sender: address, at_ms: u64) {
    self.clock.set_for_testing(at_ms);
    self.scenario.next_tx(sender);
    self.acl.accept_super_admin_recovery(&self.clock, self.scenario.ctx());
}

fun veto(self: &mut Fixture) {
    self.scenario.next_tx(ROOT);
    self.acl.cancel_super_admin_recovery(&self.root);
}

fun nominate_other(self: &mut Fixture) {
    self.scenario.next_tx(ROOT);
    self.acl.begin_super_admin_transfer(&self.root, OTHER, &self.clock, self.scenario.ctx());
}

fun rotate(self: &mut Fixture) {
    self.nominate_other();
    self.confirm_ordinary(OTHER);
    self.clock.set_for_testing(START_AT_MS + blast_acl::super_admin_transfer_delay_ms());
    self.accept_ordinary(OTHER);
}

fun confirm_ordinary(self: &mut Fixture, recipient: address) {
    self.scenario.next_tx(recipient);
    self.acl.confirm_super_admin_transfer(&self.clock, self.scenario.ctx());
}

fun accept_ordinary(self: &mut Fixture, recipient: address) {
    self.scenario.next_tx(recipient);
    self.acl.accept_super_admin_transfer(&self.clock, self.scenario.ctx());
}

fun start_restricted_handover(self: &mut Fixture): ID {
    self.scenario.next_tx(ROOT);
    self.acl.grant_restricted_admin(&self.root, HOLDER, self.scenario.ctx());
    let (id, _) = events::collect_one<AdminGranted>(0).admin_granted_fields();
    let cap = self.claim_restricted(id, HOLDER);
    self.acl.begin_restricted_admin_transfer(cap, OTHER, self.scenario.ctx());
    id
}

fun claim_restricted(self: &mut Fixture, id: ID, recipient: address): RestrictedAdminCap {
    self.scenario.next_tx(recipient);
    let ticket = test_scenario::receiving_ticket_by_id<RestrictedAdminCap>(id);
    self.acl.accept_restricted_admin_transfer(ticket, self.scenario.ctx());
    self.scenario.next_tx(recipient);
    self.scenario.take_from_sender<RestrictedAdminCap>()
}

// === Imports ===

use blast_admin::{
    blast_acl::{
        Self, ACL, RecoveryAuthority, RestrictedAdminCap, SuperAdminCap, SuperAdminRecovery,
        SuperAdminTransfer,
    },
    blast_admin_events::{
        Self as events, AdminGranted, SignerNominated, SignerNominationRemoved, SuperAdminTransferred,
    },
    delayed_action::{ActionApplied, ActionCancelled, ActionCreated, ActionDestroyed, ActionScheduled},
    errors,
};

use std::unit_test::{assert_eq, destroy};

use sui::{clock::{Self, Clock}, test_scenario::{Self, Scenario}};
