// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_core::merkle_tests;

// === Tests ===

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EMerkleNodeLengthMismatch,
    location = blast_core::merkle,
)]
fun node_rejects_a_shorter_left_input() {
    merkle::node(vector[], vector[1u8]);
}

#[test]
#[expected_failure(
    abort_code = blast_core::errors::EMerkleNodeLengthMismatch,
    location = blast_core::merkle,
)]
fun node_rejects_a_shorter_right_input() {
    merkle::node(vector[1u8, 2], vector[3u8]);
}

#[test]
fun every_leaf_of_an_odd_tree_proves_with_its_positional_path() {
    // Three leaves: the odd third leaf is its own sibling at the first level.
    let (a, b, c) = (test_leaf(1), test_leaf(2), test_leaf(3));
    let (ab, cc) = (merkle::node(a, b), merkle::node(c, c));
    let root = merkle::node(ab, cc);

    assert!(merkle::verify(root, a, 0, 3, &vector[b, cc]));
    assert!(merkle::verify(root, b, 1, 3, &vector[a, cc]));
    assert!(merkle::verify(root, c, 2, 3, &vector[c, ab]));
    assert!(!merkle::verify(root, c, 2, 3, &vector[ab]));
}

#[test]
/// The SDK's three-holder vector (the migrators' holder-reward leaves): Alice's two-level proof
/// and Carol's odd leaf, which is its own sibling, verify against the SDK root.
fun the_sdk_three_holder_vector_verifies() {
    let root = x"93f46ab27a1d3a5def3379afd0a3b02cc149d6fa03b7105b2697deba8c12cb2d";
    let alice = x"18ba1db53bc0da39eb6f1f00df49fa5be0932e85ca8f8257f4d278edea7f1aa8";
    let alice_proof = vector[
        x"f0290d0717f5ac2c221a66e27d80e3c76a9ea2774a7dc7399cc5d108633526f1",
        x"4fd4325f78a40a6972b998c35cf40ec26237d6ff9e5dc2934fb882b9aa18e08a",
    ];
    assert!(merkle::verify(root, alice, 0, 3, &alice_proof));

    // The leaf helper reproduces the SDK's leaves from their fields.
    let vault = object::id_from_address(@0xD);
    assert_eq!(rewards_leaf(vault, 0, @0xA, 10, 20), alice);
    let bob = rewards_leaf(vault, 1, @0xB, 30, 40);
    let carol = rewards_leaf(vault, 2, @0xC, 50, 60);
    assert_eq!(bob, alice_proof[0]);
    let ab = x"ca047224c2edac2b2dcd7f28d0a6d6c7175a2f10beef5f440b0597d0e1c7a7f5";
    assert_eq!(merkle::node(alice, bob), ab);
    assert_eq!(merkle::node(carol, carol), alice_proof[1]);
    assert!(merkle::verify(root, carol, 2, 3, &vector[carol, ab]));
}

#[test]
fun a_single_leaf_is_its_own_root() {
    assert!(merkle::verify(test_leaf(7), test_leaf(7), 0, 1, &vector[]));
}

#[test]
fun malformed_inputs_and_wrong_positions_fail_without_aborting() {
    let (a, b) = (test_leaf(1), test_leaf(2));
    let root = merkle::node(a, b);

    assert!(!merkle::verify(root, b, 0, 2, &vector[a]));
    assert!(!merkle::verify(root, a, 2, 2, &vector[b]));
    assert!(!merkle::verify(root, a, 0, 0, &vector[b]));
    assert!(!merkle::verify(root, a, 0, 2, &vector[]));
    assert!(!merkle::verify(root, a, 0, 2, &vector[b, b]));
    assert!(!merkle::verify(root, a, 0, 2, &vector[vector[1u8]]));
    assert!(!merkle::verify(vector[0u8], a, 0, 2, &vector[b]));
    assert!(!merkle::verify(root, vector[0u8], 0, 2, &vector[b]));
}

#[test]
fun an_internal_node_cannot_pass_as_a_leaf_of_a_deeper_tree() {
    let (a, b, c, d) = (test_leaf(1), test_leaf(2), test_leaf(3), test_leaf(4));
    let (ab, cd) = (merkle::node(a, b), merkle::node(c, d));
    let root = merkle::node(ab, cd);

    // `ab` proves only at the depth of its own subtree.
    assert!(!merkle::verify(root, ab, 0, 4, &vector[cd]));
    assert!(merkle::verify(root, ab, 0, 2, &vector[cd]));
}

