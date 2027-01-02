// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_sui::metadata_tests;

// === Tests ===

#[test]
fun nonempty_text_and_web_urls_are_accepted() {
    metadata::assert_text(&b" ".to_string());
    metadata::assert_url(&b"https://a".to_string());
    metadata::assert_image_url(&b"https://blast.fun/icon.png".to_string());
    metadata::assert_url(&b"http://blast.fun/caf%C3%A9.png?x={id}#top".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun empty_text_is_rejected() {
    metadata::assert_text(&b"".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EEmptyMetadataField, location = blast_sui::metadata)]
fun empty_image_url_is_rejected_as_empty() {
    metadata::assert_image_url(&b"".to_string());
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
fun web_image_requires_an_authority_before_the_path() {
    metadata::assert_image_url(&b"https:///image.png".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun receipt_link_requires_an_authority_before_the_query() {
    metadata::assert_url(&b"http://?id=1".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun receipt_link_requires_an_authority_before_the_fragment() {
    metadata::assert_url(&b"https://#top".to_string());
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

#[test]
fun inline_images_accept_svg_and_standard_base64_with_or_without_padding() {
    metadata::assert_image_url(&b"data:image/svg+xml;base64,PHN2Zy8+".to_string());
    metadata::assert_image_url(&b"data:image/jpeg;base64,/9j/2Q==".to_string());
    metadata::assert_image_url(&b"data:image/png;base64,iVBORw0KGgo=".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_non_image() {
    metadata::assert_image_url(&b"data:text/html;base64,YQ==".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_missing_subtype() {
    metadata::assert_image_url(&b"data:image/;base64,YQ==".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_leading_subtype_punctuation() {
    metadata::assert_image_url(&b"data:image/+xml;base64,YQ==".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_invalid_subtype() {
    metadata::assert_image_url(&b"data:image/p ng;base64,YQ==".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_missing_marker() {
    metadata::assert_image_url(&b"data:image/png,YQ==".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_empty_payload() {
    metadata::assert_image_url(&b"data:image/png;base64,".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_incomplete_quartet() {
    metadata::assert_image_url(&b"data:image/png;base64,YQ=".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_invalid_alphabet() {
    metadata::assert_image_url(&b"data:image/png;base64,Y@==".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_non_ascii_payload() {
    metadata::assert_image_url(&x"646174613a696d6167652f706e673b6261736536342cc3a93d3d".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_internal_padding() {
    metadata::assert_image_url(&b"data:image/png;base64,Y=QA".to_string());
}

#[test]
#[expected_failure(abort_code = errors::EInvalidMetadataUrl, location = blast_sui::metadata)]
fun inline_image_rejects_extra_padding() {
    metadata::assert_image_url(&b"data:image/png;base64,Y===".to_string());
}

// === Imports ===

use blast_sui::{errors, metadata};
