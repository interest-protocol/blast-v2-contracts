// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
module blast_vault::reward_tree_tests;

// === Tests ===

#[test]
/// Leaf `i` allocates `i + 1` Meme and `10 * (i + 1)` Quote.
fun every_leaf_opens_to_the_totals_of_the_whole_tree() {
    9u64.do!(|i| {
        let width = i + 1;
        let leaves = entries(width);
        let sum = width * (width + 1) / 2;

        width.do!(|index| {
            let totals = open(&leaves, index, width, index + 1).destroy_some();

            assert_eq!(totals.meme_amount(), sum);
            assert_eq!(totals.quote_amount(), 10 * sum);
        });
    });
}

#[test]
fun the_last_leaf_opens_only_under_the_trees_own_width() {
    9u64.do!(|i| {
        let width = i + 1;
        let leaves = entries(width);

        12u64.do!(|j| {
            let claimed = j + 1;
            let index = claimed.min(width) - 1;

            assert_eq!(open(&leaves, index, claimed, index + 1).is_some(), claimed == width);
        });
    });
}

#[test]
fun an_allocation_other_than_the_committed_one_does_not_open() {
    let leaves = entries(3);

    assert!(open(&leaves, 1, 3, 2).is_some());
    assert!(open(&leaves, 1, 3, 1).is_none());
    assert!(open(&leaves, 3, 3, 3).is_none());
}

#[test]
/// A node whose stored amounts are not its children's sum cannot be opened through them.
fun a_parent_that_understates_its_children_does_not_open() {
    let leaves = entries(4);
    let honest = reward_tree::entry(merkle::node(leaves[0], leaves[1]), 3, 30);
    let lying = reward_tree::entry(merkle::node(leaves[0], leaves[1]), 2, 20);
    let right = reward_tree::entry(merkle::node(leaves[2], leaves[3]), 7, 70);
    let proof = vector[leaves[1], right];

    let honest_root = merkle::node(honest, right);
    assert!(reward_tree::open(honest_root, digest(0), 0, 4, 1, 10, &proof).is_some());
    let lying_root = merkle::node(lying, right);
    assert!(reward_tree::open(lying_root, digest(0), 0, 4, 1, 10, &proof).is_none());
}

#[test]
fun amounts_that_overflow_do_not_open() {
    let max = std::u64::max_value!();
    let meme = vector[entry(0, max, 0), entry(1, 1, 0)];
    let quote = vector[entry(0, 0, max), entry(1, 0, 1)];

    let meme_root = merkle::node(meme[0], meme[1]);
    assert!(reward_tree::open(meme_root, digest(1), 1, 2, 1, 0, &vector[meme[0]]).is_none());
    let quote_root = merkle::node(quote[0], quote[1]);
    assert!(reward_tree::open(quote_root, digest(1), 1, 2, 0, 1, &vector[quote[0]]).is_none());
}

#[test]
fun a_proof_of_the_wrong_shape_does_not_open() {
    let leaves = entries(2);
    let root = merkle::node(leaves[0], leaves[1]);

    assert!(reward_tree::open(root, digest(0), 0, 2, 1, 10, &vector[]).is_none());
    assert!(reward_tree::open(root, digest(0), 0, 2, 1, 10, &vector[digest(1)]).is_none());
    assert!(reward_tree::open(root, digest(0), 0, 2, 1, 10, &vector[leaves[1], leaves[1]]).is_none());
    assert!(reward_tree::open(root, digest(0), 0, 2, 1, 10, &vector[leaves[1]]).is_some());
}

// === Test Helpers ===

fun open(
    leaves: &vector<vector<u8>>,
    index: u64,
    leaf_count: u64,
    amount: u64,
): Option<Totals> {
    reward_tree::open(
        root(leaves),
        digest(index),
        index,
        leaf_count,
        amount,
        10 * amount,
        &proof(leaves, index),
    )
}

fun entries(width: u64): vector<vector<u8>> {
    vector::tabulate!(width, |i| entry(i, i + 1, 10 * (i + 1)))
}

fun entry(index: u64, meme_amount: u64, quote_amount: u64): vector<u8> {
    reward_tree::entry(digest(index), meme_amount, quote_amount)
}

fun digest(index: u64): vector<u8> {
    merkle::leaf(b"reward-tree-test", bcs::to_bytes(&index))
}

/// The entry beside node `index` of `level`, or 48 zero bytes when it has no right neighbour.
fun sibling(level: &vector<vector<u8>>, index: u64): vector<u8> {
    let i = if (index % 2 == 0) index + 1 else index - 1;

    if (i < level.length()) level[i] else vector::tabulate!(48, |_| 0)
}

fun parents(level: &vector<vector<u8>>): vector<vector<u8>> {
    vector::tabulate!(level.length().div_ceil(2), |i| {
        let (left, right) = (level[2 * i], sibling(level, 2 * i));
        let (left_meme, left_quote) = amounts(left);
        let (right_meme, right_quote) = amounts(right);
        reward_tree::entry(
            merkle::node(left, right),
            left_meme + right_meme,
            left_quote + right_quote,
        )
    })
}

fun amounts(entry: vector<u8>): (u64, u64) {
    let mut bytes = sui::bcs::new(entry);
    bytes.peel_address();

    (bytes.peel_u64(), bytes.peel_u64())
}

fun root(leaves: &vector<vector<u8>>): vector<u8> {
    let mut level = *leaves;
    while (level.length() > 1) level = parents(&level);

    level[0].take(32)
}

fun proof(leaves: &vector<vector<u8>>, mut index: u64): vector<vector<u8>> {
    let mut level = *leaves;
    let mut proof = vector[];
    if (index >= level.length()) return proof;
    while (level.length() > 1) {
        proof.push_back(sibling(&level, index));
        level = parents(&level);
        index = index / 2;
    };

    proof
}

// === Imports ===

use blast_core::merkle;

use blast_vault::reward_tree::{Self, Totals};

use std::{bcs, unit_test::assert_eq};
