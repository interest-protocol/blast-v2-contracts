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
  `scripts/source_digest.sh` in the admin package at the published commit, and the
  `codeDigest` printed by `scripts/source_digest.sh --code`, beside the package's
  `packageId`; its boundary gate refuses a `Published.toml` entry that no record
  carries or whose recorded digests both differ from the current source. The
  `codeDigest` ignores whole-line comments, so a wrong comment can be corrected
  while the deployed bytecode stays bound.

Raw simulator or broadcast output stays generated and ignored. Public
normalized records must not contain secrets.

Package-specific procedures are loaded only for the operation being performed.
Blast SUI uses its [deployment](../sui/defi/blast_sui/DEPLOYING.md) and
[upgrade](../sui/defi/blast_sui/UPGRADING.md) runbooks. Other packages record the
same normalized evidence while following their accepted ADRs and verification
scripts.

## Records

The canonical launch stack was published on 2026-11-06, paused. A mainnet read on
2026-12-17 found the vault, launchpad, presale and migrators unpaused:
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

- [`2026-09-24-vesting.json`](sui/mainnet/2026-09-24-vesting.json):
  the immutable vesting utility. `blast_core` links the published
  vesting package.
- `2026-09-22-nvda-alpha-boosts*.json` and `assets/`: the Boosts alpha
  deployment, its rehearsal and its metadata updates.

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

1. The vault registry keeps two lists, each at notice zero. The issuer list admits the
   launchpad's `blast_fun::blast_fun::PackageWitness` and the presale's
   `blast_presale::blast_presale_package::PackageWitness` (`schedule_issuer`, then
   `apply_issuer`). The venue list admits `blast_migrators::cetus::Venue` and
   `blast_migrators::bluefin::Venue` (`schedule_witness`, then `apply_witness`). The vendor's venue is never listed
   here: it creates no vault.
2. Each product admits its venues at notice zero: the launchpad's
   `launch_config` lists the two migrators venues, and the presale's
   `creation_policy` lists them and the vendor's `Venue`. Then set fees, Quote
   types, partners, the launchpad claim signer and allocation.
3. Apply or cancel every outstanding zero-notice proposal, then raise every
   notice: the vault's venue and issuer notices and each product configuration notice
   (48 hours for this rollout). Raising a notice does not rewrite older
   proposals. The vault's fee-split and Blast-share notices are compiled at
   48 hours and have no setter. `blast_core`'s treasury notice and each
   package's `PackageAdmin` upgrade notice start at 48 hours and need no raise.
