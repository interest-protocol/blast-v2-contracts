// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::metadata_tests;

// === Tests ===

#[test]
fun nonempty_text_and_web_urls_are_accepted() {
    metadata::assert_text(&b" ".to_string());
    metadata::assert_url(&b"https://a".to_string());
    metadata::assert_url(&b"http://blast.fun/caf%C3%A9.png?x={id}#top".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun empty_text_is_rejected() {
    metadata::assert_text(&b"".to_string());
}

/// Emptiness is reported before the scheme.
#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun empty_url_is_rejected_as_empty() {
    metadata::assert_url(&b"".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun url_without_a_web_scheme_is_rejected() {
    metadata::assert_url(&b"ipfs://blast".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun url_with_a_web_scheme_after_other_text_is_rejected() {
    metadata::assert_url(&b"x-https://blast.fun".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun bare_scheme_is_rejected() {
    metadata::assert_url(&b"https://".to_string());
}

/// The accented letter is valid UTF-8, so only this rule stops it.
#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun non_ascii_url_is_rejected() {
    metadata::assert_url(&x"68747470733a2f2f6c2f636166c3a9".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun url_with_a_space_is_rejected() {
    metadata::assert_url(&b"https://blast.fun/a b".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun url_with_a_delete_byte_is_rejected() {
    metadata::assert_url(&x"68747470733a2f2f6c7f".to_string());
}

// === Imports ===

use blast_sui::{errors, metadata};
