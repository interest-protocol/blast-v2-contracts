# 0143 Launch recovery, recipient consent and Quote payouts

- Status: accepted
- Date: 2026-12-12

## Context

The launched venue can become unavailable after graduation. A regulated Quote transfer
can also fail for a single recipient. Separately, a package pause can outlast the time
a funded presale has left for migration. The existing shared version exposes the current
mask without a history of pauses.

## Decision

- Keep the unsold curve balance in the migrated launch. Settle the separately accrued
  sell burn. Preserve the allocation plan's LP balances.
- Require the named replacement to accept each delayed creator-cap reassignment.
  Keep the original authenticated claim for an unissued sibling. A partial claim
  can never overwrite the new live ID.
- Allow VenueAdmin to nominate a different admitted venue on a graduated launch.
  A fixed 48-hour notice restarts when another venue is nominated; nominating the pending one
  again aborts. CancelAdmin can veto. Require the launch's live curve-fee cap at execution so a nomination alone cannot redirect
  liquidity. This amends the `CurveFeeCap` row in [ADR 0088](0088-reusable-launch-accounting-and-atomic-migration.md)
  only for a venue change. If the creator is absent, the accepted successor gets this authority
  with the unclaimed fees. A pending reassignment leaves the current cap in force.
  Recheck admission and require redemption by the nominated venue in the same
  transaction. Anyone can still migrate through the original venue. The notice and its
  application use the existing generic delayed action events. An unprepared Bluefin recovery uses spacing 60 and rate
  3,000. Cetus still needs a reservation, which only the creation transaction can make,
  so a nomination takes the venue's own statement that it is ready for the coin. A venue
  that can never take the launch is refused before the notice instead of after it.
  Readiness is true when stated and does not bind the venue later.
- Require ListingAdmin to present the matching currency object to add a presale
  Quote. Keep the existing setter for delisting. Existing entries require review.
- Record a typed pair marker alongside each new venue tier. Until the product
  consumes the seal, its holder can request the same ticket again. Repeat the
  venue checks and reuse the original reservation. Never infer a pair from
  legacy tier data alone.
- Refuse a symbol over 32 bytes before money is at stake: the Meme's when Bluefin prepares
  it and when a launch is finalized, the Quote's when a product admits it. At migration cut
  a longer symbol to 32 bytes and never abort on it, because a legacy currency's symbol can
  change after admission. Omit both icons and surrender management to the zero address
  before opening a position.
- Collect a venue's reward emissions for every position the vault holds and divide them over
  the vault's fee split. Blast takes no share of them. The vault can compound, burn and
  distribute only the pair, so of a third token the address routes take their parts and the
  owner takes the rest.
- Check at preparation that Cetus allows both coins. Its pool list cannot be asked whether a
  pool exists without aborting when there is none, so that one refusal shows only at migration.
- Issue key-only credits for outright Quote allocated in multi-party transactions.
  Only the owner can redeem a credit. Check the signer against the Sui deny list
  and global pauses before returning a coin to the transaction. Include both
  current and next epoch restrictions and the legacy list. SUI in the Quote leg
  follows the same rule. Other coin legs and vesting keep their own settlement.
  Credit the Quote share of holder rewards and migrated presale refunds so a
  Quote restriction cannot block token delivery or vesting. Credit gas reimbursements
  so unused reserves return to the vault at settlement. Cancellation refunds pay
  only Quote and stay direct. Claims and indexers must distinguish allocation
  from successful withdrawal.
  Partner terms at payment apply to all accrued balances. Floor each payment
  separately and retain the remainder for Blast.
- Require a permissionless notice at or after the original LP deadline while
  migration is unpaused. Allow cancellation after an hour if unpaused. After
  24 hours anyone can cancel even without notice or during a pause. Only a full
  hour of open migration counts: reopening migration records the time on the
  `CreationPolicy`, and a notice older than that no longer stands. The shared
  version keeps no history of pauses, so the presale's own reopening call is the
  only one that clears the migration bit, and it runs only while that bit is
  paused. `cancel_unlaunched` cannot read that
  record through its published signature, so it keeps only the unconditional exit.
