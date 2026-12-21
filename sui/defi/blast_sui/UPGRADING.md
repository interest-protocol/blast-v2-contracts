# Upgrading Blast SUI

Use this runbook only for an existing Blast SUI deployment. Record the result
as required by [`deployments/README.md`](../../../deployments/README.md).

First [verify the admin dependency](DEPLOYING.md#check-the-admin-dependency-before-publishing).
Use the verified upgraded admin package ID for all admin calls below, including
`commit_upgrade`. The original v1 ID still accepts the old commit path. Check
the candidate's dependency link and verify the upgraded ABI in the rehearsal.

1. Build, verify, and audit the candidate bytecode against the published ABI
   and stored layouts. Before scheduling, verify that `constants::version!()`
   equals the live `PackageVersion` plus one. Add a new empty marker `ReleaseN` in
   `blast_sui_package` and use it in `release_id`. N is the native UpgradeCap
   version plus one, including for a repair. Keep every earlier marker.
   Run `python3 scripts/check_release_version.py upgrade blast_sui` from the
   repository root before scheduling and again with `--scheduled` before
   authorization. A reused marker still identifies its first defining package.
   Reject any build that reuses one. Run an automated rehearsal of steps 2–5 on a
   disposable network with the deployed version and existing vault state.
   Record the candidate digest and results. Stop if any check fails.
2. Sign in as `blast_admin::package_admin::UpgradeAdmin<BLAST_SUI_PACKAGE>` and
   call `blast_admin::package_admin::schedule_upgrade` with the exact 32-byte
   package digest. `CancelAdmin<BLAST_SUI_PACKAGE>` can cancel it, even once ready.
3. After the applied upgrade delay (48 hours at wrap), in one PTB: sign in as
   `UpgradeAdmin<BLAST_SUI_PACKAGE>`, call `authorize_upgrade`, execute the native
   upgrade, and pass the receipt to `commit_upgrade`. A failure at any step rolls all of
   it back. The old version keeps serving, user exits included.
4. In a second transaction sign in again and call the new package's
   `vault::activate_upgrade` with the mutable vault, package admin, upgrade
   witness and mutable package version. It requires the next compiled version
   and checks the marker's defining ID against the sealed cap's latest commit.
5. Verify that `Vault.active_package` equals the committed ID and the shared
   version matches the compiled version. Check the serving package before
   and after activation. Verify rejection of a same-version candidate before
   activation and of a superseded candidate after a repair. Redeem
   both funSUI and blastSUI and cancel a deposit receipt without the vault.
6. Run the complete `scripts/verify.sh` gate and record the digest, transaction,
   source verification, version, and smoke-test evidence.

No call narrows the upgrade policy. `make_immutable` is irreversible, needs a
package wrapper that passes the package witness, and this package ships none.
