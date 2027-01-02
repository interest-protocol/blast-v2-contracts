## Administration

### What it is

Package `blast_admin` is Blast's administration layer. It holds one shared
access-control list (ACL) for every Blast package, with one cold root capability
and a Table of administrator capabilities with no inline cardinality limit. Each
administrator holds roles, and a role is a Move type that a consumer package
declares, so a role from one package can never act in another. The package also
provides the delayed-notice primitives Blast's settings embed, and one generic
package administration for version-gated Blast packages: a shared
`PackageVersion<OTW>` that rejects calls into outdated bytecode and holds the
package's pause bits, and a shared `PackageAdmin<OTW>` that seals the package's
`Publisher` and `UpgradeCap` so upgrades happen only through role-gated,
48-hour-notice calls and only the package itself can borrow its `Publisher`. No package can build a second version or PackageAdmin:
both are created only by `blast_admin::package_admin::wrap` from the package's
own publication.

`blast_admin` is itself upgradeable. The shared UpgradeCap manager holds its
compatible cap and enforces a 48-hour wait for each request, which only the
requester's own ManagerCap can cancel. An upgrade could add a function that
replaces root, grants any role, or moves a sealed `Publisher` or `UpgradeCap`,
so every guarantee below holds for the published code and is as strong as the
custody of that cap. No call in `blast_admin` checks a version, so every
published entry stays callable after an upgrade. Immutability is deferred until
the final audit.

### Objects and authority

| Object | Kind | Held by | Authorizes |
| --- | --- | --- | --- |
| `blast_acl::ACL` | shared singleton, created once in `init` | nobody | stores the root cap ID, every live administrator cap ID with its roles, and the pending root transfer |
| `blast_acl::SuperAdminCap` | owned, `key` only (cannot be transferred or wrapped by anyone) | Blast's cold root: `init` delivers it to the `blast_acl_root` address in `Move.toml`, not the publisher | grant and revoke admins and roles; start and cancel a root transfer, configure recovery and veto a nomination |
| `blast_acl::AdminCap` | owned, `key, store` (transferable, wrappable) | a Blast operator | nothing by itself; `blast_acl::sign_in` turns it into a role witness |
| `blast_acl::RestrictedAdminCap` | owned, `key` only | an operator, or the ACL during handover | use `sign_in_restricted` for the same role witness and nominate a successor for acceptance |
| `blast_acl::AdminWitness<Role>` | transaction-local value, `drop` only | the PTB that signed in | the one role `Role` in every consumer call that takes `&AdminWitness<Role>` |
| `package_version::Publication<OTW>` | owned, `key` only | the publisher, from the package's `init` until wrap | nothing but the one wrap of package `OTW` |
| `package_version::PackageVersion<OTW>` | shared, `key` only, created at wrap | nobody | the version and pause bits package `OTW`'s operations check |
| `blast_admin::package_admin::PackageAdmin<OTW>` | shared, `key` only, created at wrap | nobody | package `OTW`'s sealed `Publisher` (borrowed only by `OTW` itself) and `UpgradeCap`, and its delayed upgrade decisions |

`OTW` is the package's one-time witness type, named as in the framework's
`sui::package::claim<OTW: drop>`, for example the vault's
`blast_vault::blast_vault_package::BLAST_VAULT_PACKAGE`.

`ACL` fields: `super_admin_cap_id` (the one root cap that works), `admins` (a
map from `AdminCap` ID to a set of role type names), and `super_admin_transfer`
(a `delayed_action::DelayedAction<blast_acl::SuperAdminTransfer, address>` with a
fixed seven-day notice; see "Delayed values, actions, sets and maps"). Restricted
caps are not in `admins`. The dynamic field named by `blast_acl::RestrictedAdminsSlot`,
created with the first restricted grant, holds a table from cap ID to a
`blast_acl::RestrictedAdmin` with the holder and roles. Version 1 of this package reads only `admins`. For a
restricted cap its `grant_role`, `revoke_role`, `revoke_admin` and `admin_roles` abort with
code 1, its `is_admin` and `has_role` return false, and its `admin_count` leaves the cap out.
`is_admin`, `has_role`, `admin_roles` and `admin_count` of the latest package cover both.

Root manages membership, roles, its delayed transfer and optional recovery. Root
cannot sign in to any role and cannot call any consumer function. Every
operational action needs an `AdminCap` or `RestrictedAdminCap` holding the right role.

### Roles

A role is an ability-free struct. The ACL stores its type name with defining
IDs and type arguments: the address of the package that first declared it, then
module, struct and any type arguments. Same-named roles in different packages,
or with different type arguments, are different roles.

