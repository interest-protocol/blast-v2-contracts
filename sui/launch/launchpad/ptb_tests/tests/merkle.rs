//! Exercise Core's public Merkle helper with inputs produced by earlier PTB commands.

use anyhow::Result;
use blast_launchpad_ptb_tests::{Expected, Harness, call, publish_core_stack, test_work_dir};
use sui_types::programmable_transaction_builder::ProgrammableTransactionBuilder;

#[test]
fn a_node_result_pairs_only_with_an_equal_length_sibling() -> Result<()> {
    let mut h = Harness::new()?;
    let core = publish_core_stack(&mut h, &test_work_dir().join("merkle"))?.core;

    for sibling_length in [31, 32, 33] {
        let mut b = ProgrammableTransactionBuilder::new();
        let left = b.pure(vec![1u8; 48])?;
        let right = b.pure(vec![2u8; 48])?;
        let digest = call(&mut b, core, "merkle", "node", vec![], vec![left, right]);
        let sibling = b.pure(vec![3u8; sibling_length])?;
        call(&mut b, core, "merkle", "node", vec![], vec![digest, sibling]);

        if sibling_length == 32 {
            h.execute(b.finish())?.assert_success();
        } else {
            h.assert_rolled_back(
                b.finish(),
                Expected::Abort { package: core, module: "merkle", code: 17 },
                &[],
                &[h.sender],
            )?;
        }
    }
    Ok(())
}
