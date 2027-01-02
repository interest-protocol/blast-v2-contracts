# Deploying Blast SUI

Use this runbook only for a new Blast SUI deployment. Store the normalized
result in the format required by [`deployments/README.md`](../../../deployments/README.md).

## Check the admin dependency before publishing

The [mainnet record](../../governance/admin/Published.toml) in this checkout
points to admin v1. That version lacks `package_admin::activate_upgrade`.
Verify the live admin package and upgrade it first if necessary. Confirm its
ABI includes `activate_upgrade`, `commit_upgrade` and
`package_version::new_publication_with_witness`: Blast SUI's initializer calls it, and the older
`new_publication` always aborts after that upgrade. Verify that the release
record's `published-at` and the compiled Blast SUI dependency both use the
upgraded package ID, preserving the original ID for type identity. Rehearse
publish, wrap and activation on a disposable network with the release versions.
The simulator publishes admin from source and cannot verify mainnet linkage.
See [ADR 0149](../../../docs/decisions/0149-upgrades-activate-from-new-bytecode.md).

## Publish and configure

1. Run `python3 scripts/check_release_version.py publish blast_sui` from the
   repository root. Stop unless the build compiles version 1. Publish the package. Preserve the original `UpgradeCap`; upgrading it before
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
   `blast_sui_domain::CancelAdmin`, `blast_sui_domain::MetadataAdmin`,
   `blast_sui_domain::EmergencyRemovalAdmin`, and the
   `UpgradeAdmin`, `CancelAdmin`, `PauseAdmin`, and `UnpauseAdmin` roles of
   `blast_admin::package_admin` typed by `BLAST_SUI_PACKAGE`. Record who holds each.
   Grant `blast_sui_domain::ValidatorAdmin` and `blast_sui_domain::CancelAdmin`
   to different AdminCaps controlled by independent keys. Keep
   `blast_sui_domain::EmergencyRemovalAdmin` on another cap under a key that holds
   neither of them, because it can give up rewards. The shared ACL permits
   several roles on one cap and several caps under one key. Check every grant with `blast_acl::has_role` and record
   the cap IDs and their controlling signers. Repeat after any role or key change.
5. After the first validator has a current exchange-rate entry, call
   `vault::create` with both treasury caps, both metadata caps, the Display
   registry, the pool ID, the `Clock` and at least 11.1 SUI (11,100,000,000 MIST).
   Check `VaultCreated` for 100,000,000 MIST in fun custody, 10,000,000,000 MIST in
   `custody.blast_reserve_sui` and the remainder staked as the bootstrap.
   Only the bootstrap mints shares. Verify the listed pool, locked
   shares, initial redemption fee, 48-hour fee delay, zero validator delay, and that
   the vault holds all three sealed capabilities. Record the shared Currency
   and receipt Display IDs. Monitor `CoinMetadataUpdated` and
   `ReceiptDisplayUpdated` for immediate changes to wallet fields. Corrections
   require non-empty texts and printable ASCII web URLs (HTTP or HTTPS).
   Coin icons and receipt images also accept `data:image/<subtype>;base64,<payload>`.
   Creation stores the logos in `constants.move` as inline SVGs. The receipt image is
   `https://www.blast.fun/api/v1/lst/receipts/{id}/image`, drawn by blast-fun. Before
   publishing, deploy that endpoint and check that target wallets render the logos.
   The endpoint answers 404 until the SDK manifest it uses records this package, so
   release that update before opening deposits, then check a real receipt's image.
   Keep the receipt link on HTTP or HTTPS.
6. List the remaining validators while the validator delay is still zero:
   `vault::schedule_validator`, then `vault::apply_validator`, once each. Each pool
   must be active with a current exchange-rate entry.
7. Raise the validator delay to 48 hours: `vault::schedule_validator_delay`, then
   `vault::apply_validator_delay`. Apply or cancel every scheduled admission first.
   The delay can never go below 48 hours again.
