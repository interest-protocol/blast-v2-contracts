# Deploying the migrators

Use this procedure for a new `blast_migrators` publication. It follows the
delayed administration of
[ADR 0134](../../../docs/decisions/0134-delayed-administration-pause-and-table-acl.md)
and the shared launch stack and generic package custody of
[ADR 0137](../../../docs/decisions/0137-shared-launch-stack-core-vault-and-venues.md).
Record the result in the format [`deployments/README.md`](../../../deployments/README.md)
requires.

**Publish → wrap → verify the PackageAdmin → admit the venues in each product and the
vault → release the products and the vault.**

## 1. Prepare and publish

`blast_admin`, `blast_partners`, `blast_core` and `blast_vault` must already be
published, with their `Published.toml` entries committed, so this build links
to the one Blast ACL, the core `Treasury` and the vault. The vault must also be
wrapped, so its shared `PackageVersion` and `VaultRegistry` exist; it stays
paused until step 4. The products are not dependencies: they may be published
before or after this package. This package compiles no treasury address:
Blast's LP fees and migration residuals go to the core `Treasury`.

Run `node scripts/check_mainnet_abi.mjs` and record its PASS line: it proves the
Cetus CLMM, Cetus LP Burn and Bluefin Spot revisions this package links to. A new lineage
starts its stored version at 1, so it must compile `constants::version!()` = 1; the source compiles 2
today, for the upgrade of the live package. Set it to 1 and require
`python3 scripts/check_release_version.py publish migrators` to pass. A package already wrapped with a
higher compiled version refuses gated calls until one governed `activate_upgrade` call. Then
publish from a reviewed commit with the pinned dependencies. The deployer
receives the raw `UpgradeCap` and an owned
`blast_admin::package_version::Publication<BLAST_MIGRATORS>`. **Do not upgrade,
restrict, transfer or destroy the cap before step 2**: `package_admin::wrap`
accepts only a never-upgraded cap, and an upgraded cap can never be sealed. An
upgrade committed first would leave every venue entry unreachable for good,
because each one needs the shared `PackageVersion` that only `wrap` creates.
Nothing on chain prevents it. Until the cap is sealed, this procedure is the only
control: hold the cap in the multisig and sign nothing with it except step 2.

From the publish effects, record the shared `VenueConfig`.

## 2. Wrap

