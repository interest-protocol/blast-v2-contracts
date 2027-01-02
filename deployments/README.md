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
  and its `SuperAdminCap`; each `AdminCap` or `RestrictedAdminCap` granted with its holder and roles;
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
launch-stack upgrade authorities until the owner authorizes that step. The earlier partial
launch-stack publication was superseded before any MVR package assignment.

On 2026-12-17, Blast published the on-chain managed orders package
[`blast_orders`](sui/mainnet/2026-12-17-orders.json) and wrapped its
compatible UpgradeCap in a shared `PackageAdmin` with a 48-hour upgrade notice.
It remains fully paused until the multisig grants the `OrderKeeper` and
`UnpauseAdmin<BLAST_ORDERS>` roles and unpauses it.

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

1. The vault registry keeps two lists, each at notice zero. The terms-witness list admits the
   launchpad's `blast_fun::blast_fun::PackageWitness` and the presale's
   `blast_presale::blast_presale_package::PackageWitness` (`schedule_terms_witness`, then
   `apply_terms_witness`). The venue list admits `blast_migrators::cetus::Venue` and
   `blast_migrators::bluefin::Venue` (`schedule_witness`, then `apply_witness`). The vendor's venue is never listed
   here: it creates no vault.
2. Each product admits its venues at notice zero: the launchpad's
   `launch_config` lists the two migrators venues, and the presale's
   `creation_policy` lists them and the vendor's `Venue`. Then set fees, Quote
   types, partners, the launchpad claim signer and allocation.
3. Apply or cancel every outstanding zero-notice proposal, then raise every
   notice: the vault's venue and terms-witness notices and each product configuration notice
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

- A vault activation needs a migrators release that links the new vault, activated in the same
  transaction: the venues call version-gated vault functions, so migrators that link the old vault
  abort once the vault activates. The migrators digest covers the new vault's package ID, so commit the
  vault first and leave it inactive. Nothing is closed while the migrators wait their notice.
- A migrators (DEX bump), product or vendor release forces no other package to
  relink: products and venues meet only through the `Migration` passed in the
  PTB.
