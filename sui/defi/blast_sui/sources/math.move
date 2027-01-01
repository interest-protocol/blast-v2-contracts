// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `blast_sui::errors` centralizes package abort codes through zero-cost macros. This narrow
// suppression preserves caller-local abort locations and stable package error codes.
#[allow(lint(abort_without_constant))]
/// Integer accounting for blastSUI shares, the redemption fee, and native pool-token rates.
///
/// All inputs are atomic MIST, atomic share units, or native pool tokens held
/// in `u64`. Products use the framework `u128` intermediates of `mul_div` and
/// `mul_div_ceil`; every result is a real MIST, share, or pool-token amount,
/// with checked narrowing. Both ledgers budget native conversion floors
/// before activation. Share quotes use observed assets because native
/// redemption and changes in pool value can still affect backing.
module blast_sui::math;

// === Package Functions ===

/// Returns blastSUI shares for a SUI deposit into blast custody, rounding down.
///
/// The bootstrap mints one share per MIST directly in `vault::create` and
/// locks that supply forever, so this quote always prices against positive
/// existing supply and assets. It preserves the current assets-per-share, so
/// the result never exceeds `deposit` while assets are at least the supply.
/// Remainders stay with existing holders. A zero supply cannot mint: it yields
/// zero shares and aborts.
public(package) fun blast_shares_out_down(
    deposit: u64,
    blast_assets: u64,
    blast_supply: u64,
): u64 {
    assert!(deposit > 0, blast_sui::errors::zero_amount!());
    assert!(blast_assets > 0, blast_sui::errors::blast_assets_depleted!());

    let shares = deposit.mul_div(blast_supply, blast_assets);
    assert!(shares > 0, blast_sui::errors::zero_blast_shares!());

    shares
}

/// Returns the instant fee, the posting charge, both in MIST, and the new atomic shares.
///
/// `posting` is the credit that earlier stake is expected to post at the next epoch change. The
/// deposit shares in it without having earned any. With `net` left after the fee, the charge
///
/// ```text
/// ceil(net × posting / (assets + net + posting))
/// ```
///
/// prices the new shares as if that credit were already in `assets`, so earlier shares keep what
/// waiting would have given them. The fee comes on top: it absorbs a posting that beats the
/// estimate by up to about `assets × fee_bps / 10,000`.
///
/// A posting that leaves no room for the sum is refused, because no such deposit can be priced.
/// The vault checks the one-SUI minimum and limits the fee to 100 bps. The net is priced against old
/// assets plus both charges, so the new shares receive none of their own payment.
public(package) fun instant_mint_quote(
    amount: u64,
    assets: u64,
    supply: u64,
    fee_bps: u64,
    posting: u64,
): (u64, u64, u64) {
    assert!(assets > 0, blast_sui::errors::blast_assets_depleted!());
    let fee = amount.mul_div_ceil(fee_bps, constants::basis_points_denominator!());
    let net = amount - fee;
    let backing = assets + net;
    assert!(
        posting <= std::u64::max_value!() - backing,
        blast_sui::errors::posting_estimate_too_large!(),
    );
    let charge = net.mul_div_ceil(posting, backing + posting);
    let shares = blast_shares_out_down(net - charge, assets + fee + charge, supply);

    (fee, charge, shares)
}

/// Returns how much a pool's rate grew between two usable entries, as a fraction of
/// `reward_growth_scale`, rounding up. A rate that did not grow returns zero. Growth past the
/// largest `u64`, about 18.4 times the earlier rate, returns that maximum. An abort here would
/// block the retirement of the pool that posted it, so the instant route refuses it instead.
public(package) fun reward_growth_up(
    earlier_sui: u64,
    earlier_pool_tokens: u64,
    later_sui: u64,
    later_pool_tokens: u64,
): u64 {
    let scale = constants::reward_growth_scale!();
    let grown = (scale as u256) * (later_sui as u256) * (earlier_pool_tokens as u256);
    let base = (later_pool_tokens as u256) * (earlier_sui as u256);

    grown.div_ceil(base).saturating_sub(scale as u256).min(std::u64::max_value!() as u256) as u64
}

/// Returns the credit that `stake_sui` earns at `growth` times the multiplier, rounding up. A
/// credit past the largest `u64` returns that maximum, which `instant_mint_quote` refuses.
public(package) fun expected_posting_up(stake_sui: u64, growth: u64, multiplier_bps: u64): u64 {
    let credit = (stake_sui as u256) * (growth as u256) * (multiplier_bps as u256);
    let base =
        (constants::reward_growth_scale!() as u256)
            * (constants::basis_points_denominator!() as u256);

    credit.div_ceil(base).min(std::u64::max_value!() as u256) as u64
}

