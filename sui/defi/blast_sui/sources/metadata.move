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
        url.length() > scheme.length()
            && url.index_of(&scheme) == 0
            && !b"/?#".contains(&url.as_bytes()[scheme.length()])
    });
    assert!(
        has_host && url.as_bytes().all!(|byte| *byte > 0x20 && *byte < 0x7F),
        blast_sui::errors::invalid_metadata_url!(),
    );
}

/// Images may also use a data URL. Check its shape without decoding the image on chain.
public(package) fun assert_image_url(url: &String) {
    let prefix = b"data:image/".to_string();
    if (url.is_empty() || url.index_of(&prefix) != 0) return assert_url(url);

    let marker = b";base64,".to_string();
    let subtype_end = url.index_of(&marker);
    let payload = subtype_end + marker.length();
    let bytes = url.as_bytes();
    let end = bytes.length();
    assert!(
        subtype_end > prefix.length() && payload < end && (end - payload) % 4 == 0,
        blast_sui::errors::invalid_metadata_url!(),
    );

    prefix.length().range_do!(subtype_end, |i| {
        let byte = bytes[i];
        assert!(
            is_alphanumeric(byte) || (i > prefix.length() && b".+-".contains(&byte)),
            blast_sui::errors::invalid_metadata_url!(),
        );
    });

    // A quartet can end in one or two '=' bytes. Padding anywhere else is invalid.
    let mut unpadded_end = end;
    if (bytes[end - 1] == 0x3D) {
        unpadded_end = end - 1;
        if (bytes[end - 2] == 0x3D) unpadded_end = end - 2;
    };
    payload.range_do!(unpadded_end, |i| {
        let byte = bytes[i];
        assert!(
            is_alphanumeric(byte) || byte == 0x2B || byte == 0x2F,
            blast_sui::errors::invalid_metadata_url!(),
        );
    });
}

// === Private Functions ===

fun is_alphanumeric(byte: u8): bool {
    (byte >= 0x41 && byte <= 0x5A) ||
    (byte >= 0x61 && byte <= 0x7A) ||
    (byte >= 0x30 && byte <= 0x39)
}

// === Imports ===

use std::string::String;
