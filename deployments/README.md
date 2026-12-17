# Deployment and release records

Normalized, reviewable deployment records live under
`deployments/sui/mainnet/`. Blast deploys to Sui mainnet only (ADR 0103).
Console output and `latest` pointers are not records.

Every record must contain at least:

- schema version, network/chain ID, environment, and UTC timestamp;
- repository commit, clean/dirty state, compiler and toolchain versions;
- package/contract identifiers and dependency identifiers;
- deployer, transaction digest, status, and the created shared/admin objects,
  including the `Publisher`, `UpgradeCap`/`PackageAdmin`, and
  `PackageVersion` object IDs, and, for `blast_admin`, the singleton `ACL`
  and its `SuperAdminCap`; each `AdminCap` granted with its holder and roles;
- constructor/init parameters and post-deploy verification results;
- for `blast_admin`, the `sourceDigest` printed by
  `scripts/source_digest.sh` in the admin package at the published commit, beside the
  package's `packageId`; its boundary gate refuses a `Published.toml` entry that
  no record carries or whose recorded digest differs from the current source.
  The immutable Boosts core and products packages follow the same rule through
  `sui/defi/boosts/core/scripts/check_published_source.sh`;
- for every owned authority object, its holder and the holder's signer structure:
  key scheme, number of signers and threshold.

Raw simulator or broadcast output stays generated and ignored. Public
normalized records must not contain secrets.

Package-specific procedures are loaded only for the operation being performed.
Blast SUI uses its [deployment](../sui/defi/blast_sui/DEPLOYING.md) and
[upgrade](../sui/defi/blast_sui/UPGRADING.md) runbooks. Other packages record the
same normalized evidence while following their accepted ADRs and verification
scripts.

## Records

The canonical launch stack was published on 2026-11-06 and remains paused:
[`2026-11-06-canonical-launch-stack.json`](sui/mainnet/2026-11-06-canonical-launch-stack.json).
That record owns the package IDs, source verification, genesis objects and
custody at publication. Bootstrap administrators, quote coins, Cetus and Bluefin
admissions, the creator claim signer and 48-hour configurable notices are
confirmed. The record also identifies outstanding release gates; publication is not an
unpause or a completed final audit.

On 2026-11-07, Blast published the immutable
[UpgradeCap manager](sui/mainnet/2026-11-07-upgrade-cap-manager.json) and
enrolled the compatible UpgradeCaps for admin, partners and core. The
[Aftermath DAO presale adapter](sui/mainnet/2026-11-07-aftermath-dao-presale.json)
published separately and enrolled its compatible cap in the same manager
later that day. The manager holds all four caps in its ObjectTable. The Blast
multisig holds the manager's controller. Each upgrade or immutability request
has a fixed 48-hour wait. The vault, launchpad, presale and migrators retain
their own shared PackageAdmins and 48-hour upgrade notices.

The owner deferred making admin, partners, core and vault immutable until
the final audit. Vault also requires its quiet period. Preserve all seven
upgrade authorities until the owner authorizes that step. The earlier partial
launch-stack publication was superseded before any MVR package assignment.

