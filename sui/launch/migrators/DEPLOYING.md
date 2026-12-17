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
Cetus CLMM, Cetus LP Burn and Bluefin Spot revisions this package links to. Then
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
bit and `buyback_and_burn` with the vault's admin bit, but `prepare`,
`collect_fees` and `settle_and_apply_fee_split` can be stopped only by advancing
this package's version through a delayed upgrade, which retires every call
to the old bytecode after the upgrade notice. Package upgrades take `blast_admin::package_admin`'s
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
   each venue witness and `blast_vault_package::schedule_issuer<Issuer>` for
   each product's `PackageWitness` (the issuer of its sales' vault terms), and
   apply each with `apply_witness` or `apply_issuer`; without them, migration
   aborts in `blast_vault::vault::new`. Never admit a venue as an issuer or a
   product as a venue. Removing a venue or a product from its list
   strands every sale that depends on it until it is listed again; reserve that
   for a witness found unsafe. The vault publishes fully paused with a zero
   admission notice and admissions ignore the pause, so admit every witness
   that should start admitted, then schedule and apply a 172,800,000 ms
   (48-hour) notice on each list with `schedule_witness_delay` and
   `apply_witness_delay`, and `schedule_issuer_delay` and `apply_issuer_delay`.
   Only then does `blast_vault_package::unpause` (signed in as
   `UnpauseAdmin<BLAST_VAULT_PACKAGE>`) release the vault. A venue admitted
   later waits the 48-hour notice.

   **Upgrading the live registry from version 1.** It holds one list for both
   roles. As soon as the vault upgrade commits, the `VenueAdmin` calls
   `blast_vault_package::separate_issuers<LaunchpadIssuer, PresaleIssuer>` once,
   with `blast_fun::blast_fun::PackageWitness` and
   `blast_presale::blast_presale_package::PackageWitness` at their original
   package IDs. It needs no notice. Migrations work before and after the call;
   only the role separation waits for it. Then read back that the `witnesses`
   field holds only the two venues and the `IssuersKey` field the two products.

## 5. Record and upgrade later

Record the publication, source verification, the IDs above, transaction
digests and the ABI check output. For later upgrades, increment
`constants::version`, schedule the digest with
`UpgradeAdmin<BLAST_MIGRATORS>`, wait the applied notice, authorize, upgrade
natively and call `package_admin::commit_upgrade_and_advance` in the same PTB.

The commit raises the shared version by one without reading the new bytecode. A
release that compiles any other number closes every venue entry, in the old and
the new code, until a repair waits a whole notice. Run the
[release version check](../../../deployments/README.md#release-version-check)
before scheduling and again before the commit, and stop if it does not pass.

A vault upgrade requires a dependency-only relink of this package in the same
release window, because the venues call version-gated vault functions; script
both as one step. A delayed `UpgradeAdmin` action can instead make the package
immutable, which ends venue relinking for good
([ADR 0088](../../../docs/decisions/0088-reusable-launch-accounting-and-atomic-migration.md)).
