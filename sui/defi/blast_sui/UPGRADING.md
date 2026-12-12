# Upgrading Blast SUI

Use this runbook only for an existing Blast SUI deployment. Record the result
as required by [`deployments/README.md`](../../../deployments/README.md).

1. Build, verify, and audit the candidate bytecode against the published ABI
   and stored layouts. Increment the active vault generation by one in
   `constants::version!()`. Introduce a new marker type and use its defining
   package ID in `build_id`. Keep earlier types. Even a repair for an inactive
   candidate needs a new marker. Rehearse the commit and activation separately.
2. Sign in as `blast_admin::package_admin::UpgradeAdmin<BLAST_SUI_PACKAGE>` and
   call `blast_admin::package_admin::schedule_upgrade` with the exact 32-byte
   package digest. `CancelAdmin<BLAST_SUI_PACKAGE>` can cancel it, even once ready.
3. After the applied upgrade delay (48 hours at wrap), in one PTB: sign in as
   `UpgradeAdmin<BLAST_SUI_PACKAGE>`, call `authorize_upgrade`, execute the native
   upgrade, and pass the receipt to `commit_upgrade_and_advance`. That advances the
   native version. The previously activated build still serves the vault.
4. Check exits on the old build and rejection of the candidate. As
   `UpgradeAdmin<BLAST_SUI_PACKAGE>`, call the candidate's `vault::activate_upgrade`
   with the vault, package admin and witness. Check the generation and defining
   package ID in `BuildActivated`. A failed activation leaves the old build active.
   A replacement must target that same next generation, even after several commits.
5. Verify the prior and superseded builds fail, both redemptions work on the
   active build, and deposit receipts still cancel without the shared vault.
   Run `scripts/verify.sh` and record both transactions, source verification,
   native version, generation, package ID and smoke-test evidence.

No call narrows the upgrade policy. `make_immutable` is irreversible, needs a
package wrapper that passes the package witness, and this package ships none.
