# Deploying Blast SUI

Use this runbook only for a new Blast SUI deployment. Store the normalized
result in the format required by [`deployments/README.md`](../../../deployments/README.md).

1. Publish the package. Preserve the original `UpgradeCap`; upgrading it before
   wrapping changes its package ID and makes intake fail. Publication hands the
   deployer an owned `Publication<BLAST_SUI_PACKAGE>` and shares no version.
2. Finalize Coin Registry registration for the `funSUI` and `blastSUI`
   `Currency` objects created during initialization.
3. Before wrapping, verify the original `UpgradeCap` has compatible policy 0.
   Call `blast_admin::package_admin::wrap` with the publication and that cap.
   From its effects, verify the shared `PackageAdmin` and the shared
   `PackageVersion` with every deposit bit paused.
4. On the singleton Blast ACL, have its `SuperAdminCap` holder grant
   `blast_sui_domain::FeeAdmin`, `blast_sui_domain::ValidatorAdmin`,
   `blast_sui_domain::CancelAdmin`, `blast_sui_domain::MetadataAdmin`, and the
   `UpgradeAdmin`, `CancelAdmin`, `PauseAdmin`, and `UnpauseAdmin` roles of
   `blast_admin::package_admin` typed by `BLAST_SUI_PACKAGE`. Record who holds each.
   Use `blast_sui_domain::grant_validator_admin` and
   `blast_sui_domain::grant_cancel_admin` with the ACL, root and **different**
   AdminCap IDs controlled by independent keys. Both calls reject a conflicting
   grant. Verify membership and absence of the opposite role with
   `blast_acl::has_role`. Record cap IDs and controlling signers at deployment
   and after each role or key change. A direct generic grant can still store
   both roles. Such a cap retains its veto and fails validator sign-in. Revoke
   the misplaced role and verify both signers before proceeding. Commit role
   changes separately from validator operations. A witness records permissions
   at sign-in for that transaction.
5. After the first validator has a current exchange-rate entry, call
   `vault::create` with both treasury caps, both metadata caps, the Display
   registry, the pool ID, the `Clock` and at least 11.1 SUI (11,100,000,000 MIST).
   Check `VaultCreated` for 100,000,000 MIST in fun custody, 10,000,000,000 MIST in
   `custody.blast_reserve_sui` and the remainder staked as the bootstrap.
   Only the bootstrap mints shares. Verify the listed pool, locked
   shares, initial redemption fee, 48-hour fee delay, zero validator delay, and that
   the vault holds all three sealed capabilities. Record the shared Currency
   and receipt Display IDs. Monitor `CoinMetadataUpdated` and
   `ReceiptDisplayUpdated` for immediate changes to wallet fields.
6. Obtain a `ValidatorWitness` from `blast_sui_domain::sign_in_validator`
   with the ACL and the validator AdminCap in each transaction that schedules
   an admission or delay change, or removes a validator. While the delay is
   zero, call `vault::schedule_validator` then `vault::apply_validator` once
   per remaining pool. Each pool must be active with a current exchange rate.
7. Raise the validator delay to 48 hours: `vault::schedule_validator_delay`, then
   `vault::apply_validator_delay`. Apply or cancel every scheduled admission first.
8. Recheck policy 0 and independent validator and cancellation authority.
   Verify the separate instant fee starts at 30 basis points with a fixed
   48-hour delay. Release ordinary deposits with `vault::unpause` using mask 7
   or a subset. Confirm bit 8 stays set. Any mask containing it must abort
   under [proposed ADR 0147](../../../docs/decisions/0147-blast-sui-instant-mint.md).
   Ordinary release also refuses while
   either delay is zero, a pending change would make one zero, or an admission
   scheduled at the zero delay is still pending.
9. Run the complete `scripts/verify.sh` gate and record publication, source
   verification, object IDs, transaction digests, and post-deploy checks.

The package behavior and exact callable signatures live in source. The rationale
lives in [ADR 0053](../../../docs/decisions/0053-single-validator-funsui-and-blastsui.md)
[ADR 0136](../../../docs/decisions/0136-blast-sui-custody-before-activation-and-delayed-administration.md),
[ADR 0141](../../../docs/decisions/0141-blast-sui-validator-list.md)
and [proposed ADR 0146](../../../docs/decisions/0146-blast-sui-conversion-budget-and-metadata.md).
