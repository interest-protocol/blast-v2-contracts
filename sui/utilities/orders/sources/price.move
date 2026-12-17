// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the abort location.
#[allow(lint(abort_without_constant))]
/// An exact exchange rate: `output` atoms of one coin for every `input` atoms of another. Orders
/// store their floor as a `Price`, so a fill is checked without rounding.
module blast_orders::price;

// === Public Types ===

/// Both sides are nonzero.
public struct Price has copy, drop, store {
    output: u64,
    input: u64,
}

// === Public Functions ===

/// A rate of `output` per `input`. Aborts when either side is zero.
public fun new(output: u64, input: u64): Price {
    assert!(output > 0 && input > 0, blast_orders::errors::invalid_price!());

    Price { output, input }
}

/// Whether `output` for `input` pays at least this rate, compared exactly.
public fun is_met_by(self: &Price, input: u64, output: u64): bool {
    (output as u128) * (self.input as u128) >= (input as u128) * (self.output as u128)
}

/// Whether this rate pays at least `other`, compared exactly.
public fun is_at_least(self: &Price, other: &Price): bool {
    other.is_met_by(self.input, self.output)
}

/// The output side of the rate.
public fun output(self: &Price): u64 {
    self.output
}

/// The input side of the rate.
public fun input(self: &Price): u64 {
    self.input
}
