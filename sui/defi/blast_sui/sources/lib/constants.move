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

/// Shortest wait that can be set for redemption-fee changes and validator admissions. The fee
/// starts with it. The validator list starts at zero for setup and cannot return there.
macro public(package) fun min_delay_ms(): u64 {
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

/// Most MIST that one conversion of a receipt into pool tokens may lose.
///
/// A conversion loses less than the value of one pool token, normally one or two MIST. Rewards or
/// rounding can push that value so high that a receipt of a few SUI yields one token or none, and
/// the framework aborts on none. Above this value a pool gets no new stake, and its receipts are
/// realized as SUI after a full epoch instead of converted.
macro public(package) fun max_conversion_loss_mist(): u64 {
    1_000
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
/// worth at most this margin. A redemption can also lose a few MIST to native
/// floors. A blastSUI redeemer bears the loss of that exit,
/// blast custody bears that of a retirement, and fun custody uses its
/// rounding reserve. An unbounded rate decrease is not a rounding drift and
/// still fails closed.
macro public(package) fun native_redemption_rounding_margin(): u64 {
    30
}

/// Active stake, in MIST, that a protective unwind and the first visit of an exit leave in a
/// position.
///
/// The framework aborts a full redemption when the pool holds a few MIST less than its last
/// rewards claim. Stake left behind keeps its share of the rewards unclaimed. One thousandth of a
/// SUI covers a 30 MIST shortage once rewards are 0.003% of the stake's value, less than one epoch
/// normally adds. Below that it covers less, but always at least one MIST. Remainders in every pool
/// together stay below the fun rounding reserve, so with a full reserve and no departed pool even an
/// exit of the whole funSUI supply leaves them in place.
macro public(package) fun min_active_stake_mist(): u64 {
    1_000_000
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
/// One redemption visits at most `max_validators` positions twice and loses at most the native
/// margin on each visit. Keeping three times that total lets a redemption across every position
/// and the protective unwind of every position each absorb it.
macro public(package) fun fun_exit_low_water_mist(): u64 {
    3 * max_validators!() * native_redemption_rounding_margin!()
}

/// Maximum epochs advanced per backfill when the current rate is unusable, and searched for the
/// rate that a pool's first recorded posting is measured against.
macro public(package) fun rate_lookback_epochs(): u64 { 32 }

/// The funSUI logo: a dark bolt on a pink disc, as an SVG stored on chain.
macro public(package) fun fun_sui_icon(): vector<u8> {
    b"data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxMDAwIDEwMDAiPjxjaXJjbGUgY3g9IjUwMCIgY3k9IjUwMCIgcj0iNTAwIiBmaWxsPSIjZmY0Yzk4Ii8+PHBhdGggZmlsbD0iIzBkMTAxOSIgZD0iTTcyOCA1NUE1MDAgNTAwIDAgMCAxIDgxMSAxMDhMNjU1IDQxOFE2NTIgNDI1IDY1OSA0MjdMODQ1IDQ4MUM4ODEgNDkxIDg4OCA1MzcgODU4IDU1OUwzMjYgOTY5QTUwMCA1MDAgMCAwIDEgMjI2IDkxOEwzNzAgNjQ1UTM3NCA2MzQgMzY0IDYzMEwxODAgNTc3QzE0OSA1NjggMTQzIDUyOSAxNjcgNTA4WiIvPjwvc3ZnPg=="
}

/// The blastSUI logo: a dark Sui drop on a pink disc, as an SVG stored on chain.
macro public(package) fun blast_sui_icon(): vector<u8> {
    b"data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxMDAwIDEwMDAiPjxjaXJjbGUgY3g9IjUwMCIgY3k9IjUwMCIgcj0iNTAwIiBmaWxsPSIjZmY0Yzk4Ii8+PHBhdGggZmlsbD0iIzBkMTAxOSIgZmlsbC1ydWxlPSJldmVub2RkIiBkPSJNNjQ4IDQxN0M2NzQgNDQ5IDY5MCA0OTAgNjkwIDUzNEM2OTAgNTc5IDY3NCA2MjEgNjQ3IDY1NEw2NDUgNjU2TDY0NCA2NTNDNjQ0IDY1MCA2NDMgNjQ3IDY0MyA2NDRDNjI5IDU4NiA1ODYgNTM2IDUxNSA0OTVDNDY3IDQ2OCA0NDAgNDM1IDQzMiAzOThDNDI4IDM3NCA0MzEgMzUwIDQzOCAzMjlDNDQ1IDMwOCA0NTUgMjkxIDQ2MyAyODBMNDkxIDI0N0M0OTUgMjQxIDUwNSAyNDEgNTA5IDI0N0w2NDggNDE3Wk02OTIgMzgzTDUwNyAxNTZDNTAzIDE1MiA0OTcgMTUyIDQ5MyAxNTZMMzA4IDM4M0wzMDcgMzg0QzI3MyA0MjYgMjUzIDQ4MCAyNTMgNTM4QzI1MyA2NzQgMzYzIDc4NSA1MDAgNzg1QzYzNyA3ODUgNzQ3IDY3NCA3NDcgNTM4Qzc0NyA0ODAgNzI3IDQyNiA2OTMgMzg0Wk0zNTIgNDE2TDM2OSAzOTZMMzY5IDM5OUMzNzAgNDAyIDM3MCA0MDUgMzcxIDQwOEMzODEgNDY1IDQyMCA1MTEgNDg0IDU0OEM1MzkgNTc5IDU3MiA2MTYgNTgxIDY1NkM1ODUgNjcyIDU4NiA2ODkgNTg0IDcwM0w1ODQgNzA0TDU4MyA3MDRDNTU4IDcxNyA1MzAgNzI0IDUwMCA3MjRDMzk1IDcyNCAzMTAgNjM5IDMxMCA1MzRDMzEwIDQ4OSAzMjYgNDQ4IDM1MiA0MTZaIi8+PC9zdmc+"
}
