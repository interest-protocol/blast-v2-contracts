// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Package-wide immutable core numeric constants.
module blast_boosts_core::constants;

// === Package Constants ===

/// Returns the denominator for one basis-point rate.
macro public(package) fun basis_points_denominator(): u64 {
    10_000
}

/// Structural ceiling on any leverage threshold: 100x in leverage basis points.
///
/// No leveraged coin in this protocol targets more than a small multiple, and
/// the mint-contribution allowance scales with target leverage, so an unbounded
/// threshold would let a transposed or mistyped policy admit almost any
/// contribution. The ceiling is a sanity fence, not a selected product value.
macro public(package) fun leverage_ceiling_bps(): u64 {
    100 * basis_points_denominator!()
}

/// Structural ceiling on the minimum operation size in live venue lots.
///
/// The minimum exists so a small holder can still exit; a million lots can
/// never be small in collateral terms. The fence also catches a policy that
/// swaps `min_order_lots` with an atomic-collateral value such as the NAV
/// cap, which would otherwise brick every mint of an immutable policy.
macro public(package) fun max_min_order_lots(): u64 {
    1_000_000
}

/// Widest asset precision the notional formulas support without overflow.
macro public(package) fun max_asset_decimals(): u8 {
    18
}

/// Highest price a venue accepts on a limit order. Venue order keys reserve the
/// top bit of a `u64`, so an order priced at 2^63 or above is never placeable.
macro public(package) fun max_limit_price(): u64 {
    9_223_372_036_854_775_807
}

/// Maximum orders per atomic mint or redemption.
macro public(package) fun max_active_orders(): u64 {
    16
}

/// Close-and-reopen rounds one redemption may run to turn unrealized profit into
/// cash the venue releases. Two orders each, so at most another active budget.
macro public(package) fun max_redemption_realizations(): u64 {
    8
}

/// Minimum-size operations whose base must always fit the active order budget,
/// whatever the live cap. Two, because any holding of at least one minimum can
/// then leave in full: exiting only the minimum would strand the remainder.
macro public(package) fun guaranteed_minimum_operations(): u64 {
    2
}

/// One rebalance's bounded execution and capacity projection share this budget.
macro public(package) fun max_rebalance_orders(): u64 {
    16
}

/// How long after shutdown begins the close-only execution bound takes to
/// widen, linearly, from the ordinary bound to the emergency one: 24 hours.
///
/// A permissionless close must stay as cheap for holders as honest depth
/// allows, yet a book that stays thin must not refuse the exit forever, so the
/// admitted execution widens with time instead of opening at the wide bound.
macro public(package) fun unwind_bound_widening_duration_ms(): u64 {
    86_400_000
}

/// How long after shutdown begins a close still open counts as overdue: one hour.
///
/// The venue adds a flat fee to fills that buy faster inclusion, and holders
/// pay it. Most closes finish inside the hour without it; a close that
/// congestion holds up longer may then buy its way in.
macro public(package) fun unwind_overdue_delay_ms(): u64 {
    3_600_000
}

/// The most any policy may let the admin keep of each fee: half, in basis
/// points. The rest always funds the maintenance reserve.
macro public(package) fun max_admin_share_cap_bps(): u64 {
    5_000
}