Do this in the transaction right after the publication. First check the cap, the
Publication and the published bytecode with the
[release version check](../../../deployments/README.md#release-version-check).

Call `blast_admin::package_admin::wrap<BLAST_MIGRATORS>(publication,
upgrade_cap)` in one transaction. It consumes the Publication, seals the cap
inside a shared `PackageAdmin<BLAST_MIGRATORS>` and shares
`PackageVersion<BLAST_MIGRATORS>`. From its effects verify that:

- the `UpgradeCap` is wrapped, no longer address-owned, at policy compatible
  (`0`), and the Publication is deleted;
- the version defines no pause bits and nothing is paused;
- the upgrade notice reads 172,800,000 ms (48 hours).

Confirm the sealing transaction on chain before you build, sign or schedule any
upgrade. Record the `PackageAdmin` and `PackageVersion` IDs.

## 3. Configure

Migrators holds no policy and defines no pause bits, so there is nothing to
release here. That is a residual risk to accept at deployment: the package has no
emergency stop of its own. Migration stops with each product's migration pause
bit, and `collect_fees`, `collect_reward`, `settle_and_apply_fee_split`,
`compound_auto_lp` and `buyback_and_burn` with the vault's admin bit, which leaves uncollected fees in
the pool position. `prepare` can be stopped only by advancing this package's
version through a delayed upgrade, whose activation retires every call to the
old bytecode. Package upgrades take `blast_admin::package_admin`'s
`UpgradeAdmin<BLAST_MIGRATORS>` and `CancelAdmin<BLAST_MIGRATORS>` roles, and
buybacks the shared `blast_core::blast_domain::BuybackAdmin`. Blast's LP share
for new sales is each product's own LP-fee policy, sealed into the `Migration`.

## 4. Admit the venues

The venue witnesses are `<migrators>::cetus::Venue` and
`<migrators>::bluefin::Venue`. Each must be admitted in each product that should
offer it, and in the vault:

1. **Products.** With each product's `VenueAdmin`, schedule the venue in its
   venue list (the launchpad's `launch_config`, the presale's
   `creation_policy`) and apply it after its notice, before that product's
   release ([launchpad DEPLOYING](../launchpad/DEPLOYING.md),
   [presale DEPLOYING](../presale/DEPLOYING.md)). A product's `new` rejects a
   ticket from any other venue.
2. **Vault.** With the core `blast_domain::VenueAdmin`, schedule
   `blast_vault_package::schedule_witness<Witness>` on the `VaultRegistry` for
   each venue witness and `blast_vault_package::schedule_terms_witness<Witness>`
   for each product's `PackageWitness` (the terms witness that seals its sales'
   vault terms), and apply each with `apply_witness` or `apply_terms_witness`;
   without them, migration aborts in `blast_vault::vault::new`. Never admit a
   venue as a terms witness or a product as a venue. Removing a venue or a product from its list
   strands every sale that depends on it until it is listed again, even when it was
   the last one; reserve removal for a witness found unsafe. The vault publishes fully paused with a zero
   admission notice and admissions ignore the pause, so admit every witness
   that should start admitted, then schedule and apply a 172,800,000 ms
   (48-hour) notice on each list with `schedule_witness_delay` and
   `apply_witness_delay`, and `schedule_terms_witness_delay` and
   `apply_terms_witness_delay`.
   Only then does `blast_vault_package::unpause` (signed in as
   `UnpauseAdmin<BLAST_VAULT_PACKAGE>`) release the vault. Before it, read back
   each list's applied notice, that no proposal is pending, and that every
   admitted type on both lists is one you meant to admit: anything admitted at
   zero notice passed no public wait. A venue admitted later waits the 48-hour notice.

   Before releasing it, grant `PauseAdmin<BLAST_VAULT_PACKAGE>` as well, and
   record the holder of both roles. Without it nobody can stop the vault's
   fee collection, buybacks, compounding and round publication.

   **Upgrading the live registry from version 1.** It holds only the venue
   list, with both products on it, and that list answers both checks. The
   upgrade and every admission leave it that way: only the `VenueAdmin` call in
   step 3 moves the terms check to the terms-witness list.

   1. In one transaction, the `VenueAdmin` calls
      `blast_vault_package::schedule_terms_witness<Witness>` for
      `blast_fun::blast_fun::PackageWitness` and for
      `blast_presale::blast_presale_package::PackageWitness`, at their original
      package IDs. The first call creates the list with the venue list's
      applied notice.
   2. After the notice, apply both with `apply_terms_witness`, in any order.
      Anyone may apply a ready admission, and applying one alone stops nothing.
      Read back that the `TermsWitnessesKey` field holds the two products.
   3. The `VenueAdmin` calls `use_terms_witness_list`. The list then answers
      alone, so a product missing from it cannot migrate. The call aborts with
      `ENoTermsWitness` (39) while the list holds no admitted witness.
   4. Dry-run a migration of each product. While both products are still on
      the venue list, the `VenueAdmin` can undo step 3 at once with
      `use_venue_list_for_terms`.
   5. The `VenueAdmin` calls `remove_witness` for both products, so neither can
      act as a venue. Then read back that the `witnesses` field holds only the
      two venues. After this step `use_venue_list_for_terms` would stop every
      migration.

   After the terms-witness list is created the two notices are independent:
   raising the venue list's notice later does not raise the terms-witness
   notice, so raise both. `blast_vault_package::unpause` refuses while a
   terms-witness admission is pending; apply or cancel it first.

   To stop one product, remove it from the list that answers the terms check:
   the venue list before step 3, the terms-witness list after it.

## 5. Record and upgrade later

Record the publication, source verification, the IDs above, transaction
digests and the ABI check output. For later upgrades, increment
`constants::version`, schedule the digest with
`UpgradeAdmin<BLAST_MIGRATORS>`, wait the applied notice, authorize, upgrade
natively and call `package_admin::commit_upgrade` in the same PTB. Then call
`blast_migrators::activate_upgrade` in the new package.

Activation requires a compiled version above the stored version, and
the old code keeps serving while a repair waits a whole notice. Run the
[release version check](../../../deployments/README.md#release-version-check)
before scheduling and again before the commit, and stop if it does not pass.

A vault upgrade requires a relink of this package, because the venues call
version-gated vault functions. Commit the vault, then the relinked migrators, and
only then activate both in one transaction: activating the vault alone stops
migration, collection, buybacks and compounding until the relink is active. This package
stays upgradeable: it has no `make_immutable` wrapper, so its package witness
cannot reach `package_admin::make_immutable`. `UpgradeAdmin` can still schedule
that action, but it can never be applied until an upgrade adds the wrapper.
