// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Package-wide order constants exposed as zero-cost macros.
module blast_orders::constants;

// === Package Constants ===

/// The package version this bytecode serves.
macro public(package) fun version(): u64 {
    2
}

/// Stops new orders. Cancelling and retiring never pause.
macro public(package) fun create_pause_bit(): u8 {
    1
}

/// Stops keeper fills.
macro public(package) fun fill_pause_bit(): u8 {
    2
}

/// Every supported order pause flag.
macro public(package) fun valid_pause_bits(): u8 {
    blast_orders::constants::create_pause_bit!() | blast_orders::constants::fill_pause_bit!()
}

/// The fee for new orders at publication, 0.05%, half charged on each side of a fill.
macro public(package) fun initial_fee_bps(): u64 {
    5
}

/// Maximum order fee, 1%.
macro public(package) fun max_fee_bps(): u64 {
    100
}

/// Basis points in a whole.
macro public(package) fun basis_points_denominator(): u64 {
    10_000
}

/// Maximum DCA fills.
macro public(package) fun max_fills(): u64 {
    255
}

/// Longest wait between DCA fills, 30 days.
macro public(package) fun max_interval_duration_ms(): u64 {
    2_592_000_000
}

/// Longest order lifetime, 366 days.
macro public(package) fun max_lifetime_duration_ms(): u64 {
    31_622_400_000
}
