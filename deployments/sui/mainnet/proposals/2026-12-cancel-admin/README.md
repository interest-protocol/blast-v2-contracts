# Proposal: a separate administrator for the launch stack's cancel roles

Status on 2026-12-18: **executed.** The multisig signed and sent both transactions exactly as
prepared here:

- Step 1, `FevJPFf4obs8jwyAu75nyQMjhUh3srJXyJ6CXK8qpdQZ` (19:23:40 UTC): created `AdminCap`
  `0xaf3373238449326598fcd0bd6a89491ca574f51bb58520aae072ce2c43c4387c`, owned by the address below.
- Step 2, `571EP3GjPfdX36X2S1R1qfteC8egtkL4bDhLknsBfwQR` (19:32:14 UTC): six `AdminRoleGranted`
  events, one per role below, all on that cap.

The rest of this file is the proposal as it was prepared, kept as the record of what was signed.
Nothing in this folder can sign or send a transaction.

## Why

Audit finding `a2b79ae2` (informational): the Blast multisig holds every administration role, and
nobody holds a cancel role at all. If the multisig were compromised, no one else could stop a
delayed action it scheduled: a venue recovery, an upgrade, a new venue, a fee change.

The owner's decision is to give every cancel role of the launch stack to one new administrator,
held by a separate address the owner controls:

```
0xed7ba9119e330d5032637eb573a4078e6c80c2ae17e3c77382a90fc2fe640f92
```

## What gets signed

The ACL cannot create an administrator and give it roles in one transaction, so the multisig signs
two.