/// Returns the gross SUI claim of blastSUI shares on blast custody, rounding down.
///
/// `shares` never reaches `blast_supply` in production because the locked seed
/// shares are never presented; the bound is kept as the supply invariant.
public(package) fun blast_gross_sui_out_down(
    shares: u64,
    blast_assets: u64,
    blast_supply: u64,
): u64 {
    assert!(shares > 0, blast_sui::errors::zero_amount!());
    assert!(shares <= blast_supply, blast_sui::errors::invalid_share_amount!());
    assert!(blast_assets > 0, blast_sui::errors::blast_assets_depleted!());

    let gross_sui = shares.mul_div(blast_assets, blast_supply);
    assert!(gross_sui > 0, blast_sui::errors::zero_sui_redemption!());

    gross_sui
}

/// Returns the redemption fee at `redeem_fee_bps`, rounding up to the next MIST.
///
/// `redeem_fee_bps` is at most `max_redeem_fee_bps` (100), so the fee is at most
/// one percent of `gross_sui`, rounded up; a zero rate yields a zero fee. A redemption
/// deducts its native rounding loss instead when that is larger.
public(package) fun blast_redeem_fee_up(gross_sui: u64, redeem_fee_bps: u64): u64 {
    assert!(gross_sui > 0, blast_sui::errors::zero_amount!());

    gross_sui.mul_div_ceil(redeem_fee_bps, constants::basis_points_denominator!())
}

/// Returns `(gross_sui, fee, net_sui)` for a blastSUI redemption before native rounding.
///
/// The gross claim is the floor pro-rata share of blast custody. Every
/// redemption pays the live fee, rounded up, which stays in blast custody and
/// covers the native loss of that exit first. The rest is for the remaining
/// holders; the locked seed supply guarantees that some remain.
public(package) fun blast_redemption_quote(
    shares: u64,
    blast_assets: u64,
    blast_supply: u64,
    redeem_fee_bps: u64,
): (u64, u64, u64) {
    let gross_sui = blast_gross_sui_out_down(shares, blast_assets, blast_supply);
    let fee = blast_redeem_fee_up(gross_sui, redeem_fee_bps);

    (gross_sui, fee, gross_sui - fee)
}

/// Whether a native exchange-rate entry can value stake: both components are positive.
///
/// Native pricing treats an empty entry as one MIST per pool token, which can value
/// active stake below its last applied rate, so the vault never applies one.
public(package) fun is_usable_rate(rate_sui: u64, rate_pool_tokens: u64): bool {
    rate_sui > 0 && rate_pool_tokens > 0
}

/// Mirrors native `get_sui_amount` at a usable rate, flooring.
public(package) fun sui_at_rate_down(pool_tokens: u64, rate_sui: u64, rate_pool_tokens: u64): u64 {
    pool_tokens.mul_div(rate_sui, rate_pool_tokens)
}

/// Keep exactly enough tokens to back the retained value. Using the
/// ceiling on the retained side makes this sweep idempotent and ensures
/// the conversion always fits within the held tokens.
public(package) fun sweepable_tokens(held: u64, surplus: u64, sui: u64, tokens: u64): u64 {
    let value = sui_at_rate_down(held, sui, tokens);
    let keep = value.saturating_sub(surplus).mul_div_ceil(tokens, sui);

    held - keep
}

/// Maximum MIST that one StakedSui-to-pool-token conversion can lose at a usable rate.
///
/// Native conversion floors pool tokens, so valuing those tokens back loses
/// less than one SUI-per-token unit. The ceiling is conservative.
public(package) fun conversion_loss_bound_up(
    rate_sui: u64,
    rate_pool_tokens: u64,
): u64 {
    rate_sui.div_ceil(rate_pool_tokens)
}

/// Active pool tokens worth at least `sui_amount` at the conservative valuation.
///
/// `active_sui / held` never exceeds the native rate, so the ceiling requests
/// enough tokens; the result is capped at `held`, and an empty valuation
/// requests every held token.
public(package) fun pool_tokens_for_sui_up(sui_amount: u64, held: u64, active_sui: u64): u64 {
    if (active_sui == 0) return held;

    sui_amount.mul_div_ceil(held, active_sui).min(held)
}

// === Imports ===

use blast_sui::constants;
