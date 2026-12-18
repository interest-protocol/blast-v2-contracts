// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `blast_sui::errors` centralizes package abort codes through zero-cost macros. This narrow
// suppression preserves caller-local abort locations and stable package error codes.
#[allow(lint(abort_without_constant))]
/// Rules for the wallet fields of both currencies and the deposit-receipt Display.
///
/// They reject obviously broken input only. They cannot judge whether a text or link is right.
module blast_sui::metadata;

// === Package Functions ===

/// Requires a wallet text to be non-empty.
public(package) fun assert_text(text: &String) {
    assert!(!text.is_empty(), blast_sui::errors::empty_metadata_field!());
}

/// Requires a non-empty `http://` or `https://` URL of printable ASCII without spaces.
///
/// The framework converts a stored icon URL with `to_ascii` each time anyone borrows the legacy
/// `CoinMetadata`, so a non-ASCII byte would abort every borrow. Percent-encode such characters.
public(package) fun assert_url(url: &String) {
    assert_text(url);

    let has_host = vector[b"https://", b"http://"].any!(|scheme| {
        let scheme = (*scheme).to_string();
        url.length() > scheme.length() && url.index_of(&scheme) == 0
    });
    assert!(
        has_host && url.as_bytes().all!(|byte| *byte > 0x20 && *byte < 0x7F),
        blast_sui::errors::invalid_metadata_url!(),
    );
}

// === Imports ===

use std::string::String;
