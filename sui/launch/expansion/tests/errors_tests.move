// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_expansion::errors_tests;

// === Tests ===

#[test]
fun error_codes_are_stable() {
    assert_eq!(blast_expansion::errors::invalid_destination!(), 0);
    assert_eq!(blast_expansion::errors::invalid_recipients!(), 1);
    assert_eq!(blast_expansion::errors::invalid_budget!(), 2);
    assert_eq!(blast_expansion::errors::invalid_minimum!(), 3);
    assert_eq!(blast_expansion::errors::unchanged_route!(), 4);
    assert_eq!(blast_expansion::errors::missing_route!(), 5);
    assert_eq!(blast_expansion::errors::wrong_payment!(), 6);
    assert_eq!(blast_expansion::errors::already_opened!(), 7);
    assert_eq!(blast_expansion::errors::closed!(), 8);
    assert_eq!(blast_expansion::errors::bad_amount!(), 9);
    assert_eq!(blast_expansion::errors::wrong_campaign!(), 10);
    assert_eq!(blast_expansion::errors::not_funded!(), 11);
    assert_eq!(blast_expansion::errors::not_dispatched!(), 12);
    assert_eq!(blast_expansion::errors::bad_settlement!(), 13);
    assert_eq!(blast_expansion::errors::token_used!(), 14);
}

// === Imports ===

use std::unit_test::assert_eq;