| | Step 1 | Step 2 |
| --- | --- | --- |
| Does | Creates an `AdminCap` with no role and sends it to the address above | Gives that cap the six cancel roles below |
| Calls | one `blast_acl::grant_admin` | six `blast_acl::grant_role`, one per role |
| Bytes | [`step-1-grant-admin.unsigned.b64`](step-1-grant-admin.unsigned.b64) | [`step-2-grant-roles.unsigned.b64`](step-2-grant-roles.unsigned.b64) |
| Digest | `FevJPFf4obs8jwyAu75nyQMjhUh3srJXyJ6CXK8qpdQZ` | `571EP3GjPfdX36X2S1R1qfteC8egtkL4bDhLknsBfwQR` |
| Gas coin (multisig's) | `0xa6e84d87f65a7b048cea7f1bf92bad7d6e1457caa6394e472144d7e3647dd2d4` | `0xf2ac80bd0dc94ab26c4503811030a43b886beee82a7cd39c2c5db5b7f1d462b3` |
| Most it can spend | 0.05 SUI | 0.1 SUI |
| Expected cost | 0.005 SUI | 0.009 SUI |
| Dry run | **success**, on these exact bytes | **not possible yet**, see below |

Both are sent by the multisig `0x818d6d7026632f82367a9ca2413a5bb28aeec2a1b8dedca919ef812577b4d0a2`,
use the ACL `0xec294e9b3ce0a0ffb123ab1a90dfedd2a368f20744e95c368726283c81e62f52` and its
SuperAdminCap `0x7f0a3d293a9bb14cfbdc041b00f44ff118b7752710342c42d7f437d1072fc8fc`, set a gas price of
1,000 MIST (ten times today's reference price, so a price rise does not void them) and have no
expiry date.

Step 1's dry run ([`step-1-grant-admin.dry-run.json`](step-1-grant-admin.dry-run.json)) creates one
`blast_acl::AdminCap` owned by the address above, emits one `AdminGranted` event, and moves nothing
but the gas fee. The new cap's ID follows from the transaction digest, so these exact bytes create

```
0xaf3373238449326598fcd0bd6a89491ca574f51bb58520aae072ce2c43c4387c
```

**Step 2 cannot be dry-run until step 1 has executed**, because the cap does not exist yet. Two
things stand in for that today:

- The same six calls were dry-run against an administrator that already exists
  ([`step-2-shape-check.dry-run.json`](step-2-shape-check.dry-run.json)): success, six
  `AdminRoleGranted` events with exactly the six role names. This proves the calls and the role types
  are right. It does **not** prove the grant on the new cap. Those stand-in bytes were not kept:
  signing them would give the roles to the wrong administrator.
- The step-2 bytes here were built ahead of time. They name the new cap, and the SuperAdminCap at the
  version step 1 will leave it at (1145161450). They become valid only when step 1 executes with
  digest `FevJPFf4…`. **Simulate them after step 1 and before sending** (see the runbook).

## The six roles

Type strings use each package's original ID, which is what the ACL stores.

1. `0xd70a8d11582fd1997380bc59bfd56a2f9028ebe11da74514ea3d386258d932fc::blast_domain::CancelAdmin`
2. `0xb4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd::package_admin::CancelAdmin<0xe99278bb86aa754d9a0496b2842d0fb9ac14a7ddec075d472baa069671efdecd::blast_vault_package::BLAST_VAULT_PACKAGE>`
3. `0xb4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd::package_admin::CancelAdmin<0x9c2cef371c0e80648136f7ae65378ac9476e3fdb860538d00290e6e4f975b192::blast_fun::BLAST_FUN>`
4. `0xb4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd::package_admin::CancelAdmin<0x1f44a8e9fab4380228fe9c1bcc27d99b7f6ea76a8e18b5c178ca18cd46fb33c4::blast_presale_package::BLAST_PRESALE_PACKAGE>`
5. `0xb4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd::package_admin::CancelAdmin<0xb8146388d5098524e767a8708354e5390d69ebb2840835d4426cd180df898df4::blast_migrators::BLAST_MIGRATORS>`
6. `0xb4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd::package_admin::CancelAdmin<0x3548cc77f3703e2a5ede355be462537b6ec636972bcc3faf2fd19b203444017d::blast_orders::BLAST_ORDERS>`

### What role 1 can cancel

Role 1 is the shared cancel role of core, vault, launchpad and presale. Every function that takes
it drops one waiting proposal and does nothing else. Lines are in this repository at `64233928`.

| Package | It can cancel a waiting | Function |
| --- | --- | --- |
| core | change of the treasury address | `cancel_destination`, `sui/launch/core/sources/blast_treasury.move:85` |
| vault | new venue, or change of the venue notice | `cancel_witness`, `cancel_witness_delay`, `sui/launch/vault/sources/blast_vault_package.move:217`, `:263` |
| vault | new terms witness, or change of the terms-witness notice (after the pending upgrade) | `cancel_terms_witness`, `cancel_terms_witness_delay`, same file `:103`, `:151` on this branch |
| vault | holder reward round, or change of its notice | `cancel_round`, `cancel_round_delay`, `sui/launch/vault/sources/holder_rewards.move:218`, `:255` |
| vault | change of Blast's share of a vault's fees | `cancel_protocol_bps`, `sui/launch/vault/sources/vault.move:627` |
| launchpad | change of the protocol allocation, LP fees, trade fees or creation fee | `cancel_protocol_allocation`, `cancel_protocol_lp_fees`, `cancel_trade_fees`, `cancel_creation_fee`, `sui/launch/launchpad/sources/config/launch_config.move:100`, `:140`, `:238`, `:279` |
| launchpad | new venue, or change of the venue notice | `cancel_venue`, `cancel_venue_delay`, same file `:349`, `:395` |
| launchpad | new creator claim signer, change of its notice, or change of the protocol fee share | `cancel_creator_claim_signer`, `cancel_creator_claim_signer_delay`, `cancel_protocol_fee_share`, `sui/launch/launchpad/sources/config/runtime_config.move:73`, `:109`, `:147` |
| launchpad | reassignment of a launch's fee cap or metadata cap | `cancel_curve_fee_cap_reassignment`, `cancel_creator_metadata_cap_reassignment`, `sui/launch/launchpad/sources/launch/launch.move:528`, `:605` |
| launchpad | venue recovery of a launch (after the pending upgrade) | `cancel_venue_recovery`, same file `:1001` |
| presale | new venue, or change of the venue notice | `cancel_venue`, `cancel_venue_delay`, `sui/launch/presale/sources/config/creation_policy.move:122`, `:222` |
| presale | change of the presale fees | `cancel_fees`, `sui/launch/presale/sources/config/fee_policy.move:79` |

Twenty of these functions are in the packages on mainnet today. The three marked "after the pending
upgrade" arrive with it and need no new grant. Migrators, orders and partners have no function that
takes role 1.

### What roles 2 to 6 can cancel

Each one reaches a single function, `package_admin::cancel_upgrade_action`
(`sui/governance/admin/sources/package/package_admin.move:118`), on that one package's
`PackageAdmin`. It drops whatever that package has waiting: a scheduled upgrade, a scheduled
"make immutable", or a change of the upgrade notice.

### What this key cannot do

It cannot schedule or apply anything, change any setting, pause or unpause, upgrade a package, grant
or revoke a role, or move any funds. A cancel fails when nothing is waiting. The holder can transfer
or destroy the cap itself.

## Cancel authority this proposal leaves alone

| Where | Who can cancel today | Why it is not here |
| --- | --- | --- |
| Upgrades of admin, partners, core and the Aftermath vendor | The `ManagerCap` of the UpgradeCap manager, at the multisig | It is one capability that also requests upgrades. There is no separate cancel role to grant. |
| Transfer of the ACL root | The `SuperAdminCap` itself, at the multisig | Same: only the root cancels its own transfer. |
| Partner share and partner cap changes | `PartnerAdmin`, on an AdminCap at the multisig | That role also registers partners and schedules the changes. It is not cancel-only. |
| Boosts alpha on mainnet | Its own older ACL: one AdminCap at `0x52ecee5e…3600` | A different ACL and SuperAdminCap, outside this stack. |
| The next Boosts adapter (not published) | Nobody yet | Its source uses **role 1** for its fee and cap changes, so this key will cover them once it is published against this core. Its own `package_admin::CancelAdmin` will need a new grant. |
| Blast SUI (no publication record) | Nobody yet | It declares its own `blast_sui_domain::CancelAdmin` and `package_admin::CancelAdmin`. Grant them after it is published. |

Neither `origin/main` nor this pull request adds a new cancel
role type. Nothing has to wait for the pending upgrade.

## The ACL today

Read on 2026-12-18. The root is `0x7f0a…c8fc`, owned by the multisig, with no transfer pending. There
are seven administrators and **none holds any cancel role or any upgrade role**.

| AdminCap | Held by | Roles |
| --- | --- | --- |
| `0xb7ebc685…c1fb` | the multisig | Listing, Fee, Treasury, ClaimSigner, Partner; Unpause for vault, launchpad, presale and orders |
| `0x8add07d1…4a0d` | the multisig | Venue |
| `0xbe967a90…031b` | `0x40061c70…6d8b` | Pause and Unpause for vault, launchpad and presale |
| `0x499e2968…d575` | `0x6bddccea…0cee` (also a multisig signer) | Pause and Unpause for vault, launchpad and presale |
| `0xd567cfb0…41ae` | `0x6c0bd3e9…6dff` | Rewards |
| `0x2462f6c7…0ea9` | `0x88e0fc76…51e5` | Buyback |
| `0x62f6e2e4…3389` | `0x380a1ffd…81d6` | OrderKeeper |

All seven packages of the stack and orders are at their first version, so every original ID above is
also the current package ID. The five `PackageAdmin` objects each have a 48-hour notice and nothing
waiting.

## How the multisig signs

`0x818d…d0a2` is a Sui native multisig: every earlier SuperAdmin transaction carries one native
multisig signature (for example `8Ti9tHdgi7P7acD6HCG9o1wnYDiPCW9JqKNdjHPEeqGF`). Decoded from it, the
multisig has four keys and needs a total weight of 3. These four keys and weights re-derive the
multisig address.

| Signer address | Public key (base64, with its scheme flag) | Weight |
| --- | --- | --- |
| `0x6bddccea6d7f7149c98236231fa7e4c6f3e7eeaff61b6d456a1dd8f6dfc20cee` | `ABuZL85C1oMzdtPLdt9TZ9Jwm/g70YXMbNJsIAffTlP3` | 2 |
| `0x5566a16bf86b39797d3249c8cc70f399241edfce055a8310e5624795cf265cb5` | `AgLAfOq8BZ+Fb9yq739RGDW6mFnb/2H/PvtO99Di+aD8Hw==` | 1 |
| `0xd94414fabb3930998c99696331b49a4fe60372abb0618a22714a0123bfc876b2` | `AK8a1sDte6uAXjp1dnsxXLNaZDbagb7vMv0LHrWzhiLx` | 1 |
| `0xb84c1d14b60438da558bca70c73d52e8f4de4a0f88504056dcc07c38aa312852` | `AJG7fyyMvUeITnJlbu36rlOMxHu8vjLGqwvtaRFcfTyb` | 1 |

The payload is therefore the base64 transaction bytes in the `.unsigned.b64` files. Any tool that
signs a Sui transaction from its bytes works. The repository does not record which tool the signers
used before. With the Sui CLI, for a file `F`:

1. Each signer checks what they are signing. Both commands only read:

   ```
   sui keytool decode-or-verify-tx --tx-bytes "$(cat F)"
   sui client serialized-tx "$(cat F)" --tx-digest
   ```

   The first shows the sender, every call with its type argument, and the gas data. The second must
   print the digest in the table above.
2. Each signer signs on their own machine and sends back the `suiSignature` it prints:

   ```
   sui keytool sign --address <their address> --data "$(cat F)"
   ```
3. One person combines them, listing the signatures in the same order as the keys:

   ```
   sui keytool multi-sig-combine-partial-sig \
     --pks ABuZL85C1oMzdtPLdt9TZ9Jwm/g70YXMbNJsIAffTlP3 AgLAfOq8BZ+Fb9yq739RGDW6mFnb/2H/PvtO99Di+aD8Hw== AK8a1sDte6uAXjp1dnsxXLNaZDbagb7vMv0LHrWzhiLx AJG7fyyMvUeITnJlbu36rlOMxHu8vjLGqwvtaRFcfTyb \
     --weights 2 1 1 1 --threshold 3 \
     --sigs <signature> <signature>
   ```
4. That person sends it. This is the only command here that changes anything:

   ```
   sui client execute-signed-tx --tx-bytes "$(cat F)" --signatures <the combined signature>
   ```

## Runbook

Before anyone signs: the address in step 1 came from a chat message. The repository's rule
([Moving an authority](../../../../README.md#moving-an-authority)) is that the holder first proves
control of it, with a signed message or a small transaction, and that a second signer compares every
character. On chain it is a single-key address, not one of the four multisig keys, and it last sent a
transaction on 2026-10-31.

**Step 1.** Sign and send `step-1-grant-admin.unsigned.b64`. Then read the result: the transaction
must create one `AdminCap` owned by the address above. Its ID should be `0xaf33…387c`.

**Step 2, the usual way.** After step 1, rebuild and simulate against the real cap, then sign:

```
node grant_cancel_admin.mjs step2 --admin-cap 0xaf3373238449326598fcd0bd6a89491ca574f51bb58520aae072ce2c43c4387c --simulate --out step-2-grant-roles
```

The dry run must succeed with six `AdminRoleGranted` events for that cap. If step 1 ran with the
bytes in this folder and nothing else touched the SuperAdminCap or gas coin `0xf2ac…62b3`, the digest
printed is `571EP3Gj…`, the same as the bytes already here.

**Step 2, signing both in one sitting.** Signers may sign `step-2-grant-roles.unsigned.b64` together
with step 1, after decoding it. They are then signing a transaction that cannot be simulated yet.
Whoever sends it must wait for step 1, run the command above, confirm the digest is `571EP3Gj…` and
the dry run succeeds, and only then send the signatures already collected. If the digest differs,
those signatures are useless and harmless: the network refuses the old bytes. Sign the rebuilt ones.

**Afterwards.** This only reads:

```
node grant_cancel_admin.mjs verify --admin-cap <the cap ID>
```

It calls the ACL's own `has_role` for each of the six roles and `admin_roles` for the full list, and
fails unless the cap holds exactly these six. Then update `deployments/README.md` and the deployment
record, which still say that no cap holds a cancel role.

## If the bytes stop working

The bytes name exact object versions. The network refuses them, with no cost and no effect, as soon
as:

- any other transaction uses the SuperAdminCap (any grant or revoke);
- the gas coin they name is spent by another transaction;
- the reference gas price rises above 1,000 MIST.

The step-2 bytes built ahead of time are also refused if step 1 is rebuilt, or if anything changes
the ACL before step 1 executes (for example an administrator destroying its own cap), because step 1
then leaves the SuperAdminCap at another version.

Rebuild, dry-run and sign again. A rebuilt step 1 has a new digest and creates a different cap ID, so
step 2 must be rebuilt after it:

```
node grant_cancel_admin.mjs step1 --simulate --out step-1-grant-admin
node grant_cancel_admin.mjs step2 --after-step1-bytes step-1-grant-admin.unsigned.b64 --out step-2-grant-roles
```

`--gas-coin`, `--gas-budget` and `--gas-price` choose other gas data, and `--recipient` another
address. The script needs Node 18 or later and the pinned Sui CLI (1.77.2) with a `mainnet`
environment. It checks the root, the ACL and the gas coin on chain, decodes the bytes it built and
refuses them unless they hold exactly the planned calls. `node --test grant_cancel_admin.test.mjs`
checks the plan and the recorded bytes offline.

## Undoing it

The SuperAdmin can undo either step at once, without the cap and without its holder:

- `blast_acl::revoke_admin(acl, super_admin_cap, <cap ID>)` removes the administrator and all its
  roles. This is the answer to a lost or stolen cancel key.
- `blast_acl::revoke_role<Role>(acl, super_admin_cap, <cap ID>)` removes one role.

## Risks

- **This key can cancel any waiting change, legitimate ones too.** That includes an upgrade, a venue
  recovery, a holder reward round, and a change that has finished its notice but is not applied yet.
  A stolen key can keep blocking them until the multisig revokes it. It cannot do anything else.
- **Whoever holds the cap object holds the roles.** Sign-in checks the cap, not the sender. Never
  freeze, share or wrap it.
- **Losing the key loses nothing permanent.** The multisig revokes the cap and grants a new one.
- **It adds a veto, not a second root.** The multisig still grants and revokes every role at once, so
  a compromised multisig can revoke this cap first. The veto helps when a scheduled action is seen
  during its notice; it does not replace watching what the multisig schedules.
- **Upgrades of admin, partners and core still have no independent veto**, as listed above.
- **Role 1 follows the type, not the package list.** Any later package that uses
  `blast_domain::CancelAdmin` falls under this key without a new grant.
