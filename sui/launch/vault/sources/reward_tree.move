// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

/// The Merkle-sum tree a holder-reward round commits: its root fixes how many allocations there are
/// and the most they can add up to. Opening one leaf says nothing about whether the others open.
///
/// An entry is 48 bytes: a 32-byte digest, then the Meme and the Quote allocated below it, each a
/// little-endian u64. A parent's digest hashes its two entries as `0x01 || left || right`, and its
/// amounts are their sums, so a claim only verifies when the amounts on its path add up the way the
/// root says. The claims one root can pay therefore never exceed the root's total. A node without a
/// right neighbour pairs with the empty entry, 48 zero bytes, which no real entry equals, so
/// opening the last leaf also proves the leaf count.
module blast_vault::reward_tree;

// === Constants ===

/// A 32-byte digest and two u64 amounts.
const ENTRY_LENGTH: u64 = 48;

// === Public Types ===

/// The Meme and Quote a verified path adds up to: everything the root allocates.
public struct Totals has copy, drop {
    meme_amount: u64,
    quote_amount: u64,
}

// === Package Functions ===

/// Opens the leaf `digest` at `index` among `leaf_count` leaves under `root`, returning what the
/// whole tree allocates. Returns none for a wrong depth, a malformed entry, a pairing that does not
/// match `leaf_count`, a sum past u64, or a path that does not reach `root`.
public(package) fun open(
    root: vector<u8>,
    mut digest: vector<u8>,
    mut index: u64,
    leaf_count: u64,
    mut meme_amount: u64,
    mut quote_amount: u64,
    proof: &vector<vector<u8>>,
): Option<Totals> {
    if (index >= leaf_count) return option::none();

    let mut width = leaf_count;
    let mut level = 0;
    while (width > 1) {
        if (level == proof.length()) return option::none();
        let sibling = proof[level];
        if (sibling.length() != ENTRY_LENGTH) return option::none();

        let is_unpaired = index % 2 == 0 && index + 1 == width;
        if ((sibling == empty_entry()) != is_unpaired) return option::none();

        let mut amounts = bcs::new(sibling);
        amounts.peel_address();
        let meme_total = meme_amount.checked_add(amounts.peel_u64());
        let quote_total = quote_amount.checked_add(amounts.peel_u64());
        if (meme_total.is_none() || quote_total.is_none()) return option::none();

        let own = entry(digest, meme_amount, quote_amount);
        digest = if (index % 2 == 0) merkle::node(own, sibling) else merkle::node(sibling, own);
        meme_amount = meme_total.destroy_some();
        quote_amount = quote_total.destroy_some();
        index = index / 2;
        width = width.div_ceil(2);
        level = level + 1;
    };

    if (level != proof.length() || digest != root) return option::none();

    option::some(Totals { meme_amount, quote_amount })
}

/// The 48-byte entry of a digest and the amounts allocated below it.
public(package) fun entry(digest: vector<u8>, meme_amount: u64, quote_amount: u64): vector<u8> {
    let mut bytes = digest;
    bytes.append(bcs::to_bytes(&meme_amount));
    bytes.append(bcs::to_bytes(&quote_amount));

    bytes
}

public(package) fun meme_amount(self: &Totals): u64 { self.meme_amount }

public(package) fun quote_amount(self: &Totals): u64 { self.quote_amount }

// === Private Functions ===

/// The right neighbour of a node that has none.
fun empty_entry(): vector<u8> {
    vector::tabulate!(ENTRY_LENGTH, |_| 0)
}

// === Imports ===

use blast_core::merkle;

use sui::bcs;