- Pause fee collection with the vault admin bit. Preserve one-shot gas settlement
  for already funded rounds.
- Keep the existing ACL and upgrade manager. Add an optional key-only
  `RestrictedAdminCap`. Use Transfer to Object for initial grants and subsequent
  handovers so the ACL holds the same cap until the nominee accepts or the
  depositor cancels. This suspends use while preserving the ID and role history.
  Roles revoked during custody stay revoked. Record which wallet holds each restricted cap. `grant_restricted_role` names the expected holder
  and aborts for any other wallet or during custody, and `grant_role` refuses a restricted cap, so a
  role meant for the nominee cannot reach a depositor that cancelled first. The first release's
  `grant_role` stays callable with neither check, so restricted caps and their roles sit in a table of
  their own, outside `ACL.admins`, where the first release finds no such administrator. Its
  `revoke_role` and `revoke_admin` therefore abort too: root revokes through the latest package.
  Root can revoke the ID during custody. Keep `AdminCap` transferable and verify
  recipients before sending either cap. Root can revoke a misplaced `AdminCap`
  by ID and grant a new one. The immutable manager has no replacement path for
  a lost `ManagerCap`.
  Keep it in multisig custody.
- Allow the active root to opt into independent recovery before access is lost.
  Keep one delayed action in a dynamic field to preserve the published ACL layout.
  Bind enrollment to the active cap ID because earlier package versions can
  still rotate root. The root nominates the signer, which must accept before it is enrolled,
  so an address that cannot sign is found before it is needed. Its nomination lapses after seven
  days, and it cannot be accepted while the enrolled signer has a recovery in progress: once the
  root is lost nobody could withdraw it, and a late acceptance would stop the recovery. Naming the
  enrolled signer again withdraws only the nomination. Disabling takes effect at once.
  A separate signer can nominate a successor after enrollment.
  Require 30 days of notice and nominee acceptance. The notice, and the seven days of an ordinary
  transfer, start when the nominee confirms within seven days of its nomination, so an address nobody can sign for costs
  no wait. Root can veto and the
  signer can withdraw until acceptance. The first accepted handover ends both
  proposals and enrollment. Ordinary transfers still take seven days. This
  addresses loss of access. A live root can always prevent recovery.

- Require a new treasury destination to accept by signing before it can be scheduled. Core has no
  version gate, so the check sits at scheduling and not at the open `apply_destination`, where a
  caller of the first release's bytecode could skip it.
- Keep the partner share that applies at settlement as the product. A share change re-prices every
  unpaid fee, and either side may settle the open ledgers first.
- Bind a Merkle root to what it must match before storing it. Core proves a leaf count from the last
  leaf. A holder-reward round commits a Merkle-sum tree, so its last leaf also proves the Meme and
  Quote it allocates, which must equal the funded budget. Rounds the first release published keep
  their own proofs until they close. A round it left scheduled must be scheduled again.
- Check a holder-reward round's expected treasury and claim window when it is scheduled, so a mistake
  does not surface only after its notice. The treasury must be the current or pending destination, and
  the window between one day and 365 days: anyone may close a round at its deadline, so a shorter one
  could end before holders claim. Publication keeps its own checks, because the treasury can change
  during the notice.
- Bound a round's end checkpoint at scheduling by the Clock, one checkpoint per 100 ms since the Unix
  epoch. The end becomes the vault's cursor and nothing lowers it, so an end at the u64 limit would
  stop every later round until an upgrade. Move cannot read the real checkpoint; a ceiling that rises
  with time never becomes final, while a fixed one would.
- Pay Quote of a round the first release published as a coin, to its beneficiaries and its treasury.
  Its leaves were built when any address could receive the coin, and an object cannot redeem a credit.