- Every release bumps the package's `constants::version`. `commit_upgrade` installs it without moving
  the stored version. The new bytecode then calls `activate_upgrade` with its own compiled version,
  which must exceed the stored version. Run the [release version check](#release-version-check) before
  and after scheduling.
- The shared UpgradeCap manager can destroy an enrolled cap after its
  immutability request matures. The vault uses its own witness and live
  `PackageVersion` to destroy its cap through its PackageAdmin (see
  [Vault immutability](#vault-immutability)).

## Upgrading the live launch stack

This is the order for releasing the audited admin, partners, core, vault, launchpad, presale and
migrators over the 2026-11-06 publication. State below was read from mainnet on 2026-12-17; read it
again before each step.

- Every package is at native version 1. Vault, launchpad, presale and migrators have a live counter
  of 1, nothing paused, a 48-hour notice, and no pending action.
- No admin cap holds `UpgradeAdmin` for those four packages, so nobody can schedule their upgrades
  yet. Only root can grant it: the `SuperAdminCap` sits at the Blast multisig, whose four keys weigh
  2, 1, 1 and 1 against a threshold of 3.
- Since 2026-12-18 one admin cap, `0xaf337323…4387c`, holds every cancel role: the shared
  `blast_domain::CancelAdmin` and `package_admin::CancelAdmin<OTW>` for those four packages and for
  orders. It is owned by `0xed7ba911…0f92`, a single-key address outside the multisig
  ([record](sui/mainnet/proposals/2026-12-cancel-admin/README.md)). It can only cancel. If the key is
  lost there is no veto until root grants the roles again; if it is stolen it can cancel waiting
  changes until root revokes the cap.
- No admin cap holds the launchpad's `CreatorAdmin`, which can reissue any launch's creator caps after
  their notice. Grant it only to a cap held by the Blast multisig, never to a single key.
- The veto does not bind root, which can withdraw a cancel role at once. The launchpad and presale
  upgrade authority is also permanent, because neither package can be made immutable, so their users
  trust the multisig for as long as they hold funds there.
- The UpgradeCap manager holds the partners, core, admin and vendor caps. Only its ManagerCap, at the
  Blast multisig, requests or cancels, so these upgrades have no independent veto.

### Why the order is fixed

A package calls the exact dependency version it was built against, and its upgrade digest covers
those package IDs. Sui's digest hashes each module with each dependency ID, so a release cannot be
scheduled before the IDs it links are known, and an upgrade's package ID is known only once its
transaction is fixed. Each group below therefore starts its 48 hours after the previous one commits,
except where the optional section below fixes an ID in advance. Nothing closes while a later group waits: a
committed product keeps serving its old version until step 6.

| Step | Upgrade | Authority and notice | Must link | Breaks until a later step |
| --- | --- | --- | --- | --- |
| 0 | none: grant roles | root (`SuperAdminCap`), immediate | none | nothing |
| 1 | `blast_admin` | ManagerCap, 48 hours fixed, then anyone executes | none | nothing: every package keeps calling admin version 1 |
| 2 | `blast_partners` | ManagerCap, 48 hours fixed, then anyone executes | admin from step 1 | nothing: consumers keep calling partners version 1 |
| 3 | `blast_core` | ManagerCap, 48 hours fixed, then anyone executes | admin from step 1, partners from step 2, vesting | nothing: core has no version gate, and products keep calling core version 1 |
| 4 | `blast_fun`, `blast_presale`, `blast_vault`, in any order | each PackageAdmin: `UpgradeAdmin<OTW>`, 48 hours | admin from step 1, partners from step 2, core from step 3, vesting | nothing: committed, not active |
| 5 | `blast_migrators` | its PackageAdmin: `UpgradeAdmin<OTW>`, 48 hours | the same as step 4, **vault from step 4**, the reviewed Cetus and Bluefin versions | nothing: committed, not active |
| 6 | activate steps 4 and 5 in one transaction | `UpgradeAdmin<OTW>` of each, immediate | none | clients that still call an old package ID: every gated call aborts with `EVersionMismatch` (9) |
| 7 | vendor `blast_aftermath_dao_presale`, only if its source changed | ManagerCap, 48 hours fixed | admin from step 1, partners from step 2, core from step 3 | nothing |

Boosts also links partners, core and admin. Publish its fresh adapter after step 3, so it binds the
new admin, partners and core IDs. Published earlier, it would keep calling version 1 of them until its
own next upgrade. Nothing in this stack depends on Boosts.

The OTC package (`sui/utilities/otc`, ADR 0145) links core and admin, and partners and vesting through
core. It reads core's `Treasury` for the fee destination and takes the core `FeeAdmin` and
`ListingAdmin` roles. The repository holds no publication record for it. Publish it after step 3 as well,
so it binds the new core. A copy that binds core version 1 keeps working through every step, because core
keeps its original types and has no version gate; it moves to the new core only with its own upgrade.
Two things differ from the launch packages. Its UpgradeCap goes straight to the Blast multisig, with no
notice and no veto. Its shared `Policy` holds its own generation instead of a `PackageVersion`, so an OTC
release that changes its compiled generation needs its own transition call, or creation, fills and
settings abort; makers can still cancel.

The managed orders package (`sui/utilities/orders`, ADR 0146,
[published on 2026-12-17](sui/mainnet/2026-12-17-orders.json)) links admin and core, and partners and
vesting through core. Its version 1 keeps working through every step, because it keeps calling version 1
of admin and core, which have no version gate, and nothing in this stack depends on it. Its source
compiles version 2 and adds `blast_orders::blast_orders::activate_upgrade`, which its next upgrade needs
to move its version through the new admin. Upgrade it at any time after step 3, so it binds the new
admin and core. Root first grants `UpgradeAdmin<BLAST_ORDERS>` and `CancelAdmin<BLAST_ORDERS>`, as in
step 0. Run the release version check, schedule the digest on its own PackageAdmin, wait its 48-hour
notice and commit with `commit_upgrade`. Then call `activate_upgrade` in the new package, apart from
step 6, and point the keeper and clients at the new ID: gated calls through the old one abort from then
on.

### Steps

0. **Grant the missing roles.** Root grants `blast_admin::package_admin::UpgradeAdmin<OTW>` for each
   of the four packages to an admin cap held by the release signers. `CancelAdmin<OTW>` is already
   granted, to the separate cap named above; confirm it is still held apart from the release signers,
   so a scheduled upgrade has an independent veto. Moving the cancel roles to a threshold signer set
   needs only a root grant and a revocation. The OTW types
   are `blast_vault_package::BLAST_VAULT_PACKAGE`, `blast_fun::BLAST_FUN`,
   `blast_presale_package::BLAST_PRESALE_PACKAGE` and `blast_migrators::BLAST_MIGRATORS`, each under
   its original package ID. Confirm in `ACL.admins` that a live cap holds `PauseAdmin<OTW>` and
   `UnpauseAdmin<OTW>` for the vault, launchpad and presale, grant what is missing, and record each
   holder. Do not grant `blast_core::blast_domain::AutoLpAdmin` before step 6: a first-release compound
   on a Bluefin vault would raise that vault's auto-LP cap for good. Check `ACL.admins` afterwards. Grants
   take effect at once, so confirm each holder first (see [Moving an authority](#moving-an-authority)).
1. **Admin.** Build, and call `blast_upgrade_cap_manager::request_upgrade` with its UpgradeCap ID and the
   exact digest. After 48 hours execute `authorize_upgrade`, the native upgrade and `commit_upgrade` in
   one transaction. Put the new ID in `published-at` of `sui/governance/admin/Published.toml`, keep
   `original-id`, and record its source digest. The ACL, roles, caps and package administrations are
   unchanged. From here, call `package_admin` at the new ID for every upgrade. Version 1's
   `commit_upgrade_and_advance` stays callable and still moves the version with no check, so never build a
   transaction with it; in the new package it is deprecated and always aborts.
2. **Partners.** Rebuild against the committed admin ID and repeat the same manager steps. Put the new ID
   in `published-at` of `sui/launch/partners/Published.toml`, keep `original-id`, and commit it. Then point the admin
   console, the SDK and every script at the new partners package ID: version 1 of `register` and
   `schedule_cap` stays callable and skips the cap confirmation. In the new package both
   are deprecated and always abort, so first switch their callers to `register_with_holder` and
   `nominate_cap`. The three live partners need no
   migration. Check that each one's share, recipient and cap read the same as before, and that
   `cap_nomination` exists in the new package.
3. **Core.** Rebuild core against the committed partners ID, and repeat the same manager steps. Check
   that the build links the admin and partners IDs from steps 1 and 2. Update its `Published.toml`.
4. **Launchpad, presale and vault.** Rebuild each, run the release version check, and schedule each digest.
   After the notice, one transaction per package signs in, calls `authorize_upgrade`, upgrades, and calls
   `commit_upgrade`. Do not activate yet. Put the vault's new ID in its `Published.toml`.
5. **Migrators.** Rebuild against the committed vault, run the release version check, schedule, and commit
   the same way.
6. **Activate.** Prepare the client release that calls the new IDs, of admin too: Sui can refuse a
   transaction that mixes two versions of one package with `InvalidLinkage`. Then, in one transaction,
   sign in as each `UpgradeAdmin<OTW>` and call `activate_upgrade` in each new package:
   `blast_fun::blast_fun`, `blast_presale::blast_presale_package`, `blast_vault::blast_vault_package` and
   `blast_migrators::blast_migrators`. All four switch together or none does, so no migration or fee
   collection meets a half-upgraded stack. If one aborts with `EVersionNotHigher` (27), its compiled version
   is equal to or lower than the stored version. The old versions keep serving. Schedule a repair with
   a fresh, higher version and activate all four afterwards. Switch the clients at once.

   The same transaction, after the activations, moves both products to the vault's terms-witness list,
   which alone decides from then on whose terms may create a vault. As the core `VenueAdmin`, call
   `blast_vault_package::schedule_terms_witness` and `apply_terms_witness` for the launchpad's and the
   presale's `PackageWitness` types (the first call creates the list at zero notice), `remove_witness` for
   both, then `schedule_terms_witness_delay` with 172,800,000 ms and `apply_terms_witness_delay`. These
   calls abort before the vault's activation, and without them no migration completes, so never send the
   activation alone. Simulate the whole transaction with a migration of each product after it.

   The client release must also handle Quote credits. From activation, a presale claim after migration
   sends the participant's overflow refund as an owned `blast_partners::blast_partners::PayoutCredit<Quote>`
   instead of a coin. Clients list those credits under the partners package ID that introduced the type
   (the one from step 2), let their owner call `withdraw_credit` with the `DenyList` at `0x403`, and show
   `Claimed.quote_refund` after migration as a credit to withdraw. To pay outstanding refunds as coins
   instead, relay `claim` for each participant of a migrated sale before activation; that also starts a
   participant's vesting where the sale has any.
7. **Settings the new code needs.** None of the ones left blocks a migration while it waits.
   - The vault's terms-witness list is filled by the activation transaction in step 6. Its notice is
     independent of the venue list's: raising one later does not raise the other, so raise both
     (`schedule_terms_witness_delay`). To stop one product, call `remove_terms_witness`. A paused vault
     cannot be unpaused while a terms-witness admission is pending; apply or cancel it first.
   - The rewards backend switches to `schedule_proven_round` and its sum tree with the activation. A
     round scheduled but not published before it must be scheduled again; published rounds keep paying.
   - Clients prove an allowlist with `prove_allowlist` before `share`, and `ListingAdmin` admits a
     launchpad Quote with `allow_quote`. Check once that every Quote admitted earlier has a symbol of at
     most 32 bytes.
   - Operators clear the presale's migration bit with `creation_policy::reopen`, which runs only while
     that bit is paused; `creation_policy::unpause` aborts with `EMigrationReopeningRequired` (42) when
     its mask has it. A creator-cap reassignment is applied by its recipient.
   - Anyone may then call `launch::dispose_pending_burn` on launches with sell-burn waiting.

Taken one after the other, the release waits five notices, ten days, with the live stack serving
throughout. Fixing the vault's ID in advance, as below, lets steps 4 and 5 share a notice.

### Optional: scheduling the migrators before the vault commits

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

If the stored transaction can no longer execute, the migrators digest is useless: commit the vault with a
new transaction and schedule the migrators against the ID it creates. Nothing closes meanwhile.

### After each commit

- Run `sui client verify-source` on the new package, and read its linkage: every Blast dependency must
  be the ID this release intended.
- Read the PackageVersion. A commit leaves it unchanged; after the activation it must equal the version
  the new bytecode compiles.
- After the activation, call one gated function through the new ID and one through the old: the first
  succeeds, the second aborts with code 9.
- Record the digest, transaction, package ID, linkage and counter in a new deployment record.

## Release version check

Every gated call requires `constants::version!()` to equal the shared version. Commit leaves that
version unchanged. The reviewed package calls `activate_upgrade` with a strictly higher number,
which becomes the shared version. A fresh publication must compile 1 because `wrap` starts at 1.

```
python3 scripts/check_release_version.py upgrade <package>               # before scheduling
python3 scripts/check_release_version.py upgrade <package> --scheduled   # after scheduling, and again before the commit
python3 scripts/check_release_version.py publish <package>               # before a fresh publish
python3 scripts/check_release_version.py wrap <package> --package-id <id> --upgrade-cap <id> --publication <id>
```

`<package>` is `launchpad`, `presale`, `vault`, `migrators`, `blast_sui` or `orders`. The script builds the
checked-out source, reads the constant at every version gate of the bytecode, and reads the live
counter from mainnet. It sends nothing. Use Python 3.11+ and the pinned Sui CLI.

- **No pass, no schedule.** Whoever schedules, and whoever holds the veto, each run it on the reviewed
  commit. A veto holder who sees a failure cancels.
- **Run it again before the commit.** Another upgrade that activated meanwhile moved the counter.
- **Schedule the digest it prints**, and compare the dependency IDs it prints with the step's table.
- **A fresh publication compiles version 1.** The launch packages compile 2 today, for the upgrade of the
  live lineage. Set them to 1 before publishing a new lineage, after the package's full test gate passes:
  the presale's stale-version tests use 1 as the old version and fail once it compiles 1.
- **Use a fresh number.** Normally increment by one. If 1 is active and 2 was committed but rejected,
  give the repair version 3 and activate it directly. The old version serves through the notice.
- **Activate only the reviewed package ID.** Record every committed ID and compiled number. The script
  refuses a number that any committed build compiles, or one that skips past the next unused number.
  It also refuses a number more than 100 above the live counter, which activation rejects with code 39.
  Reusing the live number makes a build callable immediately. Reusing a rejected number lets both builds
  serve at activation.
- **Activate before ending upgrades.** `make_immutable` destroys the upgrade authority, and a committed
  release that is not active by then can never activate. It aborts with code 35 in that case. Activate the
  release, or give up a rejected one with `package_admin::waive_activation`, naming the UpgradeCap
  version. A repair that skipped a release, and every release after it, needs the waiver too.
- **The launchpad, presale, migrators, Blast SUI and orders stay upgradeable.** None has a `make_immutable`
  wrapper, so its package witness cannot reach `package_admin::make_immutable`. `schedule_make_immutable`
  still accepts each package, but that action can never be applied: cancel it, or replace it by scheduling an
  upgrade or a new notice.

OTC and the Boosts adapter are not covered. OTC keeps its own generation, as described above. The adapter
activates its own Protocol generation the same way, in a separate call that checks its own compiled value.

## Moving an authority

Three transfers take effect in one step, with no acceptance by the recipient:
`blast_upgrade_cap_manager::transfer_cap` for the ManagerCap, a transfer of an `AdminCap`, and
`blast_acl::grant_admin`, which sends a new one. A ManagerCap sent to a wrong address is lost for good,
and with it every upgrade, cancellation and immutability request for admin, partners, core and the
vendor. Root and `RestrictedAdminCap` need the recipient's own transaction. A nominated root confirms within seven
days, which starts the wait, and accepts after it. Ordinary root transfer waits seven days. Optional recovery
waits 30 days. Nominate and cancel root only through the latest Admin package. Version 1 starts the wait
without a confirmation, and its cancellation leaves an unconfirmed nominee free to confirm until its
seven days end. If version 1 was used, cancel through the latest package
as well, unless it aborts with code 14: then nothing was left open. For a restricted grant or transfer, verify the nominee before the ACL takes custody.
Track the same cap ID through nomination, acceptance or cancellation. Neither wallet can use
it while pending, and no role can be added to it. Cancelling an initial
grant returns it to the root signer with no role. Grant its roles with `blast_acl::grant_restricted_role`
after the nominee accepts: it names the expected holder and aborts for any other wallet. Version 1 finds no
restricted cap, so revoke one through the latest Admin package too.
To retire a pending grant, revoke the ID and call `destroy_revoked_restricted_admin_cap` with
the receiving input.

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
   role immediately. At mainnet checkpoint 361242283, root and ManagerCap shared one owner
   address. Losing that address could disable both. Root recovery cannot replace a lost
   ManagerCap. Verify current custody and prefer separate multisigs.
7. **Recovery starts disabled.** Publishing or upgrading never enrolls a signer. Before any
   enrollment, verify independent signers, keys and custody at least as strong as root, and
   monitor the ACL's recovery events. The live root nominates with `set_recovery_authority`, and
   the signer enrolls with `accept_recovery_authority` within seven days. It cannot while the enrolled signer has a
   recovery in progress; cancel that first. A successor that let its seven days lapse does not count. Acceptance proves the address can sign, not
   that its keys are independent. Confirm the signer on chain. Rehearse cancellation
   and acceptance on a disposable network before making Admin immutable. If left off, record
   the signing threshold, succession plan and risk of losing governance permanently.
8. **After either root rotation**, confirm the new root ID, check that recovery is off and
   decide whether to enroll again. A rotation through Admin version 1 leaves an inert enrollment;
   delete it with `set_recovery_authority` and `none`. Review pending restricted grants because the original
   depositor retains cancellation rights.

## Before wrapping a package

`wrap` permanently seals the UpgradeCap and the Publisher. This Admin version checks the cap's
package, initial version and compatible policy (0). Keep the release check below because older
Admin versions remain callable and accept restricted caps.

1. Run `check_release_version.py wrap`. It refuses a narrowed cap, a used cap, a foreign publication, or
   published bytecode that does not compile version 1.
2. For a new launch package, use `package_version::new_publication_with_witness` in
   `init`. The deprecated `new_publication` always aborts in this Admin version.
   Verify the dependency points to the upgraded Admin because older bytecode remains
   callable. Verify that the package can still construct the same witness after publication.
   A stored type alone cannot prove this. Rehearse activation and any supported unpause
   calls against the original binding before upgrading an existing deployment.
3. Wrap in the transaction right after publication. Do not upgrade the raw cap first.

## Making a package immutable

Before destroying the cap, confirm a positive upgrade notice and no pending delay change.
Verify that the active consumer links to this Admin version. Rehearse pause and unpause
after cap destruction on a disposable network. A consumer still linked to older Admin code
can remain paused if the upgrade notice reaches zero.

Revoke `UpgradeAdmin` for that package from every cap at destruction. Older Admin versions
can still write a delay. This version rejects scheduling and applying delay changes after
destruction and ignores only the upgrade notice during unpause. A `CancelAdmin` can still
discard a legacy proposal.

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
   `commit_upgrade` with the receipt. The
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
A package that links the current Admin aborts while a committed release awaits
activation. The Boosts adapter activates through its own Protocol, so after any
adapter upgrade call `package_admin::waive_activation` with the current UpgradeCap version first. Neither check proves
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
  Verify that the current root enrolled an independent recovery signer before relying
  on recovery. Without enrollment, losing the root leaves no independent replacement
  path. Record separately controlled upgrade and veto grants.
- Verify that the package witness can be constructed by the consumer after
  initialization. Check the native cap's package, initial version and compatible
  policy before wrapping. Keep a nonzero upgrade notice and confirm no pending
  reduction before releasing deposits or retiring authority.
- Run the [release version check](#release-version-check) on the exact release
  source. Disclose the controlling multisigs and upgrade notice before issuance.
- Before destroying a managed cap, follow the [immutability checks](#making-a-package-immutable).
  Revoke the corresponding upgrade grant at destruction.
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
