# Upgrading Blast SUI

Use this runbook only for an existing Blast SUI deployment. Record the result
as required by [`deployments/README.md`](../../../deployments/README.md).

First [verify the admin dependency](DEPLOYING.md#check-the-admin-dependency-before-publishing).
Use the verified upgraded admin package ID for all admin calls below, including
`commit_upgrade`. The original v1 ID still accepts the old commit path. Check
the candidate's dependency link and verify the upgraded ABI in the rehearsal.

1. Build, verify, and audit the candidate bytecode against the published ABI
   and stored layouts. From the repository root, run
   `python3 scripts/check_release_version.py upgrade blast_sui` before scheduling.
   It checks the compiled gates and activation against the live shared version.
   Normally increment by one. Verify the linked admin's rule before skipping
   a rejected build. Record the digest and dependency IDs. Check the history
   of committed builds for duplicate version numbers.
   Rehearse steps 2–5 on a disposable network with the deployed version and existing vault state.
   Record the results. Stop if any check fails.
2. Sign in as `blast_admin::package_admin::UpgradeAdmin<BLAST_SUI_PACKAGE>` and
   call `blast_admin::package_admin::schedule_upgrade` with the exact 32-byte
   package digest. `CancelAdmin<BLAST_SUI_PACKAGE>` can cancel it, even once ready.
3. After scheduling and again immediately before authorization, run
   `python3 scripts/check_release_version.py upgrade blast_sui --scheduled`.
   Stop if the version or scheduled digest check fails. After the applied
   delay (48 hours at wrap), use one PTB to sign in as
   `UpgradeAdmin<BLAST_SUI_PACKAGE>`, call `authorize_upgrade`, execute the native
   upgrade, and pass the receipt to `commit_upgrade`. A failure at any step rolls all of
   it back. Record the package ID from the committed upgrade. The old version
   keeps serving, user exits included.
4. In a second transaction sign in again and call only the reviewed package ID's
   `blast_sui_package::activate_upgrade`. It passes the compiled number to the
   linked admin. An unchanged or lower version cannot activate.
5. Verify the shared version matches the compiled version. Check that the old
   package rejects vault mutations and the new package accepts them. Redeem
   both funSUI and blastSUI and cancel a deposit receipt without the vault.
6. Run the complete `scripts/verify.sh` gate and record the digest, transaction,
   source verification, version, and smoke-test evidence.

Vault calls compare the compiled number with the shared version. If someone
bypasses the release checks and commits a build with the live number, both
builds can operate immediately. Activating a higher version closes both.
Keep a record of every committed ID and its compiled number, including builds
that never activated. Never reuse their numbers or activate a superseded build.
The script cannot detect prior use of an inactive number. If a rejected build
already used the next number, use a higher unused number only after verifying
that both the linked admin and the release checker support the jump. For example,
if 1 is active and 2 was rejected, rehearse 1 to 3. Stop if either check still
requires exactly the next version.

No call narrows the upgrade policy. `make_immutable` is irreversible, needs a
package wrapper that passes the package witness, and this package ships none.