4. Unpause the vault (`blast_vault_package::unpause`), then the products
   (`launch_config::unpause`, `creation_policy::reopen`, which also clears the presale's
   migration bit). Each takes the core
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
  address and bumps `constants::version`. Its digest covers the new vault's
  package ID, which exists only after the vault upgrade executes. To execute both
  back to back, fix that ID in advance and schedule both together; see
  [Closing the gap between vault and migrators](#closing-the-gap-between-vault-and-migrators).
- A migrators (DEX bump), product or vendor release forces no other package to
  relink: products and venues meet only through the `Migration` passed in the
  PTB.
- Every release bumps the package's `constants::version`;
  `commit_upgrade_and_advance` advances the stored version in the same call and
  never reads the new bytecode. Run the [release version check](#release-version-check)
  before and after scheduling.
- The shared UpgradeCap manager can destroy an enrolled cap after its
  immutability request matures. The vault uses its own witness and live
  `PackageVersion` to destroy its cap through its PackageAdmin (see
  [Vault immutability](#vault-immutability)).

## Upgrading the live launch stack

This is the order for releasing the audited partners, core, vault, launchpad, presale and
migrators over the 2026-11-06 publication. `blast_admin` stays at its published version: no step
upgrades it. State below was read from mainnet on 2026-12-17; read it again before each step.

- Every package is at native version 1. Vault, launchpad, presale and migrators have a live counter
  of 1, nothing paused, a 48-hour notice, and no pending action.
- No admin cap holds `UpgradeAdmin` or `CancelAdmin` for those four packages, so nobody can
  schedule their upgrades yet.
- The UpgradeCap manager holds the partners, core, admin and vendor caps. Only its ManagerCap, at the
  Blast multisig, requests or cancels, so these upgrades have no independent veto.

### Why the order is fixed

A package calls the exact dependency version it was built against, and its upgrade digest covers
those package IDs. Sui's digest hashes each module with each dependency ID, so a release cannot be
scheduled before the IDs it links are known, and an upgrade's package ID is known only once its
transaction is fixed. Each group below therefore starts its 48 hours after the previous one commits,
except where the next section fixes an ID in advance.

| Step | Upgrade | Authority and notice | Must link | Breaks until a later step |
| --- | --- | --- | --- | --- |
| 0 | none: grant roles | root (`SuperAdminCap`), immediate | none | nothing |
| 1 | `blast_partners` | ManagerCap, 48 hours fixed, then anyone executes | admin | nothing: consumers keep calling partners version 1 |
| 2 | `blast_core` | ManagerCap, 48 hours fixed, then anyone executes | admin, partners from step 1, vesting | nothing: core has no version gate, and products keep calling core version 1 |
| 3 | `blast_fun`, `blast_presale`, in any order | each PackageAdmin: `UpgradeAdmin<OTW>`, 48 hours | admin, partners from step 1, core from step 2, vesting | clients that still call the old package ID: every gated call aborts with `EVersionMismatch` (9) |
| 4 | `blast_vault` | its PackageAdmin: `UpgradeAdmin<OTW>`, 48 hours | admin, partners from step 1, core from step 2, vesting | migrators version 1: migration, fee collection, fee-split application, buyback and auto-LP abort until step 5 |
| 5 | `blast_migrators` | its PackageAdmin: `UpgradeAdmin<OTW>`, 48 hours | admin, partners from step 1, core from step 2, vesting, **vault from step 4**, the reviewed Cetus and Bluefin versions | closes the gap from step 4 |
| 6 | vendor `blast_aftermath_dao_presale`, only if its source changed | ManagerCap, 48 hours fixed | admin, partners from step 1, core from step 2 | nothing |

Boosts also links partners, core and admin. Publish its fresh adapter after step 2, so it binds the
new partners and core IDs. Published earlier, it would keep calling version 1 of both until its own
next upgrade. Nothing in this stack depends on Boosts.

The OTC package (`sui/utilities/otc`, ADR 0145) links core and admin, and partners and vesting through
core. It reads core's `Treasury` for the fee destination and takes the core `FeeAdmin` and
`ListingAdmin` roles. The repository holds no publication record for it. Publish it after step 2 as well,
so it binds the new core. A copy that binds core version 1 keeps working through every step, because core
keeps its original types and has no version gate; it moves to the new core only with its own upgrade.
Two things differ from the launch packages. Its UpgradeCap goes straight to the Blast multisig, with no
notice and no veto. Its shared `Policy` holds its own generation instead of a `PackageVersion`, so an OTC
release that changes its compiled generation needs its own transition call, or creation, fills and
settings abort; makers can still cancel.

### Steps

0. **Grant the missing roles.** Root grants `blast_admin::package_admin::UpgradeAdmin<OTW>` for each
   of the four packages to an admin cap held by the release signers, and `CancelAdmin<OTW>` to a cap
   held by a *different* signer set, so a scheduled upgrade has an independent veto. The OTW types
   are `blast_vault_package::BLAST_VAULT_PACKAGE`, `blast_fun::BLAST_FUN`,
   `blast_presale_package::BLAST_PRESALE_PACKAGE` and `blast_migrators::BLAST_MIGRATORS`, each under
   its original package ID. Check `ACL.admins` afterwards. Grants take effect at once, so confirm each
   holder first (see [Moving an authority](#moving-an-authority)).
1. **Partners.** Build, and call `blast_upgrade_cap_manager::request_upgrade` with its UpgradeCap ID
   and the exact digest. After 48 hours execute `authorize_upgrade`, the native upgrade and
   `commit_upgrade` in one transaction. Put the new ID in `published-at` of
   `sui/launch/partners/Published.toml`, keep `original-id`, and commit it. Then point the admin
   console, the SDK and every script at the new partners package ID: version 1 of `register` and
   `schedule_cap` stays callable and skips the cap confirmation. In the new package both
   are deprecated and always abort, so first switch their callers to `register_with_holder` and
   `nominate_cap`. The three live partners need no
   migration. Check that each one's share, recipient and cap read the same as before, and that
   `cap_nomination` exists in the new package.
2. **Core.** Rebuild core against the committed partners ID, and repeat the same manager steps. Check
   that the build links the partners ID from step 1. Update its `Published.toml`.
3. **Launchpad and presale.** Rebuild both, run the release version check, and schedule each digest.
   Prepare the client release that calls the new IDs, to go live with the commits. After the notice, one transaction signs in, calls `authorize_upgrade`, upgrades, and calls
   `commit_upgrade_and_advance`.
4. **Vault, and 5. migrators.** Schedule both as described below. Pause the migration bit of the
   launchpad and the presale with `PauseAdmin` just before the vault commit, so nobody prepares a
   migration that cannot finish. Commit the vault, then the migrators, then switch clients to both new
   IDs and clear the migration bits with `UnpauseAdmin`: `launch_config::unpause` for the launchpad,
   `creation_policy::reopen` for the presale, whose `unpause` refuses that bit. The migrators have no
   pause bit of their own.
   An aborted migration reverts whole: the launch or sale stays as it was.

6. **Settings the new code needs.** None of them blocks a migration while it waits.
   - Right after the vault commit, `VenueAdmin` calls `blast_vault_package::separate_issuers` with the
     launchpad's and the presale's `PackageWitness` types. Until then the first release's single list
     answers for both roles.
   - After the presale commit, `VenueAdmin` calls `creation_policy::set_venue_creates_vault` with `false`
     for the Aftermath vendor's `Venue`. Its sale flow then leaves out `set_fee_split` and `set_partner`.
   - The rewards backend switches to `schedule_proven_round` and its sum tree with the vault commit. A
     round scheduled but not published before it must be scheduled again; published rounds keep paying.
   - Clients prove an allowlist with `prove_allowlist` before `share`, and `ListingAdmin` admits a
     launchpad Quote with `allow_quote`. Check once that every Quote admitted earlier has a symbol of at
     most 32 bytes.
   - Anyone may then call `launch::dispose_pending_burn` on launches with sell-burn waiting, and
     `blast_presale::retire_cancelled_supply` on cancelled presales.

Steps 3 to 5 can share one notice. They change nothing for each other except vault before migrators.
With the IDs of steps 1 and 2 taken as they commit, the whole release takes three notices, six days.
Fixing the partners and core IDs in advance the same way would shorten it, but each ID that does not come
true invalidates every digest built on it, and nothing breaks while those two wait.

### Closing the gap between vault and migrators

Scheduling the migrators only after the vault commits would stop migrations and fee collection for
the full 48 hours. Fix the vault's next package ID instead:

1. Reserve an AdminCap with `UpgradeAdmin` for the vault and a gas coin, at the sending address, for
   this one transaction. Any other use changes their object versions and the ID.
2. Once the vault digest is scheduled, build the vault's complete upgrade transaction with that cap and
   coin, no expiration, and a gas price with headroom over the reference price. Keep its exact bytes
   and do not sign yet. A package ID follows from the transaction digest alone:
   `python3 scripts/check_release_version.py package-id <transaction digest>` prints it. The package must be
   the first object the transaction creates, so create nothing before the upgrade command. Before the
   notice ends a dry run stops at `authorize_upgrade`; run one once the notice has passed, and compare.
3. Compute the migrators digest with that ID and schedule it:
   `python3 scripts/check_release_version.py upgrade migrators --relink <live vault ID>=<next vault ID>`.
4. When both notices have passed, sign and execute the stored vault bytes. Confirm the created package ID
   is the predicted one, commit it to the vault's `Published.toml`, and run
   `check_release_version.py upgrade migrators --scheduled`, which rebuilds against the live vault and
   compares the digest. Then execute the migrators upgrade.

If the stored transaction can no longer execute, do not commit the vault with another one: its ID
would differ and the migrators digest would be useless. Build a new transaction, reschedule the
migrators against its ID, and wait its notice with the vault still at its old version.

### After each commit

- Run `sui client verify-source` on the new package, and read its linkage: every Blast dependency must
  be the ID this release intended.
- Read the PackageVersion: it must equal the version the new bytecode compiles.
- Call one gated function through the new ID and one through the old: the first succeeds, the second
  aborts with code 9.
- Record the digest, transaction, package ID, linkage and counter in a new deployment record.

## Release version check

`commit_upgrade_and_advance` adds one to the shared counter without reading the bytecode it commits,
and `wrap` starts the counter at 1. Every gated call compares that counter with the
`constants::version!()` compiled into it. A release that compiles the wrong number closes every gated
call in the old and the new bytecode, exits included, until a repair waits the whole notice. Nothing
on chain can refuse it, so the release does:

```
python3 scripts/check_release_version.py upgrade <package>               # before scheduling
python3 scripts/check_release_version.py upgrade <package> --scheduled   # after scheduling, and again before the commit
python3 scripts/check_release_version.py publish <package>               # before a fresh publish
python3 scripts/check_release_version.py wrap <package> --package-id <id> --upgrade-cap <id> --publication <id>
```

`<package>` is `launchpad`, `presale`, `vault`, `migrators` or `blast_sui`. The script builds the
checked-out source, reads the constant at every version gate of the bytecode, and reads the live
counter from mainnet. It sends nothing. Use Python 3.11+ and the pinned Sui CLI.

- **No pass, no schedule.** Whoever schedules, and whoever holds the veto, each run it on the reviewed
  commit. A veto holder who sees a failure cancels.
- **Run it again before the commit.** Another upgrade that landed meanwhile moved the counter.
- **Schedule the digest it prints**, and compare the dependency IDs it prints with the step's table.
- **A fresh publication compiles version 1.** The launch packages compile 2 today, for the upgrade of the
  live lineage. Set them to 1 before publishing a new lineage.
- **Repair rule.** A repair compiles the *next* value of the live counter, not the value the broken
  release missed. If a release that still compiled 1 moved the counter from 1 to 2, a repair compiling 2
  commits at 3 and stays closed; the repair must compile 3. The script applies this rule, since it
  always asks for the live counter plus one. Schedule the repair at once: the upgrade calls are not
  version-gated, but the repair waits the full notice.

OTC and the Boosts adapter are not covered. OTC keeps its own generation, as described above. The adapter
activates a new generation in a separate call that checks its own
compiled value, so a wrong build leaves the old version serving.

## Moving an authority

Three transfers take effect in one step, with no acceptance by the recipient:
`blast_upgrade_cap_manager::transfer_cap` for the ManagerCap, a transfer of an `AdminCap`, and
`blast_acl::grant_admin`, which sends a new one. A ManagerCap sent to a wrong address is lost for good,
and with it every upgrade, cancellation and immutability request for admin, partners, core and the
vendor. Only root is handed over in two steps.

1. **Prove the recipient first.** Agree the address over a second channel. Have the recipient sign a fresh
   challenge with it, or send a small transaction from it that you can read on chain. For a multisig,
   collect the threshold of signatures, not one member's.
2. **Copy the address from that proof**, never from a chat message, and have a second signer compare every
   character in the transaction to be signed.
3. **Dry-run the transfer** and read the new owner in its effects. Then execute, and read the object's owner
   on chain before you revoke or retire anything.
4. **Move an AdminCap by replacing it.** Grant a new cap to the proven address, grant its roles, have the
   holder sign in once, then revoke the old one. A wrong grant can be revoked; a wrong transfer cannot be
   called back, though root can still revoke the cap.
5. **Never freeze, share or wrap an AdminCap.** It has `store`, and `sign_in` checks the cap, not the sender.
   Anyone could pass a frozen cap and use every role it holds. If it happens, root revokes the cap at once.
6. **Keep the root cap in a multisig**, separate from the signers who hold day-to-day roles. Root grants any
   role immediately, and nothing recovers a lost root. Where the ManagerCap and root sit at one address, as
   on mainnet today, that address is one point of failure for both; prefer separate multisigs.

## Before wrapping a package

`wrap` is one-way: it seals the UpgradeCap and the Publisher for good. It checks the cap's package and its
version, not its policy, and it cannot check the witness.

1. Run `check_release_version.py wrap`. It refuses a narrowed cap, a used cap, a foreign publication, or
   published bytecode that does not compile version 1.
2. Confirm in the source that the package itself constructs the `PackageWitness` the Publication names. A
   witness nobody can construct means the package can never be unpaused, use its Publisher, or be made
   immutable.
3. Wrap in the transaction right after publication. Do not upgrade the raw cap first.

## After making a package immutable

Never schedule or apply an upgrade-delay change for that package again. The scheduler still accepts one
after its cap is destroyed, and while a zero delay is applied every `unpause` aborts, so a paused package
would stay paused. Before destroying the cap, confirm the applied notice is nonzero and no delay change is
pending. Destroy it, then revoke `UpgradeAdmin` for that package from every cap.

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

The September 2026 vesting record retains its original repository URL
and commit IDs as provenance. Their full Git history is imported here; see
[utility verification](../docs/utilities.md). Consolidation does not publish,
upgrade, or replace an on-chain package.

## Release checks for shared administration consumers

- Before granting roles, verify control of the live ACL root with a signed
  challenge from the intended multisig. Verify the recipient before transfer.
  Loss of the live root has no independent replacement path. Record separately
  controlled upgrade and veto grants.
- Verify that the package witness can be constructed by the consumer after
  initialization. Check the native cap's package, initial version and compatible
  policy before wrapping. Keep a nonzero upgrade notice and confirm no pending
  reduction before releasing deposits or retiring authority.
- Run the [release version check](#release-version-check) on the exact release
  source. Disclose the controlling multisigs and upgrade notice before issuance.
- When destroying a managed cap, revoke the corresponding upgrade grant and
  test pause release. Keep the delay guarded even after destruction. The shared
  scheduler can still accept delay changes for a capless slot.
- Agree the cap ID, the address that holds it and the payout destination with
  the partner company over a trusted channel before nominating. Its
  `confirm_cap` then proves the cap. Check the applied cap, the recipient and
  the share before product admission, and confirm that the payout address can
  sign, or is an object whose module calls `receive_credit`.
- Before scheduling or applying a treasury destination, obtain proof of signing
  control over the exact address and network. Check it again before withdrawal.
  The new address must first sign `blast_treasury::accept_destination`. Core has no
  version gate, so version 1 of `schedule_destination` stays callable and skips that
  step: schedule only through the new core package ID.

## Release checks for the proposed launch recovery changes

1. Keep the published ACL and upgrade manager. Verify the existing role grants.
   Reconcile the live native UpgradeCaps, pending digests, operational versions,
   pause masks and dependency IDs against the records before scheduling anything.
   Reject any artifact whose guarded version will differ from the committed version
   after the upgrade; `check_release_version.py` does this. Rebuild and re-review if
   another upgrade lands first.
2. For a fresh publication start with version one. Keep the publisher under approved
   custody. Wrap the pristine cap immediately with its matching Publication.
   Verify the shared admin, version and native cap ID before admission. Do not upgrade
   a raw cap between publishing and wrapping. Quarantine a mismatched lineage.
3. For an existing lineage follow [the live upgrade order](#upgrading-the-live-launch-stack):
   partners, core, then the products, vault and migrators. Recheck all package
   versions and active linkage before unpausing. Keep original type addresses.
   Never reuse pre-review upgrade bytes or a pending digest built for earlier code.
4. Require the fork checks in [ADR 0143](../docs/decisions/0143-launch-recovery-and-payouts.md).
   Confirm client discovery and redemption of credits. Verify live Quote assets,
   partner cap IDs, controlled recipient addresses and witness roles. Prepare and
   consume a venue ticket atomically.
5. Revalidate any previously listed presale Quote before activation. Delist invalid
   entries and update admin clients to pass the matching Currency to `allow_quote`.
   Confirm there are no abandoned legacy reservations. A missing pair marker
   blocks ticket reissue and leaves normal migration unchanged.
6. Before partner registration or a cap nomination run
   `python3 scripts/check_partner_cap.py <cap_id> <expected_owner>` with Python 3.11+
   using the managing address agreed independently with the partner, and pass that
   address as the holder. Call the upgraded partners package ID; version 1 binds a cap
   without confirmation. The holder then calls `confirm_cap`. The script reads mainnet
   and rejects wrapped caps. Recheck ownership before applying a replacement, since a
   cap can move after its confirmation.
