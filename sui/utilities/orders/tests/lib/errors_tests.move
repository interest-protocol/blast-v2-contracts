// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_orders::errors_tests;

// === Tests ===

#[test]
/// Pins every order abort code; pause and version aborts are `blast_admin`'s.
fun error_registry_is_stable() {
    assert_eq!(blast_orders::errors::same_coin!(), 0);
    assert_eq!(blast_orders::errors::invalid_recipient!(), 1);
    assert_eq!(blast_orders::errors::invalid_price!(), 2);
    assert_eq!(blast_orders::errors::invalid_expiry!(), 3);
    assert_eq!(blast_orders::errors::invalid_fills!(), 4);
    assert_eq!(blast_orders::errors::invalid_schedule!(), 5);
    assert_eq!(blast_orders::errors::invalid_amount!(), 6);
    assert_eq!(blast_orders::errors::fee_changed!(), 7);
    assert_eq!(blast_orders::errors::fee_too_high!(), 8);
    assert_eq!(blast_orders::errors::fee_unchanged!(), 9);
    assert_eq!(blast_orders::errors::not_owner!(), 10);
    assert_eq!(blast_orders::errors::finished!(), 11);
    assert_eq!(blast_orders::errors::expired!(), 12);
    assert_eq!(blast_orders::errors::too_early!(), 13);
    assert_eq!(blast_orders::errors::wrong_order!(), 14);
    assert_eq!(blast_orders::errors::below_floor!(), 15);
    assert_eq!(blast_orders::errors::still_open!(), 16);
    assert_eq!(blast_orders::errors::unguarded_delay!(), 17);
    assert_eq!(blast_orders::errors::invalid_drop!(), 18);
    assert_eq!(blast_orders::errors::invalid_stop!(), 19);
}

// === Imports ===

use std::unit_test::assert_eq;
