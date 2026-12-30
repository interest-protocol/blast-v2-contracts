// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// Positional Blake2b-256 proofs. Leaves hash under a `0x00` prefix and a consumer's domain string,
/// internal nodes under `0x01`, so no internal node can pass as a leaf.
module blast_core::merkle;

// === Public Functions ===

/// Hashes one leaf: `blake2b256(0x00 || domain || payload)`. `domain` names the tree's purpose,
/// such as `b"blast-holder-rewards-v1"`; `payload` is the leaf's BCS-encoded fields.
public fun leaf(domain: vector<u8>, payload: vector<u8>): vector<u8> {
    let mut bytes = vector[0u8];
    bytes.append(domain);
    bytes.append(payload);

    hash::blake2b256(&bytes)
}

/// Hashes an ordered pair as `blake2b256(0x01 || left || right)`.
/// Aborts if the inputs differ in byte length.
public fun node(left: vector<u8>, right: vector<u8>): vector<u8> {
    assert!(left.length() == right.length(), blast_core::errors::merkle_node_length_mismatch!());

    let mut bytes = vector[1u8];
    bytes.append(left);
    bytes.append(right);

    hash::blake2b256(&bytes)
}

/// Verifies a positional proof of `digest` at `index` among `leaf_count` leaves under `root`.
/// Returns false, before hashing, for a malformed root or digest, an empty tree, an index outside
/// it, a proof of the wrong depth, or a malformed sibling.
public fun verify(
    root: vector<u8>,
    mut digest: vector<u8>,
    mut index: u64,
    leaf_count: u64,
    proof: &vector<vector<u8>>,
): bool {
    if (
        root.length() != constants::digest_length!()
            || digest.length() != constants::digest_length!()
            || leaf_count == 0
            || index >= leaf_count
    ) return false;
    if (
        proof.length() != proof_depth(leaf_count)
            || !proof.all!(|sibling| sibling.length() == constants::digest_length!())
    ) return false;

    proof.do_ref!(|sibling| {
        digest = if (index % 2 == 0) node(digest, *sibling) else node(*sibling, digest);
        index = index / 2;
    });

    digest == root
}

/// Proves that the tree under `root` has exactly `leaf_count` leaves, by opening its last leaf
/// `digest`: at each level the last node is its own sibling when the level's width is odd, and has
/// a different left sibling when it is even. A consumer that stores a root beside a leaf count
/// calls this first, with a `digest` it hashed itself through `leaf`. A root that is no tree's
/// digest, such as all zeroes, has no leaf to open. Returns false for any input `verify` rejects.
public fun commits_to_width(
    root: vector<u8>,
    digest: vector<u8>,
    leaf_count: u64,
    proof: &vector<vector<u8>>,
): bool {
    if (leaf_count == 0 || !verify(root, digest, leaf_count - 1, leaf_count, proof)) return false;

    let mut digest = digest;
    let mut index = leaf_count - 1;

    proof.all!(|sibling| {
        let is_left = index % 2 == 0;
        let is_own_sibling = digest == *sibling;
        digest = if (is_left) node(digest, *sibling) else node(*sibling, digest);
        index = index / 2;

        is_left == is_own_sibling
    })
}

// === Private Functions ===

/// The number of tree levels above `leaf_count` leaves, one sibling each in a proof: an odd node at
/// any level is its own sibling.
fun proof_depth(leaf_count: u64): u64 {
    let mut width = leaf_count;
    let mut depth = 0;
    while (width > 1) {
        width = width.div_ceil(2);
        depth = depth + 1;
    };

    depth
}

// === Imports ===

use blast_core::constants;

use sui::hash;
