// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

module blast_sui::constants;

// === Package Constants ===

/// The package version this bytecode serves.
macro public(package) fun version(): u64 {
    1
}

/// Stops funSUI minting.
macro public(package) fun fun_mint_pause_bit(): u8 {
    1
}

/// Stops new blastSUI deposit requests.
macro public(package) fun blast_request_pause_bit(): u8 {
    2
}

/// Stops claiming activated blastSUI deposit receipts.
macro public(package) fun blast_claim_pause_bit(): u8 {
    4
}

/// Dedicated stop for the optional instant route.
macro public(package) fun instant_mint_pause_bit(): u8 {
    8
}

/// The direct route combines request and issuance, so both existing stops apply too.
macro public(package) fun instant_mint_pause_mask(): u8 {
    blast_sui::constants::instant_mint_pause_bit!()
        | blast_sui::constants::blast_request_pause_bit!()
        | blast_sui::constants::blast_claim_pause_bit!()
}

/// Every supported deposit pause flag. Exits have no flag: they never pause.
macro public(package) fun valid_pause_bits(): u8 {
    blast_sui::constants::fun_mint_pause_bit!() | blast_sui::constants::instant_mint_pause_mask!()
}

/// Denominator for protocol rates expressed in basis points.
macro public(package) fun basis_points_denominator(): u64 {
    10_000
}

/// blastSUI redemption fee a new vault starts with.
macro public(package) fun default_redeem_fee_bps(): u64 {
    2
}

/// Initial wait for changes to the redemption fee or its delay.
macro public(package) fun initial_redeem_fee_delay_ms(): u64 {
    48 * 60 * 60 * 1_000
}

/// Immutable ceiling for the blastSUI redemption fee.
macro public(package) fun max_redeem_fee_bps(): u64 {
    100
}

/// Initial instant fee in basis points. The route starts paused.
///
/// It is charged on top of the estimated next posting, as the margin for postings that
/// exceed the estimate.
macro public(package) fun default_instant_fee_bps(): u64 { 20 }

/// Hard ceiling for the instant fee.
macro public(package) fun max_instant_fee_bps(): u64 { 100 }

/// Initial limit on the SUI the instant route takes per epoch, in basis points of the blast
/// backing that was there without this epoch's instant deposits. A total per epoch, rather than
/// a limit per deposit, means that splitting a deposit cannot get around it.
macro public(package) fun default_instant_epoch_limit_bps(): u64 { 1_000 }

/// Hard ceiling for the per-epoch limit. New shares then hold at most a fifth of the supply as
/// they are issued. Later exits of other holders in the same epoch can raise that part.
macro public(package) fun max_instant_epoch_limit_bps(): u64 { 2_500 }

/// Initial multiplier on the largest recent reward growth, in basis points: 1.05 times.
macro public(package) fun default_reward_multiplier_bps(): u64 { 10_500 }

/// Hard ceiling for the reward multiplier. Its floor is one, so it never lowers the estimate.
macro public(package) fun max_reward_multiplier_bps(): u64 { 20_000 }

/// Initial epochs of posted rewards behind the instant route's estimate of the next posting.
macro public(package) fun default_reward_lookback_epochs(): u64 { 30 }

/// Shortest reward lookback: one week keeps a few quiet epochs from hiding the rewards.
macro public(package) fun min_reward_lookback_epochs(): u64 { 7 }

/// Longest reward lookback, and how many epochs of recorded postings the vault keeps.
macro public(package) fun max_reward_lookback_epochs(): u64 { 90 }

/// Unrecorded epochs one instant deposit records by itself. This bounds its dynamic reads at one
/// rate per listed pool for each, plus `rate_lookback_epochs` for a pool with no recorded rate.
macro public(package) fun instant_catch_up_epochs(): u64 { 10 }

/// Fixed-point one for reward growth.
macro public(package) fun reward_growth_scale(): u64 { 1_000_000_000_000_000_000 }

/// Every change of the instant terms waits two days. The delay is fixed.
macro public(package) fun instant_terms_delay_ms(): u64 { 172_800_000 }

/// Smallest SUI amount the native validator set accepts as one new stake request.
///
/// It is also the minimum protocol bootstrap deposit: a smaller bootstrap could
/// not be delegated and would leave blast custody idle.
macro public(package) fun native_min_stake_mist(): u64 {
    1_000_000_000
}

/// Most validators, admitted and pending together, the vault can track.
///
/// Refresh runs inside every exit and visits each pool, so this bounds the worst-case gas
/// of an exit. Every fun safety bound is written against this compile-time value, so a change
/// in the live count can never invalidate it.
macro public(package) fun max_validators(): u64 {
    15
}

/// Most pending native receipts one custody position holds at once.
///
/// Same-epoch requests join the newest receipt, refresh drains every arrived
/// receipt at the first current-rate epoch, and delegation is gated by that
/// same current-rate proof, so at most two receipts — one buffer-deferred and
/// one current-epoch — can coexist. Three carries one slot of slack, and
/// delegation skips a full position instead of aborting, so an unexpected
/// third receipt costs deferred yield, never a user abort.
macro public(package) fun max_pending_stakes(): u64 {
    3
}

/// Extra MIST requested from one native FungibleStakedSui redemption.
///
/// Native redemption floors the pool's total SUI value, then floors the
/// principal and reward portions separately, so redeeming `v` pool tokens
/// returns at least `floor(v * sui / tokens) - 3` MIST at the current rate.
/// Requesting ceil pool tokens for `amount + 3` therefore funds `amount`.
/// The constant carries ten times that proven bound: the vault calls the
/// live system package, and headroom keeps exact redemption alive if a
/// system upgrade drifts native rounding by a few MIST. Over-requested
/// residue stays liquid in custody. Retirement writes off an active remainder
/// worth at most this margin. A full redemption can still lose a few
/// MIST to native floors. Blast custody bears its own shortfall and fun
/// custody uses its rounding reserve. An unbounded rate decrease is not a
/// rounding drift and still fails closed.
macro public(package) fun native_redemption_rounding_margin(): u64 {
    30
}

/// Protocol-funded fun exit and rounding reserve, in MIST.
///
/// Native conversion floors pool tokens and a full active-position redemption
/// loses up to the redemption margin, so fun custody can fall a few MIST below
/// the funSUI supply between rewarded epochs. The reserve absorbs those losses
/// so exact 1:1 redemption never needs blast custody. One tenth of a SUI also
/// makes adversarial depletion through repeated native rounding impractical.
macro public(package) fun fun_rounding_reserve_mist(): u64 {
    100_000_000
}

/// Ten SUI of owner-funded rounding capital, separate from priced blast assets.
/// Each conversion still checks the live rate and draws only its shortfall.
macro public(package) fun blast_rounding_reserve_mist(): u64 {
    10_000_000_000
}

/// Buffer at which active fun stake is unwound before another redemption can exhaust backing.
///
/// One redemption touches at most `max_validators` positions and loses at most the native
/// margin on each. Keeping twice that total lets a redemption across every position and the
/// protective unwind of every position each absorb it.
macro public(package) fun fun_exit_low_water_mist(): u64 {
    2 * max_validators!() * native_redemption_rounding_margin!()
}

/// Maximum epochs advanced per backfill when the current rate is unusable, and searched for the
/// rate that a pool's first recorded posting is measured against.
macro public(package) fun rate_lookback_epochs(): u64 { 32 }