8. Recheck policy 0 and independent validator and cancellation authority.
   Verify the 2 basis point redemption fee and the instant terms with their fixed
   48-hour delay: a 20 basis point fee, a 1,000 basis point limit per epoch, a
   10,500 basis point reward multiplier and a 30-epoch lookback. For the planned
   zero flat fee, have FeeAdmin call `vault::schedule_instant_terms` with
   `(0, 1000, 10500, 30)`. Keep bit 8 paused until the 48 hours have passed,
   `vault::apply_instant_terms` has run and the applied terms are verified.
   The reward charge still applies. Record the reward
   growth in batches of ten with `vault::record_reward_growth`. Normally this takes
   three calls. Repeat until a call emits nothing. A long rate gap may need more
   calls even if the recorded interval stays unchanged. Call
   `vault::unpause` with mask 15 to open all four deposit paths. Confirm all bits are clear. Check a
   direct mint against the net share quote and confirm the receipt route
   has no entry fee. The direct route opens once blast backing reaches 10 SUI and
   the reward growth of the whole lookback is recorded, from at least two usable
   rates of a listed pool. Until then it aborts with code 26 or 27.
   Bit 8 can stop and resume instant minting separately.
   See [proposed ADR 0147](../../../docs/decisions/0147-blast-sui-instant-mint.md).
   Release refuses while
   the validator delay is still zero or any validator admission is still pending.
   The fee delay is never below 48 hours.
9. Run a keeper that calls `vault::record_reward_growth` once after every epoch
   change, with `max_epochs` 10. It records only what is missing, so a normal day reads one
   rate per listed pool and a missed day is caught up. It works in safe mode and does not
   sync the vault. An instant deposit records up to ten missed epochs itself. After more than
   ten the route stays shut until someone records them. After a longer lookback is applied,
   repeat the call until it emits nothing.
   Run `vault::sync` after the epoch change. Monitor both rounding reserves.
   Anyone may fund `vault::top_up_fun_reserve` or `vault::top_up_blast_reserve`.
   Both accept any positive amount of SUI. **Funds cannot be reclaimed.**
   Check `custody.fun_standby_sui` and `custody.blast_reserve_sui` before
   sending funds and verify the corresponding top-up event. Unused balances
   earn nothing and stay outside both ledgers. For funSUI recovery, fund in
   a separate transaction before retrying `sync`. Check that the fun buffer
   exceeds 1,350 MIST if active stake remains. The 0.1 SUI buffer target
   places no limit on standby funding.
   Monitor the instant route while it is open. From each
   `BlastSuiInstantMinted`, take `N = sui_in - fee_sui`, `C = posting_charge_sui` and `A`, the
   blast assets in `custody` less `sui_in`. The estimated posting is
   approximately `P = C * (A + N) / (N - C)` when `N > C`. Track `P / A` rather than
   `C / sui_in`. The 80 basis point alert assumes the initial 20 basis point
   flat fee. At zero flat fee, only the multiplier provides a margin over the
   recorded peak. Pause with bit 8 before a known reward increase and review the
   multiplier. The receipt route remains available when bit 2 is clear.
10. After a long gap, finish recording reward history before retirement
   when possible. Retirement saves pending peaks by epoch. If even 32 extra
   epochs before the 90-epoch scan cannot establish a posting's baseline,
   instant issuance waits until `unverified_epoch` leaves the applied lookback.
   Recovery and exits do not wait for this check.
   Call `vault::recover_departed_validator` separately for each departed pool.
   Start with the maximum u64 for the active pool-token bound per ledger.
   If a native reward shortfall aborts the transaction, retry with half the
   larger remaining active token count, rounded up. A smaller bound
   aborts unless both positions are worth at most 0.001 SUI. For a stale rate, advance the search with separate
   `vault::sync` calls. Check the final `VaultSynced` snapshot after each
   success and continue until the pool leaves the list. Recovery delegates
   available proceeds automatically. If unrelated settlement blocks recovery,
   use isolated `vault::withdraw_departed_stake` and `vault::retire_departed_validator`,
   then sync when possible. A zero token bound on isolated withdrawal settles
   pending receipts and advances only that pool's rate search. Repeat until
   checked through this epoch before relying on the 30 MIST write-off per ledger.
   `vault::remove_validator` on a live pool gives up that pool's current epoch of
   rewards. It aborts in safe mode, where removal would also lose every deferred
   reward. Use `vault::remove_validator_and_forfeit_rewards` only when removal
   cannot wait for a normal epoch. If the sole validator rejoins under the same address
   before the vault observes its departure, call `vault::record_departure` with
   any staking pool that has a rate for the current epoch, then recover or retire
   the old pool. Keep at least two healthy validators listed.
11. Run the complete `scripts/verify.sh` gate and record publication, source
   verification, object IDs, transaction digests, and post-deploy checks.

The package behavior and exact callable signatures live in source. The rationale
lives in [ADR 0053](../../../docs/decisions/0053-single-validator-funsui-and-blastsui.md)
[ADR 0136](../../../docs/decisions/0136-blast-sui-custody-before-activation-and-delayed-administration.md),
[ADR 0141](../../../docs/decisions/0141-blast-sui-validator-list.md)
and [proposed ADR 0151](../../../docs/decisions/0151-blast-sui-conversion-budget-and-metadata.md).
