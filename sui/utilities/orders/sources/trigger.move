// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the abort location.
#[allow(lint(abort_without_constant))]
/// What an order's owner asked for. On chain every trigger fills against the order's floor; the
/// keeper watches the market and times the fill off chain, so each trigger records the facts the
/// owner signed for that timing to be audited against.
module blast_orders::trigger;

// === Public Types ===

/// Built only through this module's constructors, which validate each variant.
public enum Trigger has copy, drop, store {
    /// Buy at or below a price.
    Limit,
    /// Sell at or above a price.
    TakeProfit,
    /// Sell once the price falls to `stop`; the order's floor is the worst price accepted below it.
    StopLoss { stop: Price },
    /// Sell once the price falls `drop` below its highest point since creation.
    TrailingStop { drop: Bps },
    /// Trade the escrow in `fills` equal slices, each at least `interval_duration_ms` after the
    /// previous fill.
    Dca { fills: u64, interval_duration_ms: u64 },
}

// === Public Functions ===

/// Buys at or below the order's floor.
public fun limit(): Trigger {
    Trigger::Limit
}

/// Sells at or above the order's floor.
public fun take_profit(): Trigger {
    Trigger::TakeProfit
}

/// Sells once the price falls to `stop`, which must be at or above the order's floor.
public fun stop_loss(stop: Price): Trigger {
    Trigger::StopLoss { stop }
}

/// Sells once the price falls `drop_bps` below its peak; aborts unless 0 < `drop_bps` < 10,000.
public fun trailing_stop(drop_bps: u64): Trigger {
    assert!(
        drop_bps > 0 && drop_bps < constants::basis_points_denominator!(),
        blast_orders::errors::invalid_drop!(),
    );

    Trigger::TrailingStop { drop: bps::new(drop_bps) }
}

/// Spends the escrow in 2 through 255 slices, at most 30 days apart.
public fun dca(fills: u64, interval_duration_ms: u64): Trigger {
    assert!(
        fills >= 2 && fills <= constants::max_fills!(),
        blast_orders::errors::invalid_fills!(),
    );
    assert!(
        interval_duration_ms > 0 && interval_duration_ms <= constants::max_interval_duration_ms!(),
        blast_orders::errors::invalid_schedule!(),
    );

    Trigger::Dca { fills, interval_duration_ms }
}

/// How many fills the trigger runs.
public fun fills(self: &Trigger): u64 {
    match (self) {
        Trigger::Dca { fills, .. } => *fills,
        _ => 1,
    }
}

/// The wait after a fill before the next one, in milliseconds.
public fun interval_duration_ms(self: &Trigger): u64 {
    match (self) {
        Trigger::Dca { interval_duration_ms, .. } => *interval_duration_ms,
        _ => 0,
    }
}

/// The stop level of a stop-loss.
public fun stop(self: &Trigger): Option<Price> {
    match (self) {
        Trigger::StopLoss { stop } => option::some(*stop),
        _ => option::none(),
    }
}

/// The drop of a trailing stop.
public fun drop(self: &Trigger): Option<Bps> {
    match (self) {
        Trigger::TrailingStop { drop } => option::some(*drop),
        _ => option::none(),
    }
}

// === Imports ===

use blast_core::bps::{Self, Bps};

use blast_orders::{constants, price::Price};