#[test]
/// Every tree of one to nine leaves proves its own width and no other, with the last leaf and
/// proof of the tree that was built or with the claimed index's own path.
fun a_root_proves_only_its_own_leaf_count() {
    9u64.do!(|i| {
        let width = i + 1;
        let leaves = vector::tabulate!(width, |index| test_leaf(index as u8));
        let root = tree_root(leaves);

        9u64.do!(|j| {
            let claimed = j + 1;
            let opened = claimed.min(width) - 1;
            let proof = tree_proof(leaves, opened);

            assert_eq!(
                merkle::commits_to_width(root, leaves[opened], claimed, &proof),
                claimed == width,
            );
        });
    });
}

#[test]
/// Three leaves claimed as four: the third leaf's own path verifies at index three, since an odd
/// node is its own sibling, so only the pairing check refuses the width.
fun a_duplicated_last_leaf_does_not_prove_a_wider_tree() {
    let (a, b, c) = (test_leaf(1), test_leaf(2), test_leaf(3));
    let ab = merkle::node(a, b);
    let root = merkle::node(ab, merkle::node(c, c));

    assert!(merkle::verify(root, c, 3, 4, &vector[c, ab]));
    assert!(!merkle::commits_to_width(root, c, 4, &vector[c, ab]));
    assert!(merkle::commits_to_width(root, c, 3, &vector[c, ab]));
}

#[test]
/// Four leaves claimed as three: the third leaf has a real right neighbour.
fun a_leaf_with_a_right_neighbour_does_not_prove_a_narrower_tree() {
    let (a, b, c, d) = (test_leaf(1), test_leaf(2), test_leaf(3), test_leaf(4));
    let ab = merkle::node(a, b);
    let root = merkle::node(ab, merkle::node(c, d));

    assert!(merkle::verify(root, c, 2, 3, &vector[d, ab]));
    assert!(!merkle::commits_to_width(root, c, 3, &vector[d, ab]));
}

#[test]
fun a_degenerate_root_proves_no_width() {
    let zero_root = x"0000000000000000000000000000000000000000000000000000000000000000";

    assert!(!merkle::commits_to_width(zero_root, test_leaf(1), 1, &vector[]));
    assert!(!merkle::commits_to_width(test_leaf(1), test_leaf(1), 0, &vector[]));
    assert!(merkle::commits_to_width(test_leaf(1), test_leaf(1), 1, &vector[]));
}

// === Test Helpers ===

/// The level above `nodes`, pairing an odd last node with itself.
fun parent_level(nodes: vector<vector<u8>>): vector<vector<u8>> {
    vector::tabulate!(nodes.length().div_ceil(2), |i| {
        let right = (2 * i + 1).min(nodes.length() - 1);
        merkle::node(nodes[2 * i], nodes[right])
    })
}

fun tree_root(leaves: vector<vector<u8>>): vector<u8> {
    let mut level = leaves;
    while (level.length() > 1) level = parent_level(level);

    level[0]
}

fun tree_proof(leaves: vector<vector<u8>>, mut index: u64): vector<vector<u8>> {
    let mut level = leaves;
    let mut proof = vector[];
    while (level.length() > 1) {
        let sibling = if (index % 2 == 0) (index + 1).min(level.length() - 1) else index - 1;
        proof.push_back(level[sibling]);
        level = parent_level(level);
        index = index / 2;
    };

    proof
}

fun rewards_leaf(vault: ID, index: u64, beneficiary: address, meme: u64, quote: u64): vector<u8> {
    let mut payload = bcs::to_bytes(&vault);
    payload.append(bcs::to_bytes(&0u64));
    payload.append(bcs::to_bytes(&index));
    payload.append(bcs::to_bytes(&beneficiary));
    payload.append(bcs::to_bytes(&meme));
    payload.append(bcs::to_bytes(&quote));

    merkle::leaf(b"blast-holder-rewards-v1", payload)
}

fun test_leaf(value: u8): vector<u8> {
    sui::hash::blake2b256(&vector[0u8, value])
}

// === Imports ===

use blast_core::merkle;

use std::{bcs, unit_test::assert_eq};