| Declared in | Roles | Used by |
| --- | --- | --- |
| `blast_admin::package_admin` | `blast_admin::package_admin::UpgradeAdmin<OTW>` (schedule, authorize and commit upgrades, schedule and execute immutability, change the upgrade notice), `blast_admin::package_admin::PauseAdmin<OTW>` (set pause bits), `blast_admin::package_admin::UnpauseAdmin<OTW>` (clear pause bits through the package's own unpause), `blast_admin::package_admin::CancelAdmin<OTW>` (cancel the pending upgrade action or notice change) | every upgradeable package, typed by its one-time witness `OTW` |
| `blast_core::blast_domain` | `blast_domain::TreasuryAdmin`, `blast_domain::FeeAdmin`, `blast_domain::ListingAdmin`, `blast_domain::VenueAdmin`, `blast_domain::RewardsAdmin`, `blast_domain::BuybackAdmin`, `blast_domain::AutoLpAdmin`, `blast_domain::CreatorAdmin`, `blast_domain::ClaimSignerAdmin`, `blast_domain::CancelAdmin` | the launch products, the vault and the migrators |
| `blast_sui::blast_sui_domain` | `blast_sui_domain::FeeAdmin` (schedule the redemption fee and its delay, and schedule the instant fee, epoch limit, reward multiplier and lookback together with 48 hours of notice), `blast_sui_domain::CancelAdmin` (cancel a scheduled change to the vault's delayed values), `blast_sui_domain::ValidatorAdmin` (manage validators and the admission delay), `blast_sui_domain::EmergencyRemovalAdmin` (remove a validator at once and give up rewards not yet posted), `blast_sui_domain::MetadataAdmin` (correct currency metadata and receipt Display fields) | Blast SUI |
| `blast_partners` | `blast_partners::blast_partners::PartnerAdmin` (register partners, schedule and cancel share and cap changes) | partners |
| `blast_boosts_core` | `blast_boosts_core::blast_boosts_core::VaultIssuer`, `blast_boosts_core::blast_boosts_core::RiskAdmin`, `blast_boosts_core::blast_boosts_core::ShutdownAdmin` | Boosts |

Three `CancelAdmin` roles exist by design: `blast_admin::package_admin::CancelAdmin<OTW>`
cancels one package's upgrade actions; `blast_domain::CancelAdmin` cancels product
proposals; `blast_sui_domain::CancelAdmin` cancels a scheduled change to the Blast SUI
vault's delayed values.

### Lifecycle

**Administrator.** `blast_acl::grant_admin` mints a roleless `AdminCap` to a
recipient. `blast_acl::grant_role` and `blast_acl::revoke_role` add or remove
one role at a time; a restricted cap takes roles from
`blast_acl::grant_restricted_role` instead. `blast_acl::revoke_admin` removes the cap's entry and all
its roles without needing the cap; the object remains but signs in to nothing.
`blast_acl::destroy_admin_cap` lets the holder delete its cap, live or revoked.
Transferring an `AdminCap` moves its roles with it, because the ACL tracks caps
by ID.

**Restricted administrator.** Use this option when the next holder must prove
control of the destination. The cap has no `store` ability. The same ACL manages
both cap types. Issuing a restricted cap leaves all existing grants in place.
To migrate, verify the replacement's roles and revoke the old grant by ID.

**Root transfer.** No nomination → nominated → confirmed (waiting seven days) →
ready → accepted. Root nominates with `blast_acl::begin_super_admin_transfer`. The
nominee has seven days to call `blast_acl::confirm_super_admin_transfer`, which
proves the address can sign and starts the delay. A new nomination replaces the
old one, confirmed or not. Root can cancel at any
time with `blast_acl::cancel_super_admin_transfer`, even after the delay. Seven days
after the confirmation the nominee calls `blast_acl::accept_super_admin_transfer`, which
mints a new `SuperAdminCap` to the nominee and makes the old one inert. The old
holder may then delete it with `blast_acl::destroy_retired_super_admin_cap`.

**Package.** Published (owned `Publication<OTW>`) → wrapped (shared
`PackageAdmin<OTW>` and `PackageVersion<OTW>`, version 1, every defined bit
paused) → unpaused by the package's own `unpause` → upgraded any number of
times (the new bytecode activates itself, which sets a strictly higher version) → optionally
immutable. This Admin version requires the compatible policy (0) at wrap.
Operators must still check the policy because older versions accept restricted
caps. A correctly enrolled cap stays compatible until `blast_admin::package_admin::make_immutable`
destroys it, the one terminal upgrade action. Narrowing is deliberately absent:
under an additive or dependency-only policy a release cannot change existing
modules, so it could not compile a higher version and could never activate.

### Operational constraints

The root recipient must prove control before publication. Recovery starts off. If root access
is lost without an enrolled signer or an existing transfer nomination, the
ACL can no longer add or revoke administrators or roles. Existing grants
continue to work. Use independently controlled multisigs for administration
and recovery. The contract checks addresses, so verify their signers and
thresholds separately. An `AdminCap` moves in one step with no acceptance
by the recipient, and `sign_in` checks the cap, not the sender: whoever can pass
the cap uses its roles, so a frozen cap would serve everyone. Root can revoke
any cap at once. An embedder of `delayed_map` must bound distinct
pending keys. `delayed_set` has no limit of its own, so its embedder must cap
admitted plus pending members. For delayed events, verify the package and expected `parent`
object ID before interpreting the key.

Use a constructible private package witness distinct from every one-time
witness in the package. Verify each successor's compiled version before
scheduling and again before commit. Reject a reused number, even if its first
build never activated. A repair waits the whole notice.
Keep the upgrade delay guarded before destroying authority. Verify the
consumer links to this Admin version and revoke the upgrade role at
destruction. Older Admin versions can still change the stored delay.

### Flows

Integrators cannot call admin functions. These flows explain what Blast does and
what each transaction leaves on chain.

#### Use a role in an admin PTB (Blast admin)

1. Call `blast_acl::sign_in<Role>` with an `AdminCap` or
   `blast_acl::sign_in_restricted<Role>` with a `RestrictedAdminCap`. Both take
   immutable references to the shared ACL and the owned cap. Both return
   `AdminWitness<Role>` only if the cap is live and holds the role.
2. Pass the witness by reference to each consumer call that names that role, in
   the same PTB, for example `blast_admin::package_admin::pause` with
   `AdminWitness<blast_admin::package_admin::PauseAdmin<OTW>>`. One witness serves
   any number of calls of the same role.
3. A PTB that needs two roles signs in twice. The witness drops at the end of
   the transaction; it cannot be stored or sent.

#### Grant or remove an administrator (root)

1. `blast_acl::grant_admin` with the shared `ACL`, the owned `SuperAdminCap`,
   and the recipient. For a restricted grant, use `grant_restricted_admin` with
   the ACL, root cap and intended recipient. It immediately deposits the new
   roleless cap at the ACL address and nominates that recipient in one call.
   Both grants emit `AdminGranted` with the cap ID and first custody address.
2. For an `AdminCap`, `blast_acl::grant_role` with type argument `Role` and the
   cap ID. For a restricted cap, `blast_acl::grant_restricted_role` with the same
   arguments and the address you expect to hold it. It aborts with code 37 unless
   that wallet holds the cap now, so grant only after the nominee accepts.
   `grant_role` aborts with code 36 for a restricted cap. Both emit
   `AdminRoleGranted`. Repeat per role. Version 1 of `grant_role` stays callable
   and aborts with code 1 for a restricted cap.
3. To remove: `blast_acl::revoke_role` (one role, emits `AdminRoleRevoked`) or
   `blast_acl::revoke_admin` (the whole cap, emits `AdminRevoked` with the roles
   it held). Call the latest package: version 1 cannot revoke a restricted cap.

#### Hand over a restricted administrator

1. The initial grant already starts a handover. For later transfers, the holder
   calls `blast_acl::begin_restricted_admin_transfer` with the ACL, the owned
   cap by value and the recipient. Verify the address before sending.
2. Sui Transfer to Object (TTO) places that cap at the shared ACL's address.
   Read the cap by its original ID to inspect `pending_transfer.sender` and
   `pending_transfer.recipient`. The ID stays registered. Root can still remove
   roles or revoke it, but no role can be added. Neither wallet can sign in with
   that cap while it is in custody.
3. In a separate transaction, pass the mutable ACL and the current cap as
   `sui::transfer::Receiving<RestrictedAdminCap>`. Only the nominee may call
   `accept_restricted_admin_transfer`. Only the depositor may call
   `cancel_restricted_admin_transfer`. There is no timer. Either call clears
   the nomination and delivers the same cap to the caller, with the roles
   currently registered under its ID.
   Roles revoked during custody stay revoked. An initial grant is deposited
   without roles, so cancelling it returns a roleless cap to the root signer.
   Roles follow the cap ID, so `grant_restricted_role` names the wallet meant to
   receive a role and aborts if a cancellation returned the cap to another one.
4. To withdraw access entirely, root calls `revoke_admin` by ID. This blocks
   acceptance, cancellation and future sign-ins. Anyone can delete a revoked
   cap in ACL custody with `destroy_revoked_restricted_admin_cap` and its
   receiving input. For a wallet-held cap the holder can use
   `destroy_restricted_admin_cap` before or after revocation.

#### Transfer root (root, then nominee)

1. Root calls `blast_acl::begin_super_admin_transfer` with the recipient and
   `Clock` at `0x6`. Emits `blast_admin_events::SignerNominated<blast_acl::SuperAdminTransfer>`
   with the nominee and `expires_at_ms`. For a replaced nominee it first emits
   `blast_admin_events::SignerNominationRemoved` or, once confirmed,
   `delayed_action::ActionCancelled`.
2. Before `expires_at_ms`, the nominee's address calls
   `blast_acl::confirm_super_admin_transfer` with the `ACL` and `Clock`. Later calls
   abort with code 38. Emits
   `delayed_action::ActionScheduled<blast_acl::SuperAdminTransfer, address>` with the
   nominee and `ready_at_ms`. For delayed events, require the Admin package
   and the shared ACL's object ID in `parent` before acting on the nomination.
   Version 1 of `begin_super_admin_transfer` stays callable and schedules without a
   confirmation. Version 1 of `cancel_super_admin_transfer` leaves an unconfirmed
   nomination open, so its nominee can still confirm before `expires_at_ms`. Root must
   call the latest package for both; its cancellation ends the nomination too.
3. At or after `ready_at_ms`, the nominee's address calls
   `blast_acl::accept_super_admin_transfer` with the `ACL` and `Clock`. Emits
   `delayed_action::ActionApplied`. Confirm the handover with the Admin package's
   `blast_admin_events::SuperAdminTransferred`, which records the old and new
   cap IDs and the recipient.
4. The old holder may call `blast_acl::destroy_retired_super_admin_cap`. Emits
   `SuperAdminCapDestroyed`.

#### Recover a lost root (optional)

1. While the current root can sign, the cap holder calls
   `blast_acl::set_recovery_authority` with the shared ACL, the active
   `SuperAdminCap`, `some(address)` and `Clock` to nominate a separate signer. That signer
   calls `blast_acl::accept_recovery_authority` with the ACL and `Clock` within seven days
   to enroll, which proves the address can sign. Until it accepts, any signer already
   enrolled stays live. Acceptance replaces that signer. It aborts with code 17 while
   that signer has a recovery in progress, so a late acceptance cannot stop a recovery
   after the root is lost. A successor nomination that lapsed unconfirmed does not count. A live root cancels that recovery first, or disables recovery.
   Name the enrolled signer again to withdraw the outstanding nomination and change
   nothing else. Nominating and ending a nomination emit
   `blast_admin_events::SignerNominated` and `blast_admin_events::SignerNominationRemoved`
   with `blast_acl::RecoveryAuthority`.
   Pass `none` to disable recovery at once. It drops the nomination, the enrolled
   signer and its pending proposal. To cut off a suspect signer, disable first,
   then nominate. A root change also drops the nomination. Enrollment gives the
   signer no roles or direct administrative powers.
2. Only the enrolled signer can call `blast_acl::begin_super_admin_recovery` with the
   ACL, successor address and `Clock` at `0x6`. The successor confirms within seven
   days with `blast_acl::confirm_super_admin_recovery`, which starts a fresh
   30 days. Monitor
   `blast_admin_events::SignerNominated<blast_acl::SuperAdminRecovery>` and `delayed_action::ActionScheduled<blast_acl::SuperAdminRecovery, address>`
   for the trusted ACL ID. Its key records the enrolling root cap ID and signer.
3. Until acceptance, even after the deadline, the active cap holder can call
   `blast_acl::cancel_super_admin_recovery` with the ACL and cap. The enrolled
   signer can call `blast_acl::withdraw_super_admin_recovery` with the ACL.
   Neither operation cancels an ordinary seven-day nomination.
4. Only the nominee may call `blast_acl::accept_super_admin_recovery` with the
   ACL and `Clock` at or after the deadline. This cancels any ordinary nomination,
   issues a fresh root cap and retires the old cap. No signature from the lost
   root is needed. Either kind of root change ends recovery enrollment.
   The new root must opt in again. A root change through version 1 of this package
   leaves the old enrollment in storage, inert and without closing events. The new
   root can delete it with `set_recovery_authority` and `none`.

#### Publish and wrap a package (publisher)

1. In `init`, call `package_version::new_publication_with_witness` with the
   package's one-time witness, a reusable package witness value, the valid
   pause bits and the transaction context. Zero defines no pause bits.
   Only the package should construct that second witness. Use a private
   constructor or a package-only helper that also works after publication.
   The call claims the `Publisher` and records the exact type of the second
   witness with its defining IDs. The package supplies a fresh value of
   that type to activate upgrades, clear pause bits, borrow its `Publisher`
   or end upgrades. Call `package_version::keep` to send the resulting
   `Publication<OTW>` to the publisher. The deprecated
   `package_version::new_publication` always aborts with code 28 in this
   version of Admin. Update the initializer before publishing.
2. In the publication PTB the publisher calls
   `blast_admin::package_admin::wrap` with that `Publication` and the fresh
   `UpgradeCap`. Wrap aborts with code 10 unless the cap belongs to the OTW's
   package, is still at version 1 with no outstanding ticket and has the
   compatible policy (0). It seals both capabilities in the new
   `PackageAdmin<OTW>` with a 48-hour upgrade notice (emits `PackageAdminCreated`)
   and shares it beside the
   `PackageVersion<OTW>` with every defined bit paused.

#### Upgrade a package (Blast admin)

1. Sign in with `UpgradeAdmin<OTW>` and call
   `blast_admin::package_admin::schedule_upgrade` with the shared
   `PackageAdmin<OTW>`, the witness, the 32-byte digest and `Clock`. It replaces
   any pending action or notice change and is ready after the applied notice.
   It aborts with code 12 once the package is immutable and with code 11 for a
   digest that is not 32 bytes.
2. After the notice, in one PTB: sign in again;
   `blast_admin::package_admin::authorize_upgrade` with the same digest and
   `Clock` consumes the ready action (code 22 when it is not the upgrade of that
   digest) and returns an `UpgradeTicket` under the cap's current policy (emits
   `UpgradeAuthorized`); the native `Upgrade` command returns an
   `UpgradeReceipt`; `blast_admin::package_admin::commit_upgrade` takes the
   `PackageAdmin<OTW>`, the witness and the receipt, and commits the receipt into
   the sealed cap (emits `UpgradeCommitted`). The version does not move, so the
   old bytecode keeps serving. Any failure rolls back the whole upgrade.
3. In a later transaction, sign in and call the new package's own
   `activate_upgrade` with the `PackageAdmin<OTW>`, the witness and the
   `PackageVersion<OTW>` by mutable reference. The launchpad's is
   `blast_fun::blast_fun::activate_upgrade`. It passes its package witness and its
   compiled version to `blast_admin::package_admin::activate_upgrade`, which aborts
   with code 26 for any other witness type, with code 12 once the package is
   immutable, with code 27 unless that version exceeds the stored one, and with
   code 39 when it exceeds it by more than 100. It
   then advances the stored version (emits `VersionAdvanced`). Several packages can
   activate in one transaction.

After activation, calls with an older number abort with code 9. A repair can
skip a rejected version, for example from 1 to 3. Never reuse a committed
number. Any build matching the live version can serve immediately. Check the
version and scheduled digest before commit and activate only the reviewed ID.

`blast_admin::package_admin::commit_upgrade_and_advance` is deprecated and always
aborts with code 28. Version 1 of this package stays callable, and its version of
that call still moves the stored version with no check; do not use it.

`blast_admin::package_admin::schedule_make_immutable` and
`blast_admin::package_admin::make_immutable` destroy the `UpgradeCap` the same
way (emits `UpgradeCapDestroyed`); the `Publisher` stays sealed. Once the cap is
destroyed, both schedule calls abort with code 12. `make_immutable` also takes
a value of the package witness and the `PackageVersion<OTW>`, and aborts with
code 26 for any other type before it consumes the action. Only the package's
own code can therefore end its upgrades. It aborts with code 35 while a committed
release awaits activation, because that release could then never activate. The
check compares the `UpgradeCap` version with the recorded one. An activation is
recorded only when exactly one release was committed since the last recorded one,
because the package cannot prove which committed build is activating. Otherwise
`UpgradeAdmin<OTW>` calls
`blast_admin::package_admin::waive_activation` (emits `ActivationWaived`) with the
`UpgradeCap` version it means. It gives up every release up to that version that has not
activated, and aborts with code 9 once a newer release is committed. That covers a rejected release, and a
repair that skipped one. Once a release was skipped, every later release needs the
waiver before immutability. A
package that upgraded through an earlier Admin version has no record, and the
Boosts adapter activates through its own Protocol, so both need the waiver. The
check protects a package once it links this Admin version. Each package that may end them wraps
the call in a thin function that first runs
`package_version::assert_current(constants::version!())`, so only its live
bytecode can: the vault does, with `blast_vault::blast_vault_package::make_immutable`.
The launchpad, presale, migrators, Blast SUI and orders are upgradeable and have no such
wrapper; one of their upgrades must add it before they can be made immutable.
Their `UpgradeAdmin` can still call
`blast_admin::package_admin::schedule_make_immutable`, but that action can never
be applied: `blast_admin::package_admin::cancel_upgrade_action` cancels it, and
scheduling an upgrade or a new notice replaces it.
`blast_admin::package_admin::schedule_upgrade_delay` proposes only a new notice,
which anyone applies with `blast_admin::package_admin::apply_upgrade_delay` once
ready; `blast_admin::package_admin::cancel_upgrade_action` (`CancelAdmin<OTW>`)
discards whatever is pending, even when ready.
Once the cap is destroyed, scheduling or applying a delay change aborts
with code 12. Cancellation remains available for a legacy proposal.

#### Pause and unpause a package (Blast admin)

1. `blast_admin::package_admin::pause` with the `PackageVersion<OTW>` by mutable
   reference, the `PauseAdmin<OTW>` witness and the bits sets them at once and emits
   `blast_admin_events::Paused`.
2. Clearing goes through the package's own `unpause`, which checks the current
   version, the package's own configuration notices and the core treasury's, then calls
   `blast_admin::package_admin::clear_pause_bits` with the `PackageAdmin<OTW>`, the
   `UnpauseAdmin<OTW>` witness, a value of the package witness type pinned at
   publication, the `PackageVersion<OTW>`, and the bits. Any other type aborts with
   code 25, including every other droppable type the package defines or returns,
   so an `UnpauseAdmin<OTW>` cannot skip the package's own checks by calling
   `blast_admin` directly. While the cap exists, a zero applied or proposed
   upgrade notice aborts with code 23. Once immutable, the package skips
   only this upgrade notice check. Success emits `blast_admin_events::Unpaused`.

Pause and unpause requests must name nonzero bits the package defines (code 19)
and must change at least one bit (code 20); the witness and notice checks come
first. `package_version::assert_not_paused` aborts with code 21 while an
operation's bit is set; it is a mask check only, so a bit the package never
defined never aborts.

An upgrade that guards a new flow with a new bit must declare it first, or that
flow cannot be paused. The package wraps
`blast_admin::package_admin::declare_pause_bits` in its own function, which checks its
version and passes its package witness. It takes the `PackageVersion<OTW>` by mutable
reference, the `UpgradeAdmin<OTW>` witness and the new bits, and emits
`blast_admin_events::PauseBitsDeclared`. It aborts with code 19 for zero bits or any bit
already defined. Each new bit starts clear. No Blast package exposes this call today.

#### Borrow the package's Publisher (the package's own code)

`blast_admin::package_admin::publisher` takes the shared `PackageAdmin<OTW>`, a value
of `OTW`'s package witness and the shared `PackageVersion<OTW>`, and returns
`&Publisher`: the one the `OTW` value claimed at publication. Only `OTW`'s
own modules can construct that witness, so only package `OTW` can borrow its
Publisher, for example to create a `sui::display::Display` or a transfer policy
for its own types inside one of its functions. Any other type aborts with code
26. `blast_admin::package_admin::publisher_mut` is the same call returning
`&mut Publisher`, for framework calls that take one, such as
`sui::display_registry::new_with_publisher`; it checks the same witness and
aborts with the same code 26 (`EWrongPackageWitness`). A `Publisher` has no `drop`, so neither reference
can overwrite or burn it, and the pinned framework has no call that moves a
value out from behind a mutable reference. Should a later framework add a
generic swap, only package `OTW` itself, the holder of its witness, could use it,
and the Publisher would then leave this PackageAdmin; no other caller can.

### Version

Every protected call of an upgradeable package passes its shared
`PackageVersion<OTW>` and runs `package_version::assert_current` with the
version compiled into that bytecode, which aborts with code 9 unless it
equals the stored one. The version starts at 1 at wrap. The upgraded admin
sets it to a strictly higher number in `blast_admin::package_admin::activate_upgrade`.
The original v1 commit path can also advance it without successor activation.
`VersionAdvanced<OTW>` carries `container_id` (the `PackageVersion<OTW>`
ID), `original_package_id`, and the old and new versions. Integrators pass
the version object as a shared, immutable input to every call that takes it and
must use the reviewed package ID serving the active version.

### Delayed values, actions, sets and maps

The delayed modules are a timelock in the Compound/OpenZeppelin sense: schedule,
wait the applied notice, then apply; cancellable until applied. Each module owns
one type; consumers store four:

| Type | Holds | Used for |
| --- | --- | --- |
| `delayed::Delayed<K, T>` | an applied `value`, its applied `delay_ms`, at most one `delayed::Proposal<T>` | fees, shares, treasuries, destinations, fee splits |
| `delayed_action::DelayedAction<K, A>` | an applied `delay_ms`, at most one `delayed::Proposal<delayed_action::Change<A>>` | one-shot actions: upgrades, immutability, creator-cap reassignment, holder-reward rounds, the root transfer |
| `delayed_set::DelayedSet<K, E>` | admitted `members`, an applied `delay_ms`, pending admissions, each with a fixed `delayed::Deadline`, at most one proposed next delay (a `delayed::PendingDelay`) | witness and venue allowlists, the launchpad's account-claim signer keys |
| `delayed_map::DelayedMap<K, E, V>` | applied values by entry `E` in a `Table`, one applied `delay_ms`, at most one pending change per entry with a fixed `delayed::Deadline`, at most one proposed next delay (a `delayed::PendingDelay`) | keyed values such as per-coin overrides |

Every value carries a `parent` (the ID of the object that stores it) and a `key`
of type `K`. `delayed::new`, `delayed_action::new`, `delayed_set::new` and
`delayed_map::new` derive `parent` from the supplied object's `&UID`.
Different objects can use the same key. For example, a delayed action on
another object can carry the `blast_acl::SuperAdminTransfer` key. Its events
describe that object's action, independent of the ACL.

Rules shared by all four:

- **Old notice governs.** Every proposal is ready at its scheduling time plus the
  notice applied then. A shorter notice, zero included, waits the applied one.
- **Explicit application.** Nothing changes until `delayed::apply`,
  `delayed_action::take_action`, `delayed_set::apply_add`, `delayed_map::apply`,
  or a notice `apply_delay` consumes a ready proposal. Readiness alone changes no
  value. Reads need no Clock, except the `is_ready` and `is_delay_ready`
  predicates, which answer whether the matching apply would succeed now.
- **Cancellation until applied.** `delayed::cancel`, `delayed_action::cancel`,
  `delayed_set::cancel_add`, `delayed_map::cancel` and the notice cancels work
  even after readiness. Scheduling over a pending proposal cancels it and
  restarts the full applied notice.
- **Zero-notice bootstrap.** A notice can start at zero, so a schedule and its
  apply in one PTB act as a setter. Raising a notice from zero applies at once.
  There is no other mutation path. `delayed::is_guarded`, `delayed_action::is_guarded`,
  `delayed_set::is_guarded` and `delayed_map::is_guarded` report whether every
  change still to come waits a nonzero notice (for a set or map, also that no
  admission or entry change is pending); each package's `unpause` requires it of
  its policies and of the core treasury destination.
- **Ceiling.** No notice exceeds `delayed::max_delay_ms` (2,592,000,000 ms, 30
  days): constructors and every proposed next notice abort with code 15 above it,
  so any notice can always be changed again.
- **No-op rejection.** A `Delayed` proposal that changes neither value nor notice,
  a notice proposal equal to the applied notice, admitting a current member, and
  a map change to the entry's applied or pending value abort with code 16. Only the
  map refuses a repeat of the pending proposal; the other types restart its notice.
- **No expiry.** A ready proposal stays ready until it is applied or cancelled, and
  raising a notice does not move a deadline already set. Where applying is open to
  anyone, anyone can apply it at any later time. Apply or cancel each proposal soon
  after it is ready, and cancel pending admissions before raising a set's notice.
- **Overflow.** Scheduling and application abort with code 15 when a notice exceeds
  the ceiling, or a deadline or the next notice would not fit in a `u64` millisecond
  timestamp.
- **Destruction.** `delayed::destroy`, `delayed_action::destroy`,
  `delayed_set::destroy` and `delayed_map::destroy` delete a value whose parent is
  being deleted. Each aborts with code 17 while anything is pending, so every
  proposal ends in an event, and emits its module's `Destroyed` event.
  Destroying a set ends its remaining memberships. A map must be empty.

`Delayed`: `delayed::schedule` proposes a value and the next notice together;
`delayed::schedule_value` keeps the notice; `delayed::schedule_delay` keeps the
value. `delayed::assert_ready` checks readiness without changing anything, so an
embedding module can settle accrued economics under the applied value before `delayed::apply`.

`DelayedAction`: `delayed_action::schedule` proposes an action under the applied
notice; `delayed_action::schedule_delay` proposes only a notice change.
`delayed_action::take_action` returns a ready action to its embedding module and aborts with
code 18 when the proposal is a notice change; `delayed_action::apply_delay` does
the reverse. `delayed_action::Change` is `Action(A)` or `Delay`.

`DelayedSet`: `delayed_set::schedule_add` snapshots a member's deadline from the
applied notice; a later notice change never moves it. `delayed_set::apply_add`
admits a ready member; `delayed_set::remove` removes a member and discards its
pending admission at once (removal is never delayed). `delayed_set::SetChange` is
`Admission(E)` or `Delay`.

`DelayedMap`: `delayed_map::schedule` proposes setting an entry to a value, or
clearing it with none, and snapshots its deadline from the applied notice; a
later notice change never moves it. Clearing is a delayed change like any other.
`delayed_map::apply` sets or clears a ready entry. `delayed_map::MapChange` is
`Entry { entry, value }` or `Delay`.

Each map can have changes pending for up to 32 distinct keys, including clears.
Replacing a proposal with a different value reuses its slot and restarts the delay.
Proposing the pending value again aborts with code 16; to restart its delay, cancel
it first. At capacity, call
`delayed_map::cancel` or apply a ready change before scheduling another key.
Applied entries and the separate delay proposal do not count toward the limit.
Older Admin versions allow more than 32 pending keys. After upgrading, bring
the count below 32 before adding a new key. Keep keys and values small because
pending proposals share the parent object's storage.

A map cannot list its keys. An embedder that may destroy it must be able to supply
the key of every applied entry, from a key type it can construct again or from its
own record. The `delayed_map::MapApplied` events also name each key.

Before calling `delayed_map::destroy`, resolve pending entry and notice changes
(code 17). For each remaining key, call `delayed_map::schedule` with
`none`, wait for its deadline, then call `delayed_map::apply`. Check that
`delayed_map::length` is zero. If any entries remain, `sui::table` aborts with
`ETableNotEmpty` (code 0). Follow the same cleanup steps on older Admin versions
that allow deleting a nonempty map, or the entries and their storage rebates
become unreachable.

#### Delayed readers

Every reader is read-only. The same name means the same concept on every type.

| Concept | `Delayed` | `DelayedAction` | `DelayedSet` | `DelayedMap` |
| --- | --- | --- | --- | --- |
| parent object ID, key | `delayed::parent`, `delayed::key` | `delayed_action::parent`, `delayed_action::key` | `delayed_set::parent`, `delayed_set::key` | `delayed_map::parent`, `delayed_map::key` |
| applied state | `delayed::value` | none | `delayed_set::contains`, `delayed_set::members`, `delayed_set::length` | `delayed_map::value`, `delayed_map::contains`, `delayed_map::length` |
| applied delay | `delayed::delay_ms` | `delayed_action::delay_ms` | `delayed_set::delay_ms` | `delayed_map::delay_ms` |
| pending proposal | `delayed::pending` | `delayed_action::pending`, `delayed_action::pending_action` | `delayed_set::is_pending`, `delayed_set::admission_deadline`, `delayed_set::admission_ready_at_ms`, `delayed_set::pending_count` | `delayed_map::is_pending`, `delayed_map::pending`, `delayed_map::entry_ready_at_ms`, `delayed_map::pending_count` |
| ready now | `delayed::is_ready` | `delayed_action::is_ready` | `delayed_set::is_ready` (per member) | `delayed_map::is_ready` (per entry) |
| pending delay change | in `delayed::pending` | `delayed_action::pending_delay`, `delayed_action::is_delay_ready` | `delayed_set::pending_delay`, `delayed_set::is_delay_ready` | `delayed_map::pending_delay`, `delayed_map::is_delay_ready` |
| guarded | `delayed::is_guarded` | `delayed_action::is_guarded` | `delayed_set::is_guarded` | `delayed_map::is_guarded` |

Value types: `delayed::Proposal` exposes `delayed::proposal_value`,
`delayed::proposal_delay_ms` and `delayed::proposal_ready_at_ms` (also as `value`,
`delay_ms` and `ready_at_ms` on the value); `delayed::PendingDelay`, a proposed next
delay, exposes `delayed::pending_delay_ms` and `delayed::pending_delay_ready_at_ms`
(also as `delay_ms` and `ready_at_ms`); `delayed::Deadline`, the fixed deadline of a
pending admission or entry change and the applied delay it was scheduled under, exposes
`delayed::deadline_delay_ms` and `delayed::deadline_ready_at_ms` (also as `delay_ms`
and `ready_at_ms`); `delayed_map::EntryProposal` exposes
`delayed_map::entry_proposal_value` (none clears) and
`delayed_map::entry_proposal_deadline`; `delayed_action::action`,
`delayed_set::member`, `delayed_map::changed_entry` and
`delayed_map::changed_value` read a change, each none for a delay change.
`delayed_map::changed_value` returns `Option<Option<V>>`: `some(some(v))` sets
the entry to `v` and `some(none)` clears it.

The launchpad's account-claim signer keys are a `DelayedSet`: ClaimSignerAdmin's admissions wait
the set's notice, so a compromised ClaimSignerAdmin cannot sign claims without warning, and its
revocations are immediate. ACL administrator and role grants remain immediate.

### Time rules

- Root transfer delay: 604,800,000 ms (seven days) from the nominee's confirmation, fixed in the published code. It
  bounds only this call. Root could also change through an upgrade of `blast_admin`,
  after the UpgradeCap manager's 48-hour notice (its `UpgradeRequested` event). The
  nominee may accept from the first transaction whose `Clock` reads
  `ready_at_ms` or later.
- Recovery waits a fixed 2,592,000,000 ms (30 days) from the successor's confirmation. It never executes automatically.
- A nominee of a root transfer or recovery, and a nominated recovery signer, must
  answer within 604,800,000 ms (seven days). From `expires_at_ms` on, the call aborts
  with code 38 and a new nomination is needed.
- The root transfer is a `DelayedAction` with no notice-change path. Accepting
  consumes the nomination; cancelling or replacing it through the latest package
  discards the old nominee, so a replaced, cancelled, or already accepted nominee can
  never accept. Version 1 cancels or replaces only a scheduled transfer.
- Upgrade and immutability actions wait the package's upgrade notice, 172,800,000
  ms (48 hours) from wrap until an applied notice change.
- Grants, revocations, role changes and pauses take effect in the same transaction,
  with no notice: root can give any role to any cap at once.

### Reading state

Off-chain readers can read object content over RPC or replay events.
For recovery, read the canonical ACL's dynamic field named by
`blast_acl::RecoverySlot`. Treat a missing field or a `key.root_id` different
from the current `super_admin_cap_id` as disabled. Otherwise `key.authority`
is the enrolled signer. Its pending action gives the confirmed nominee and
`ready_at_ms` gives the earliest acceptance time. A signer can be enrolled
without a pending nomination.

Unconfirmed nominations sit in fields named by `blast_acl::NominationSlot<Path>`, where `Path` is
`blast_acl::SuperAdminTransfer`, `blast_acl::SuperAdminRecovery` or
`blast_acl::RecoveryAuthority` (a signer to enroll). Each holds a `blast_acl::Nomination` with `root_id`,
`nominee` and `expires_at_ms`. Ignore one whose `root_id` differs from the current
`super_admin_cap_id` or whose window has ended.

- ACL: `blast_acl::super_admin_cap_id` (the active root; any other
  `SuperAdminCap` is inert), `blast_acl::is_admin`, `blast_acl::has_role`,
  `blast_acl::admin_roles` (aborts with code 1 for an unknown cap),
  `blast_acl::admin_count`, `blast_acl::super_admin_transfer` (the root transfer's
  `DelayedAction`, whose `pending` holds `Action(nominee)` and its `ready_at_ms` once confirmed),
  and the fixed `blast_acl::max_roles_per_admin` and
  `blast_acl::super_admin_transfer_delay_ms`. Role type-name strings use 64
  lowercase hex characters for the address, without `0x`.
- Package version: `package_version::version`, `package_version::valid_pause_bits`,
  `package_version::paused`, `package_version::is_paused` (any of the given bits
  set) and `package_version::package_witness`; a `Publication` exposes
  `package_version::publication_valid_pause_bits` and
  `package_version::publication_package_witness` and
  `package_version::publication_publisher_id`.
- Package administration: `blast_admin::package_admin::upgrade_delay_ms`,
  `blast_admin::package_admin::pending_upgrade` (read its action with
  `delayed_action::action` and the digest with
  `blast_admin::package_admin::upgrade_digest`, none for immutability),
  `blast_admin::package_admin::is_upgrade_delay_guarded` (always true once
  immutable, even if the stored delay or a legacy proposal reads zero),
  `blast_admin::package_admin::has_upgrade_cap`,
  `blast_admin::package_admin::upgrade_cap_id`,
  `blast_admin::package_admin::current_package_id`,
  `blast_admin::package_admin::upgrade_cap_version` and
  `blast_admin::package_admin::upgrade_policy` (each none once immutable),
  `blast_admin::package_admin::publisher_id`, and
  `blast_admin::package_admin::initial_upgrade_delay_ms`.

`ACL`, `PackageVersion` and `PackageAdmin` are shared for the life of the
protocol and have no destructor; a `Publication` has none either, because its
one exit, wrap, keeps the Publisher in custody. `AdminCap`, `RestrictedAdminCap` and a retired
`SuperAdminCap` have their destroy calls above.

### Events

All `blast_admin` events are emitted directly (no envelope). ACL, version and
PackageAdmin events come from module `blast_admin_events` and carry no ACL ID because
there is one ACL. Delayed lifecycle events come from the module that owns the
type (`delayed`, `delayed_action`, `delayed_set` or `delayed_map`), are generic in
the embedding module's key `K` and the value, action, member or entry types, and carry
`parent` and `key`. Each map event's `change` names its entry.

For delayed events, verify the package and module, then compare `parent`
with the expected object ID from the trusted deployment. Ignore a mismatch
even if the key matches. For root transfers and recovery, use the shared
ACL's ID. Only then interpret the key and update the pending action.
The separate `blast_admin_events::SuperAdminTransferred` event has no
`parent` field.

| Event | Emitted by | Use |
| --- | --- | --- |
| `blast_admin_events::AdminGranted` | `grant_admin`, `grant_restricted_admin` | cap ID and initial custody address (the ACL for a restricted grant) |
| `blast_admin_events::AdminRoleGranted` / `blast_admin_events::AdminRoleRevoked` | `grant_role`, `grant_restricted_role` / `revoke_role` | role added or removed (`role` is the type name) |
| `blast_admin_events::AdminRevoked` | `revoke_admin` | cap removed with the roles it held |
| `blast_admin_events::AdminDestroyed` | `destroy_admin_cap`, `destroy_restricted_admin_cap`, `destroy_revoked_restricted_admin_cap` | cap deleted; `was_active` and the roles it still held |
| `blast_admin_events::RestrictedAdminNominated` | `grant_restricted_admin`, `begin_restricted_admin_transfer` | cap ID, depositor and nominee while the ACL holds the cap |
| `blast_admin_events::RestrictedAdminTransferCancelled` | `cancel_restricted_admin_transfer` | restore the recorded depositor and clear the nomination for this cap ID |
| `blast_admin_events::RestrictedAdminTransferred` | `accept_restricted_admin_transfer` | same cap ID and accepting recipient, clear the nomination |
| `blast_admin_events::SignerNominated` | `begin_super_admin_transfer`, `begin_super_admin_recovery`, `set_recovery_authority` | typed by path: the active root cap ID, the nominee and `expires_at_ms` |
| `blast_admin_events::SignerNominationRemoved` | the matching confirm or accept call, a replacement, a cancellation, or a root change | the nomination ended; a following `ActionScheduled` or `ActionCreated` shows it was confirmed |
| `blast_admin_events::SuperAdminTransferred` | `accept_super_admin_transfer`, `accept_super_admin_recovery` | old and new root cap IDs, recipient |
| `blast_admin_events::SuperAdminCapDestroyed` | `destroy_retired_super_admin_cap` | retired root deleted |
| `blast_admin_events::PackageAdminCreated` | `blast_admin::package_admin::wrap` | `PackageAdmin<OTW>` created: Publisher, cap, package, UpgradeCap version, policy |
| `blast_admin_events::PackageVersionCreated` | `blast_admin::package_admin::wrap` | `PackageVersion<OTW>` created beside its `PackageAdmin<OTW>` (`package_admin_id`): defined and paused bits, package witness, version 1 |
| `blast_admin_events::UpgradeAuthorized` | `blast_admin::package_admin::authorize_upgrade` | the exact digest authorized, from `current_package_id` |
| `blast_admin_events::UpgradeCommitted` | `blast_admin::package_admin::commit_upgrade` | new package ID and UpgradeCap version |
| `blast_admin_events::VersionAdvanced` | `blast_admin::package_admin::activate_upgrade` or v1 `commit_upgrade_and_advance` | version bump of package `OTW`. Check the transaction target to identify the path |
| `blast_admin_events::ActivationWaived` | `blast_admin::package_admin::waive_activation` | the release at this UpgradeCap version no longer blocks immutability; the live version did not move |
| `blast_admin_events::UpgradeCapDestroyed` | `blast_admin::package_admin::make_immutable` | final UpgradeCap version and policy |
| `blast_admin_events::PauseBitsDeclared` | `blast_admin::package_admin::declare_pause_bits` | new bits, all clear, and the resulting mask of defined bits |
| `blast_admin_events::Paused` | `blast_admin::package_admin::pause` | bits set on package `OTW`'s version and the resulting mask; the one pause event of every package |
| `blast_admin_events::Unpaused` | `blast_admin::package_admin::clear_pause_bits` | bits cleared and the resulting mask |
| `delayed::DelayedCreated` | `delayed::new` | initial value and notice |
| `delayed::DelayedScheduled` / `delayed::DelayedCancelled` | schedule, replace, cancel | proposed value, next notice, `ready_at_ms` |
| `delayed::DelayedApplied` | `delayed::apply` | previous and new value, applied notice |
| `delayed::DelayedDestroyed` | `delayed::destroy` | the setting ends |
| `delayed_action::ActionCreated` | `delayed_action::new` | initial notice |
| `delayed_action::ActionScheduled` / `delayed_action::ActionCancelled` | action or notice proposals | `change`, notice in force once applied, `ready_at_ms` |
| `delayed_action::ActionApplied` | `delayed_action::take_action`, `delayed_action::apply_delay` | `change` and the notice now applied |
| `delayed_action::ActionDestroyed` | `delayed_action::destroy` | the action slot ends |
| `delayed_set::SetCreated` | `delayed_set::new` | initial notice |
| `delayed_set::SetScheduled` / `delayed_set::SetCancelled` | admission or notice proposals; a removal cancels a pending admission | `change`, the notice an admission waits or the proposed notice, `ready_at_ms` |
| `delayed_set::SetApplied` | `delayed_set::apply_add`, `delayed_set::apply_delay` | `change` and the notice it waited or now applied |
| `delayed_set::MemberRemoved` | `delayed_set::remove` | member removed at once |
| `delayed_set::SetDestroyed` | `delayed_set::destroy` | the set and its members end |
| `delayed_map::MapCreated` | `delayed_map::new` | initial notice |
| `delayed_map::MapScheduled` / `delayed_map::MapCancelled` | entry or notice proposals | `change` (entry and value, none to clear), the notice an entry change waits or the proposed notice, `ready_at_ms` |
| `delayed_map::MapApplied` | `delayed_map::apply`, `delayed_map::apply_delay` | `change` and the notice it waited or now applied |
| `delayed_map::MapDestroyed` | `delayed_map::destroy` | the empty map was deleted |

Every upgrade event names the package's `original_package_id`, except
`UpgradeAuthorized`, which names the `current_package_id` the digest upgrades
from. Replaying the ACL events in order reconstructs every administrator and every root
transfer exactly. `ACL` creation emits only the root transfer's
`delayed_action::ActionCreated`, so the first root cap's ID comes from the publish
transaction's created objects (or the first `SuperAdminTransferred`, as
`previous_super_admin_cap_id`). For recovery, track the `SuperAdminRecovery` key on
`ActionCreated`, `ActionScheduled`, `ActionCancelled`, `ActionApplied` and
`ActionDestroyed`. Discard enrollment, pending recovery and every unconfirmed
nomination whenever the active root ID changes. Older package versions can rotate root without
emitting a recovery cancellation or deleting the old field.

