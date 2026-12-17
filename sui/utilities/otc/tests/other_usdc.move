// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// Type identity fixture only. No issuer behavior is emulated.
module 0x123::other_usdc;

// === Test-Only Types ===

public struct USDC has drop {}
