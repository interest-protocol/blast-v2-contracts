// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Package-wide vault constants exposed as zero-cost macros.
module blast_vault::constants;

// === Package Constants ===

/// The package version this bytecode serves.
macro public(package) fun version(): u64 {
    2
}

/// Stops protocol-share changes, new holder rounds, fee collection, auto-LP additions and
/// buyback.
/// Existing rounds can still settle gas, close and pay claims.
macro public(package) fun admin_pause_bit(): u8 {
    1
}

/// Every supported vault pause flag.
macro public(package) fun valid_pause_bits(): u8 {
    blast_vault::constants::admin_pause_bit!()
}

/// Initial witness admission delay: zero, so Blast lists its products and venues at launch while
/// publication keeps the package paused. `blast_vault_package::unpause` refuses until a nonzero
/// delay applies.
macro public(package) fun witness_admission_delay_ms(): u64 {
    0
}

/// Most witnesses one admission list holds, admitted and pending together.
macro public(package) fun max_listed_witnesses(): u64 {
    32
}

/// Minimum time between positive auto-LP additions to the same vault.
macro public(package) fun auto_lp_cooldown_ms(): u64 {
    60 * 60 * 1_000
}

/// Cetus and Bluefin express their swap fees in parts per million.
macro public(package) fun fee_rate_denominator(): u256 {
    1_000_000
}

/// Fixed delay before a vault's fee split or Blast share changes; no call can change it.
macro public(package) fun fee_change_delay_ms(): u64 {
    48 * 60 * 60 * 1_000
}

/// Initial delay before a scheduled holder-reward round may publish, or its next delay period
/// may change: 2 hours, so a cancel administrator can stop a bad round while daily rounds fit.
macro public(package) fun round_delay_ms(): u64 {
    2 * 60 * 60 * 1_000
}

/// Largest holder-reward gas reserve, in basis points of the round's holder Quote.
macro public(package) fun max_gas_reserve_bps(): u64 {
    1_000
}

/// The most leaves one holder-reward round may commit.
macro public(package) fun max_reward_leaves(): u64 {
    65_536
}

/// Shortest claim window a holder-reward round may have, in milliseconds: one day. Anyone closes a
/// round at its deadline, so a shorter one could return rewards before holders can claim them.
macro public(package) fun min_claim_window_duration_ms(): u64 {
    24 * 60 * 60 * 1_000
}

/// Longest claim window a holder-reward round may have, in milliseconds: 365 days.
macro public(package) fun max_claim_window_duration_ms(): u64 {
    365 * 24 * 60 * 60 * 1_000
}

/// Milliseconds since the Unix epoch per checkpoint number a round may name. Move cannot read the
/// chain's checkpoint, so this Clock-derived ceiling stands in for it: tens of times above any real
/// checkpoint, below a millisecond timestamp, and always rising, so no accepted interval is final.
macro public(package) fun min_ms_per_checkpoint(): u64 {
    100
}

/// Byte length of a round's Merkle root and manifest digest.
macro public(package) fun digest_length(): u64 {
    32
}

/// The domain every proven round's leaf hashes under, in its Merkle-sum tree.
macro public(package) fun proven_reward_leaf_domain(): vector<u8> {
    b"blast-holder-rewards-v3"
}

/// The domain of the leaves of rounds published by version 1, whose roots commit no totals.
macro public(package) fun reward_leaf_domain(): vector<u8> {
    b"blast-holder-rewards-v2"
}