### Aborts

Codes are plain `u64` values raised in the `blast_admin` module named. An error a
delayed type raises in its own call is located in that type's module; readiness
and overflow checked through the shared deadline rules are located in `delayed`.

| Code | Name | Module | Cause and fix |
| --- | --- | --- | --- |
| 0 | `EInvalidSuperAdminCap` | `blast_acl` | the root cap is not the active one |
| 1 | `EInvalidAdminCap` | `blast_acl` | administrator cap ID revoked, retired or unknown |
| 2 | `EInvalidAdminRecipient` | `blast_acl` | `grant_admin` to `0x0` or restricted nomination to zero, self or the ACL |
| 3 | `EAdminRoleCapacityReached` | `blast_acl` | the cap already holds 32 roles |
| 4 | `EAdminRoleAlreadyGranted` | `blast_acl` | the cap already holds the role |
| 5 | `EAdminRoleNotGranted` | `blast_acl` | `sign_in`, `sign_in_restricted` or `revoke_role` for a role the cap does not hold; grant it first or use the right role type |
| 6 | `EInvalidSuperAdminRecipient` | `blast_acl` | nominee is `0x0` or the sender; or publish with `blast_acl_root` left at `0x0` |
| 7 | `ENotPendingSuperAdminRecipient` | `blast_acl` | confirm or accept from an address that is not the nominee, or with no nomination at that step; an accept needs the confirmation first; checked before readiness |
| 8 | `ESuperAdminCapStillActive` | `blast_acl` | destroying the active root |
| 9 | `EVersionMismatch` | `package_version` | use the approved active package ID. A committed successor may still await activation |
| 9 | `EVersionMismatch` | `blast_admin::package_admin` | `waive_activation` names an UpgradeCap version other than the current one; a newer release was committed |
| 10 | `EInvalidUpgradeCap` | `blast_admin::package_admin` | wrap received a cap for another package, an already upgraded cap, a cap with an outstanding ticket or a cap with a restricted policy |
| 11 | `EInvalidPackageDigest` | `blast_admin::package_admin` | scheduling a digest that is not 32 bytes |
| 12 | `EUpgradeCapUnavailable` | `blast_admin::package_admin` | the package was made immutable |
| 13 | `ENotReady` | `delayed`; `delayed_set` for `delayed_set::apply_add`, `delayed_map` for `delayed_map::apply` | applying a proposal, or accepting a root transfer, before its `ready_at_ms` (including recovery) |
| 14 | `ENoPending` | the type's module | applying or cancelling when nothing is pending |
| 15 | `EInvalidDelay` | `delayed` | a notice above `delayed::max_delay_ms` (30 days), or a deadline or next notice that would overflow a Unix millisecond timestamp; choose a notice of at most 30 days |
| 16 | `EUnchanged` | the type's module | the proposal changes nothing, the member is already admitted, `remove` names an unknown member, a map change repeats the entry's applied or pending value (clearing an absent entry included), recovery is disabled when none exists, the enrolled recovery signer is named with no other nomination outstanding, or `waive_activation` finds no release awaiting activation |
| 17 | `EProposalPending` | the type's module | destroying a delayed value, action slot, set or map while a proposal is pending; cancel it first. In `blast_acl`: a signer accepts enrollment while the enrolled one has a recovery in progress, or a nominee confirms after version 1 scheduled another transfer |
| 18 | `EWrongChange` | `delayed_action` | `take_action` on a notice change, or a notice `apply_delay` on an action; checked before readiness |
| 19 | `EInvalidPauseBits` | `package_version` | pause or unpause names zero bits or a bit the package does not define, or `declare_pause_bits` names zero bits or a bit already defined |
| 20 | `EPauseUnchanged` | `package_version` | pausing only bits already set, or clearing only bits already clear |
| 21 | `EPaused` | `package_version` | the operation's pause bit is set; wait for Blast to unpause it |
| 22 | `EWrongUpgradeAction` | `blast_admin::package_admin` | the ready action is not the upgrade of this digest (authorize) or not immutability (make immutable) |
| 23 | `EUnguardedUpgradeDelay` | `blast_admin::package_admin` | clearing pause bits on an upgradeable package with a zero applied or proposed upgrade notice |
| 24 | `EInvalidPackageWitness` | `package_version` | the reusable witness passed to `new_publication_with_witness` is a primitive, a one-time witness or from another package |
| 25 | `EWrongUnpauseWitness` | `package_version` | `clear_pause_bits` received a value of a type other than the package witness pinned at publication |
| 26 | `EWrongPackageWitness` | `package_version` | `blast_admin::package_admin::publisher`, `blast_admin::package_admin::publisher_mut`, `blast_admin::package_admin::activate_upgrade`, `blast_admin::package_admin::declare_pause_bits` or `blast_admin::package_admin::make_immutable` received a value of a type other than the package witness pinned at publication |
| 27 | `EVersionNotHigher` | `package_version` | the compiled version must exceed the stored version |
| 28 | `EDeprecatedFunction` | `package_version`, `package_admin` | Replace `package_version::new_publication` with `package_version::new_publication_with_witness`. Replace `blast_admin::package_admin::commit_upgrade_and_advance` with `blast_admin::package_admin::commit_upgrade`, then the new package's `activate_upgrade`. |
| 29 | `ENotPendingRestrictedAdminRecipient` | `blast_acl` | the caller is not the nominated recipient |
| 30 | `ENotPendingRestrictedAdminSender` | `blast_acl` | only the depositor can cancel a handover |
| 31 | `EAdminCapStillActive` | `blast_acl` | a cap in ACL custody must be revoked before cleanup |
| 32 | `ERecoveryDisabled` | `blast_acl` | no recovery signer enrolled for this root |
| 33 | `EInvalidRecoveryAuthority` | `blast_acl` | the nomination names zero or the root signer, or the caller is not the nominated signer (accept) or the enrolled signer (propose, withdraw) |
| 34 | `EPendingEntryCapacityReached` | `delayed_map` | scheduling a new key with 32 or more pending entries. Cancel or apply pending changes to free a slot |
| 35 | `EUpgradeNotActivated` | `blast_admin::package_admin` | `make_immutable` while a committed release awaits activation; activate it or call `waive_activation` |
| 36 | `ERestrictedAdminCap` | `blast_acl` | `grant_role` for a restricted cap; use `grant_restricted_role` |
| 37 | `ENotRestrictedAdminHolder` | `blast_acl` | `grant_restricted_role` for a wallet that does not hold the cap now, while the ACL holds it, or for an `AdminCap` |
| 38 | `ENominationExpired` | `blast_acl` | the nominee answered seven days or more after the nomination; nominate again |
| 39 | `EVersionStepTooLarge` | `package_version` | the compiled version is more than 100 above the stored one; compile the next unused number |

