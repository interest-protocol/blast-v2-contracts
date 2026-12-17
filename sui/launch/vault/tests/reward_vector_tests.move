// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

#[test_only]
/// Pins the holder-reward leaf, node, and proof bytes in `docs/vectors/holder-rewards.json`, which
/// the off-chain round builder and the SDK reproduce, and in `docs/vectors/holder-rewards-v2.json`
/// for the rounds version 1 published.
module blast_vault::reward_vector_tests;

// === Constants ===

const LEAF_0: vector<u8> = x"deb65e7b49f5e15cbb04df9a3e7ce946eea228aedf211b92587be0a480d3fbf3";
const LEAF_1: vector<u8> = x"d46b231979b019aa5a786ec4acb37c6f1bb77343c7ec74033b41d095ba9db58f";
const LEAF_2: vector<u8> = x"5a54366f5712931db217833c77abd8dc668f104cddaf7a3f3a2168f73a73c6b1";
const LEFT: vector<u8> = x"0436bb435da3045112dd67ac1ae62505abdc95eea7104692008e6f4714ce7a71";
const RIGHT: vector<u8> = x"a753d629d1cb1419de422999ead5b1c4c319730d3e513e7c1ffb3a4df7394e51";
const ROOT: vector<u8> = x"114e80767be7d15aa26dd647b7acd50850f5a341fb05a9f8b58725d09e66b2a9";
const PROVEN_LEAF_0: vector<u8> = x"d6c52a9803ad51a24eea82b1ae462dce2c5b150451b3df43ed9d9b14c08c5d4f";
const PROVEN_LEAF_1: vector<u8> = x"acfbfe617571fba196ef4cfc589cfe657c633e143c96441f271ceb9c517e80ad";
const PROVEN_LEAF_2: vector<u8> = x"71f6da62e725ae20a2fe49fada0e2800bbb22f14e6cd1bf53c1cabf865888bb1";
const PROVEN_LEFT: vector<u8> = x"c2b65b0479051da82dc96436c1f601d13e377f4b02352bab0d12b97820b28881";
const PROVEN_RIGHT: vector<u8> = x"29e19fb13684ac048258d1e39d811f3660c4a20427f06d5fcea917f529cebaa0";
const PROVEN_ROOT: vector<u8> = x"145e50e647d38ec905469438704548789bd0e1efab0b197c2d618fbf0cb7a8ac";

// === Tests ===

#[test]
fun the_proven_vector_leaves_match_the_vaults_leaf_rule() {
    let vault_id = object::id_from_address(@0xd);

    assert_eq!(
        holder_rewards::proven_reward_leaf_for_testing(vault_id, 0, 0, @0xa, 10, 20),
        PROVEN_LEAF_0,
    );
    assert_eq!(
        holder_rewards::proven_reward_leaf_for_testing(vault_id, 0, 1, @0xb, 30, 40),
        PROVEN_LEAF_1,
    );
    assert_eq!(
        holder_rewards::proven_reward_leaf_for_testing(vault_id, 0, 2, @0xc, 50, 60),
        PROVEN_LEAF_2,
    );
}

#[test]
/// The odd last leaf pairs with 48 zero bytes, and every vector proof opens to 90 Meme and 120
/// Quote.
fun the_proven_vector_proofs_open_to_the_budget() {
    let empty = vector::tabulate!(48, |_| 0);
    let left = reward_tree::entry(PROVEN_LEFT, 40, 60);
    let right = reward_tree::entry(PROVEN_RIGHT, 50, 60);
    let leaf_0 = reward_tree::entry(PROVEN_LEAF_0, 10, 20);
    let leaf_1 = reward_tree::entry(PROVEN_LEAF_1, 30, 40);
    let leaf_2 = reward_tree::entry(PROVEN_LEAF_2, 50, 60);

    assert_eq!(merkle::node(leaf_0, leaf_1), PROVEN_LEFT);
    assert_eq!(merkle::node(leaf_2, empty), PROVEN_RIGHT);
    assert_eq!(merkle::node(left, right), PROVEN_ROOT);
    vector[
        reward_tree::open(PROVEN_ROOT, PROVEN_LEAF_0, 0, 3, 10, 20, &vector[leaf_1, right]),
        reward_tree::open(PROVEN_ROOT, PROVEN_LEAF_1, 1, 3, 30, 40, &vector[leaf_0, right]),
        reward_tree::open(PROVEN_ROOT, PROVEN_LEAF_2, 2, 3, 50, 60, &vector[empty, left]),
    ].do!(|totals| {
        let totals = totals.destroy_some();
        assert_eq!(totals.meme_amount(), 90);
        assert_eq!(totals.quote_amount(), 120);
    });
}

#[test]
fun the_vector_leaves_match_the_vaults_leaf_rule() {
    let vault_id = object::id_from_address(@0xd);

    assert_eq!(holder_rewards::reward_leaf_for_testing(vault_id, 0, 0, @0xa, 10, 20), LEAF_0);
    assert_eq!(holder_rewards::reward_leaf_for_testing(vault_id, 0, 1, @0xb, 30, 40), LEAF_1);
    assert_eq!(holder_rewards::reward_leaf_for_testing(vault_id, 0, 2, @0xc, 50, 60), LEAF_2);
}

#[test]
/// The odd last leaf is its own sibling, and each vector proof verifies against the root.
fun the_vector_root_and_proofs_verify() {
    assert_eq!(merkle::node(LEAF_0, LEAF_1), LEFT);
    assert_eq!(merkle::node(LEAF_2, LEAF_2), RIGHT);
    assert_eq!(merkle::node(LEFT, RIGHT), ROOT);

    assert!(merkle::verify(ROOT, LEAF_0, 0, 3, &vector[LEAF_1, RIGHT]));
    assert!(merkle::verify(ROOT, LEAF_1, 1, 3, &vector[LEAF_0, RIGHT]));
    assert!(merkle::verify(ROOT, LEAF_2, 2, 3, &vector[LEAF_2, LEFT]));
}

// === Imports ===

use blast_core::merkle;

use blast_vault::{holder_rewards, reward_tree};

use std::unit_test::assert_eq;