The presale testkit remains at its original version 1 package ID. Its
UpgradeCap was destroyed on 2026-10-30 in
[transaction `7Zky8KcJ…`](https://suiscan.xyz/mainnet/tx/7Zky8KcJHCXpFYsCGuPxifH4fNsAQ7KSWZFuBXvgGCNG).

Records for older retired launch lineages were deleted on 2026-11-05 and remain
in Git history.

The kept records are for still-published packages the fresh stack does not
replace:

- [`2026-09-24-otc-and-vesting.json`](sui/mainnet/2026-09-24-otc-and-vesting.json):
  the immutable OTC and vesting utilities. `blast_core` links the published
  vesting package.
- `2026-09-22-nvda-alpha-boosts*.json` and `assets/`: the Boosts alpha
  deployment, its rehearsal and its metadata updates.
  [`2026-10-14-nvda-alpha-boosts-adapter-upgrade.json`](sui/mainnet/2026-10-14-nvda-alpha-boosts-adapter-upgrade.json)
  records its adapter upgrade and who holds its authorities. This is a test
  deployment built from a dirty checkout and controlled by one key. It is not the
  lineage the current source publishes.

## Fresh launch stack

Planned launch: **Monday, 9 November 2026**.

The stack is the seven packages of ADR 0137 (amended 2026-11-05) plus the
per-coin template and the vendor. The ADR targets immutability for `blast_admin`,
`blast_partners` and `blast_core`; the owner deferred that terminal action for
the current publication until the final audit, as recorded above. `blast_vault`,
`blast_fun`, `blast_presale` and `blast_migrators` publish compatible-upgradeable.

Before publication, set `blast_acl_root` (admin) and `blast_treasury` (core) to
their intended nonzero addresses; each `init` aborts on `0x0`.

### Publish order

A package's manifest binds the IDs of the packages it depends on, so each waits
for those: `blast_partners` needs `blast_admin`; `blast_core` needs both;
`blast_vault`, `blast_fun` and `blast_presale` need `blast_core`;
`blast_migrators` needs `blast_vault`; `launch_ticket_template` needs `blast_fun`;
`presale_coin_template` needs `blast_presale`; the vendor
`blast_aftermath_dao_presale` needs `blast_core` only. The chosen sequence:

1. `blast_admin`
2. `blast_partners`
3. `blast_core`
4. `blast_vault`, `blast_fun` and `blast_presale`, in any order
5. `blast_migrators`
6. `launch_ticket_template`, `presale_coin_template` and the vendor

Each upgradeable package's deployer receives an owned `Publication<OTW>`
pinning the package's `PackageWitness`. In a follow-up transaction,
`blast_admin::package_admin::wrap` consumes it with the package's `UpgradeCap`,
sharing `PackageAdmin<OTW>` and `PackageVersion<OTW>`. The vault and both
products start fully paused; the migrators package defines no pause bits and
starts unpaused.

### Admission while paused

Admissions ignore the pause, and every publication-owned notice starts at zero,
so Blast configures the stack before any release:

1. The vault registry admits, at notice zero, the launchpad's
   `blast_fun::blast_fun::PackageWitness`, the presale's
   `blast_presale::blast_presale_package::PackageWitness`, and the venue
   witnesses `blast_migrators::cetus::Venue` and `blast_migrators::bluefin::Venue`
   (`schedule_witness`, then `apply_witness`). The vendor's venue is never listed
   here: it creates no vault.
2. Each product admits its venues at notice zero: the launchpad's
   `launch_config` lists the two migrators venues, and the presale's
   `creation_policy` lists them and the vendor's `Venue`. Then set fees, Quote
   types, partners, the launchpad claim signer and allocation.
3. Apply or cancel every outstanding zero-notice proposal, then raise every
   notice: the vault's witness notice and each product configuration notice
   (48 hours for this rollout). Raising a notice does not rewrite older
   proposals. The vault's fee-split and Blast-share notices are compiled at
   48 hours and have no setter. `blast_core`'s treasury notice and each
   package's `PackageAdmin` upgrade notice start at 48 hours and need no raise.
4. Unpause the vault (`blast_vault_package::unpause`), then the products
   (`launch_config::unpause`, `creation_policy::unpause`). Each takes the core
   `Treasury` and refuses while one of its notices, or the treasury's, is
   unguarded.

Record the chosen fees, destinations, allowlists and applied-value events,
Publication consumption, sealed custody, every applied notice, proposal state,
pause masks and unpause evidence. Verify approved key custody before the
multisig `UnpauseAdmin` releases selected operations. Later protected changes
wait their operation's applied notice, including while paused; notice
reductions wait the old notice.

### Releases

- A vault upgrade forces a migrators relink in the same window. The venues call
  version-gated vault functions, so after `commit_upgrade_and_advance` on the
  vault, migration and fee collection abort until the relink lands. The relink
  is a normal migrators release: a compatible upgrade that rebinds the vault
  address and bumps `constants::version`. Prepare, review and schedule both
  upgrades together, then execute the vault upgrade and the migrators upgrade
  back to back.
- A migrators (DEX bump), product or vendor release forces no other package to
  relink: products and venues meet only through the `Migration` passed in the
  PTB.
- Every release bumps the package's `constants::version`;
  `commit_upgrade_and_advance` advances the stored version in the same call.
- The shared UpgradeCap manager can destroy an enrolled cap after its
  immutability request matures. The vault uses its own witness and live
  `PackageVersion` to destroy its cap through its PackageAdmin (see
  [Vault immutability](#vault-immutability)).

## Boosts publication

The current source is a fresh lineage. Nothing in the alpha deployment carries
over. Work from a clean checkout of the reviewed commit.

1. **Custody first.** Create the multisig that will hold the authorities and
   disclose its address, signers and threshold. No single key may hold the ACL
   `SuperAdminCap`, an `AdminCap` with the Boosts issuer, risk or shutdown role, or
   upgrade authority, at any time after the first deposit.
2. **Publish the core** with its `publish_immutable.sh`
   ([procedure](../sui/defi/boosts/core/DEPLOYING.md)), then **the products** with
   theirs, after a last check of the tag list. Both consume the `UpgradeCap` in the
   publishing transaction. Burn the products `Publisher`.
3. **Publish the adapter**, then wrap its publication proof and `UpgradeCap` in
   the shared `PackageAdmin`. Its 48-hour notice delays every upgrade. Set
   each production notice before the first deposit and grant `UpgradeAdmin` to the
   multisig only.
4. **Verify.** Compare the bytecode of `blast_admin`, the core, the products and
   the adapter with the clean checkout, using `sui client verify-source`. Record
   each `sourceDigest`, commit and transaction digest.
5. **Calibrate before issuing.** Run
   `node sui/defi/boosts/core/scripts/calibrate_mint_minimum.mjs` on the product's
   live lot, band, policy and expected supply. Use the `min_order_lots` it selects:
   65 for the recorded NVDA profile, never a hand-picked value. The activation tool
   checks the profile. The core refuses a minimum below two lots, and a mint
   that ends outside the leverage band fails, but neither finds the right
   minimum for you.
6. **Choose the remaining terms knowing their limits.** `max_confidence_bps` has
   no effect on Aftermath, whose feeds publish no interval: base and collateral
   prices carry no uncertainty bound from us. The order cap should cover at least a
   normal redemption. Minimum-size holder orders work at any cap, larger ones do
   not.
7. **Rehearse** a mint, a redemption out of profit in both directions, a rebalance,
   an exit that leaves dust followed by the 48-hour closure, and an upgrade.

### Boosts monitoring

- `CheckpointDrifted`: the venue changed the position or its lot size and priced
  operations stop until it is reconciled. Alert on it. After a lot change, a
  forced reduction, or both, read the venue history and have RiskAdmin call
  `operations::rebaseline` promptly. Keep the digest of the reviewed
  checkpoints, the movement cap and the funding settled before the reduction
  with the review. A wrong or missing funding value books the smallest amount
  the rates allow, so state it when the history shows it.
- `ClosureNoticeStarted`: anyone can close the vault for good 48 hours after it
  unless the size lock ends first. A mint that restores the minimum emits
  `ClosureNoticeCleared`.
- `redemption_exceeds_releasable` failures: the vault is above its hard cap, at a
  loss, or the order cap is too small to free the payout. Rebalance, review the
  cap, or run `realize_profit`.

## Boosts adapter upgrades

The governance source uses the launchpad's admin, core and partners packages.
It needs a fresh Boosts core and adapter lineage. The old core's publication
record identifies the historical immutable code. Before publishing, verify that the
adapter links to the fresh Boosts core and that both packages resolve to the
intended launchpad governance and other mainnet dependencies for that release.
Record the verified package IDs with the release evidence.

1. Wrap the adapter's single publication proof and original native UpgradeCap
   through the shared admin package. Record the typed PackageAdmin and PackageVersion.
   Check the live Blast ACL grants and treasury destination before releasing deposits.
2. For an upgrade, compile the successor with the active Protocol generation plus one.
   Schedule its exact digest through the shared PackageAdmin. Once ready, the
   scoped UpgradeAdmin authorizes the digest, upgrades, and calls
   `commit_upgrade_and_advance` with the receipt and PackageVersion. The
   native count advances while the active Protocol generation stays the same.
3. From the newly installed package ID, in a **second transaction**, sign in
   again and call `package_admin::activate_upgrade(protocol, witness)`. It checks
   its own compiled version; no caller supplies a version number. Failure leaves
   the old version usable. Publish a corrected successor through the same
   repair path and retry; native and operational counts can diverge.
4. Record both transaction digests, original and installed package IDs, exact
   source/toolchain/digest, dependencies, native count, version,
   custody/Protocol IDs, UpgradeCommitted and GenerationActivated events,
   and before/after checks of old rejection, new operations and required exits.
   Direct callers and dependent packages to the reviewed activated release.

Activation verifies a consecutive version, not arbitrary code health or unique
latest-package identity. Rehearse the successor and all exit/dependent routes
before activation. A retained, unactivated candidate sharing the same operational
version remains callable; administrators must not activate an unintended
candidate. Live ACL revocation still removes repair authority, including in old
packages. Replacing governance must explicitly retire that role.
Activate only the package ID reviewed for the current cutover and record all
superseded candidate IDs: a rejected candidate compiled ahead of the active
version can become activatable after a later cutover.

Schedule immutability and wait its notice before calling `make_immutable`. Keep its current-version
check; verify intended release, dependencies and exits before burning the cap.
It checks a version match only and does not prove that no upgrade is pending or
that the latest installed code is correct. No later repair is possible once the
cap is destroyed.

## Vault immutability

The vault ships upgradeable and is made immutable after its audit and a quiet
period (#195). Schedule it with `package_admin::schedule_make_immutable` under
`UpgradeAdmin<BLAST_VAULT_PACKAGE>`, wait the applied upgrade notice, then call
`blast_vault_package::make_immutable` from the current vault package. It checks
the live version before the generic administration checks the vault's package
witness, consumes the action and destroys the cap. Before you execute it, record
the installed package ID and digest, and verify the migrators' relink against
that exact vault. Nothing can be repaired afterwards.

## Imported utility records

The September 2026 OTC and vesting record retains its original repository URL
and commit IDs as provenance. Their full Git history is imported here; see
[utility verification](../docs/utilities.md). Consolidation does not publish,
upgrade, or replace an on-chain package.