- Keep vault venues and terms witnesses (the products whose witness seals a vault's terms) on two
  independent lists with independent checks. Terms witnesses are admitted as venues are: scheduled,
  applied after the notice, cancelled or removed. No call moves a witness between the lists, and a
  type may be on both. Each holds at most 32 admitted and pending witnesses, so neither grows without
  bound; the launchpad's and the presale's venue lists share that limit. Only the
  terms-witness list answers the terms check, even while it is empty, so no admission or removal
  hands the check to the venue list. The first release kept one list for both roles. On its registry
  the first terms-witness call creates the list at zero notice, as publication does, so the
  transaction that activates the new version also admits the products, removes them from the venue
  list, and raises the notice to 48 hours. A stored switch between the lists would let that wait
  until after the activation, at the cost of two more calls and a way back to the shared list.
- Keep a cancelled presale's token supply locked in the presale for good, where the coin's total
  supply keeps counting it. Refunds are paid from the Quote balance, so the locked tokens harm
  nobody, and a public call to burn them is not worth the added surface. Returning shares to their
  configured recipients would put tokens of a failed sale, which has no pool, into circulation.
- Hold a listed wallet to no minimum on its own route in every phase, as the raise check already
  assumes.
- Leave the LP-fee terms of a sale whose venue creates no vault as its creator set them. Its fee
  split and partner never earn LP fees. The only such venue, the Aftermath vendor, was a one-time
  integration and is not used for new sales, so a setting that marks it is not worth the added
  surface.
- Give the launchpad and the presale no `make_immutable` wrapper. Blast does not promise an end to
  their upgrades, so both stay upgradeable under the upgrade notice. Their package witness cannot
  reach `package_admin::make_immutable`, so a scheduled immutability action for either can only be
  cancelled or replaced.

## Alternatives considered

A refund of curve purchases would need a new accounting policy for secondary buyers.
An unlimited pause extension could prevent presale refunds. Storing only a per-sale
pause observation would miss unobserved pauses. The presale records each reopening instead,
and the notice applies even to an ordinary funded sale. Returning a coin lets an eligible owner merge or spend it in the same
transaction. Checking eligibility before release prevents a restricted signer
from using a later command to redirect the payment.

## Consequences

The fallback expands venue governance. Only admit witnesses trusted to handle both
the hand-off and vault position. Continue vetting Quote currencies, symbol lengths and
signing addresses before creation. Previously issued caps, already migrated pools and
immutable vesting schedules cannot be repaired by these changes. New credit recipients
need to submit a withdrawal transaction. Review object count and gas at maximum fan-out.

## Verification

Run the Move suites and source boundaries, the normalized
ABI verifier and the PTB suites. Before release, test the following premises on a fork.

- **Regulated withdrawal.** Allocate a regulated Quote to two addresses, restrict one
  and confirm that the other can redeem. Confirm a rejected withdrawal preserves its
  original credit and no alternate address can redeem it.
- **Venue execution.** Check the manager field after creation against the Bluefin
  source below. Collect fees, test the fallback tier on a launch with no Bluefin record,
  and verify a failed replacement leaves the first route and notice intact.
- **Upgrade compatibility.** Rehearse native upgrades using the live lineage and
  recorded dependencies. Verify current version, pause state, custody and client
  withdrawal support before release.

## Sources

| Ref | Revision and path |
| --- | --- |
| Review base | `226a2d4808c8f2ad3f745bc48612af7af1885666` in `sui/launch` and `sui/governance` |
| Bluefin manager | [pool.move at cd7e167c91f92a06e996640239d9afafb9dd6d0d](https://github.com/fireflyprotocol/bluefin-spot-contracts-public/blob/cd7e167c91f92a06e996640239d9afafb9dd6d0d/sources/pool.move#L1092-L1110) |
| Cetus | [CLMM at 14d0ab67a978d8213e6d5e93163f3dabd047b87c](https://github.com/CetusProtocol/cetus-contracts/tree/14d0ab67a978d8213e6d5e93163f3dabd047b87c/packages/cetus_clmm) and the [mainnet ABI pins](../../sui/launch/migrators/DEPENDENCIES.md) |