An `OTW` that is not a genuine one-time witness aborts in the framework's
`sui::package::claim` inside `package_version::new_publication_with_witness`.

The one an integrator most often meets is code 9 from `package_version`: a PTB
built against an old package ID after an upgrade.

### Pitfalls

- An `AdminWitness` exists only inside one transaction. There is no reusable
  admin token to hand to a bot; a bot needs its own administrator cap.
- Check both the role in the ACL and the cap's current owner. A restricted
  cap held by the ACL cannot sign in even while its ID is registered. Revocation
  removes the grant, but the object may remain in a wallet or in ACL custody
  until someone deletes it.
- Role names repeat across packages (`UpgradeAdmin`, `CancelAdmin`). Always
  compare the full type name, including the package address and type arguments.
- After any upgrade of a package, PTBs pinned to its old package ID abort with
  code 9.
- Only the package's own code can borrow its `Publisher`: its package witness
  is never handed out, so an integrator cannot create Display or transfer
  policies for a Blast package's types.

### Q&A

**Who can change Blast's fees or settings?** Only an `AdminCap` or `RestrictedAdminCap` registered in
the ACL with the specific role, signed in within the same transaction. The
root cannot act on any package directly.

**Can Blast add a new kind of admin power later?** A new or upgraded consumer
package can declare a new role type, and root can grant it. The canonical ACL package retains its native compatible UpgradeCap at the
multisig until final audit; immutability is deferred.

