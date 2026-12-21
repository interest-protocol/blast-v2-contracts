# Upgrading Blast SUI

Use this runbook only for an existing Blast SUI deployment. Record the result
as required by [`deployments/README.md`](../../../deployments/README.md).

First [verify the admin dependency](DEPLOYING.md#check-the-admin-dependency-before-publishing).
Use the verified upgraded admin package ID for all admin calls below, including
`commit_upgrade`. The original v1 ID still accepts the old commit path. Check
the candidate's dependency link and verify the upgraded ABI in the rehearsal.

1. Build, verify, and audit the candidate bytecode against the published ABI
   and stored layouts. Before scheduling, verify that `constants::version!()`
   equals the live `PackageVersion` plus one. The check compares a number.
   A same-version candidate can already pass vault checks before activation,
   and a skipped version can become eligible later. Inventory previously
   committed builds and reject duplicate or skipped versions before commit. Run an automated rehearsal of steps 2–5 on a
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
   `blast_sui_package::activate_upgrade`. It aborts and changes nothing unless the
   new bytecode compiles the stored version plus one.
5. Verify the shared version matches the compiled version. Check that the old
   package rejects vault mutations and the new package accepts them. Redeem
   both funSUI and blastSUI and cancel a deposit receipt without the vault.
6. Run the complete `scripts/verify.sh` gate and record the digest, transaction,
   source verification, version, and smoke-test evidence.

No call narrows the upgrade policy. `make_immutable` is irreversible, needs a
package wrapper that passes the package witness, and this package ships none.