**How do I see every Blast administrator?** Read the shared `ACL` object: each
key of `admins` is a live `AdminCap` ID and each value lists its roles. Restricted
caps are in the table under `blast_acl::RestrictedAdminsSlot`. Replay
`blast_admin_events` for the full history.

**How much notice is there before root changes hands?** Seven days through an ordinary
transfer, 30 days through recovery, and 48 hours through an upgrade of `blast_admin`, so count on 48 hours.
Watch the UpgradeCap manager's `UpgradeRequested` event and both kinds of
`delayed_action::ActionScheduled` on the ACL. Read ordinary nominations with
`blast_acl::super_admin_transfer` and recovery nominations from the current
root's recovery field. Watch `blast_admin_events::SignerNominated` for earlier warning. Root can cancel either before acceptance.

**Can a role from one package authorize actions in another?** No. A consumer
function names its role type in its signature, and a role type from another
package, or the same generic role with another package's OTW, is a different
type, so the transaction does not type-check.

**How much notice is there before an upgrade?** The shared UpgradeCap manager
enforces a fixed 48-hour wait for each request. A wrapped package uses its
applied notice, initially 48 hours. A notice change itself waits the applied
notice. Until the cap is destroyed, unpause requires a nonzero applied
upgrade notice and no pending change to zero.

**Which launch packages can still be upgraded?** Vault, launchpad, presale and
migrators each have a shared `PackageAdmin`. The shared UpgradeCap manager
holds the compatible caps for admin, partners, core and the separately
published Aftermath DAO presale adapter. Immutability for admin, partners,
core and vault awaits the final audit. Vault also requires a quiet period.

**What stops a stale package version from moving funds?** Every protected call
checks the shared version against the version compiled into the bytecode,
and activating an upgrade advances the version, which closes the old bytecode.

**What does an upgrade leave on chain?** `UpgradeAuthorized` with the exact
digest and `UpgradeCommitted` with the new package ID in one transaction, then
`VersionAdvanced` with the new version when the new bytecode activates.

**Can someone forge a version bump event?** No. A `PackageVersion<OTW>` exists
only through `OTW`'s own publication, which needs the `OTW` value inside
its package `init`. A genuine event alone does not establish successor
activation. Check which admin package and function advanced the version,
including the legacy v1 commit path.
