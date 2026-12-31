## Vault

### What it is

Package `blast_vault` holds the one LP vault every Blast sale migrates into. A vault keeps a
venue's liquidity position with no removal path, so the liquidity is locked for good. It splits
every LP-fee collection: Blast's share first, then the sale's fee split across the owner, auto-LP,
holder rewards, burn, and address routes. It also pays holder-reward rounds by Merkle proof. Only
an admitted venue's code can create a vault or move its fees, and only from terms an admitted
package witness sealed; integrators reach a vault through the
venue's calls, and call the owner, round, and payout functions on it directly.

### Objects and authority

- `blast_vault_package::VaultRegistry` (shared singleton) keeps two independent lists of admitted
  witness types: the venues that may create vaults, and the terms witnesses whose sealed terms they
  may use (the launchpad's and the presale's package witnesses), a `DelayedSet` under
  `blast_vault_package::TermsWitnessesKey` on the registry. Each list has its own admissions and its
  own check, and a type admitted to both passes both. Each holds at most 32 witnesses, admitted and
  pending together. The registry stores which list answers the terms check. A new registry uses the
  terms-witness list; the first release's registry uses its venue list for both checks until Blast
  switches it (see Upgrades). A witness is admitted by its type,
  which only its own module can construct. A venue obtains terms only from `blast_core::migration::redeem`; it never accepts
  terms from its caller.
- `blast_vault::vault::Vault<Meme, Quote>` (shared, one per migrated sale) holds the position under
  the venue's key, the terms the sale sealed (`blast_core::migration::VaultTerms`), the fee split
  and Blast's share, each behind a notice, and the owner, auto-LP, holder-reward, and burn
  balances. Construction permanently binds the vault to that venue witness type.
- `blast_vault::holder_rewards::Round<Meme, Quote>` (shared, one per published round) holds one
  round's holder budget, its Merkle root, the claimed-leaf bitmap, and an optional gas reserve.
- `blast_admin::package_version::PackageVersion<BLAST_VAULT_PACKAGE>` (shared) gates every call by
  code version and holds the admin pause bit.
- Owner authority is a `blast_core::owner_proof::OwnerProof` that the sale's product issues to its
  creator-authority holder in the same PTB. A vault accepts it only for its own sale and package
  witness.

Blast admins hold these roles: `VenueAdmin` admits and removes venues
(`blast_vault_package::schedule_witness`) and terms witnesses
(`blast_vault_package::schedule_terms_witness`); `FeeAdmin` changes Blast's
per-vault share; `RewardsAdmin` schedules rounds and settles gas reserves; `BuybackAdmin` spends
the burn route's Quote on buybacks. `blast_core::blast_domain::CancelAdmin` cancels a change Blast
scheduled on a vault or its registry; only the owner cancels its own fee split.
`blast_admin::package_admin::CancelAdmin<BLAST_VAULT_PACKAGE>` cancels a pending upgrade,
immutability or upgrade-notice change.

### Lifecycle

1. A venue creates the vault with `blast_vault::vault::new`, unshared, from terms the sale sealed.
   It aborts unless the venue's witness is an admitted venue and the terms' sealing witness an
   admitted terms witness. Blast's
   share is at most 3,000 basis points per asset because `migration::vault_terms` refuses to seal
   more.
2. The venue attaches its position and shares the vault with
   `blast_vault::vault::share_with_position`, which settles the migration residuals and emits
   `blast_vault_events::VaultCreated`. Sharing requires the exact venue bound at construction,
   even if another venue is admitted. The position key can be attached only once: re-sharing with the
   bound venue aborts on the existing key, and another venue aborts before attaching anything or
   emitting an event.
3. Each fee collection through the venue calls `blast_vault::vault::split_fees`, and each collection
   of a venue's reward token calls `blast_vault::vault::split_emission`.
4. Holder-reward rounds are scheduled, published, claimed, and closed (see Flows).

The current code exposes no vault closure or position withdrawal. Upgrade authorities can
change this behavior while the vault or venue package remains upgradeable.

### Flows

Vault construction and round closure reserve a trailing mutable `TxContext`. Sui supplies
it for PTB calls; direct Move callers forward their context.

#### Claim the owner's balances

1. Call the sale product's owner-proof function to get an `OwnerProof` (cap holder: the sale's
   creator authority).
2. Call `blast_vault::vault::claim_owner_balances` with the vault (shared), the proof, and the
   package version. It returns a `Coin<Meme>` and a `Coin<Quote>` holding every owner fee and
   owner residual, and emits `blast_vault_events::OwnerBalancesClaimed`. Transfer or use both coins
   in the same PTB.

#### Claim the owner's part of a venue reward

A venue can pay reward tokens to the vault's liquidity, and anyone collects them with the venue's
`collect_reward` (migrators guide). When the token is neither the Meme nor the Quote, the owner's
part waits in the vault. For each such token `Reward`, get an `OwnerProof` and call
`blast_vault::vault::claim_owner_emission<Meme, Quote, Reward>` with the vault (shared), the proof,
and the package version. It returns a `Coin<Reward>` with everything waiting and emits
`blast_vault_events::OwnerEmissionClaimed`. Transfer or use the coin in the same PTB.

#### Change the fee split (owner)

1. Get an `OwnerProof`, then call `blast_vault::vault::schedule_fee_split` with the proposed
   `blast_core::fee_split::FeeSplit` and the `Clock` (`0x6`). Name only accounts that can sign in
   address routes: their Quote arrives as a `PayoutCredit` its owner withdraws. It is ready after a fixed 48-hour
   notice.
2. Once ready, the venue settles fees under the current split and applies the new one with
   `blast_vault::vault::apply_fee_split`, so every fee follows the split it accrued under. Integrators
   check readiness with `blast_vault::vault::assert_fee_split_ready`.
3. The owner may cancel with `blast_vault::vault::cancel_fee_split`, even once ready.

#### Pay Blast's partnered fees

When the sale named a partner, Blast's cut is held in the vault. Anyone calls
`blast_vault::vault::pay_protocol_fees_with_partner` with the vault, the package version, the
treasury, and the partner (all shared). The partner receives its cut of each asset, the treasury the
rest, and `blast_core::blast_core_events::ProtocolFeesPaid` is emitted. Without a partner, Blast's
cut is paid to the treasury during each collection.

#### Claim a holder reward

1. Read the round's leaf for your address from Blast's published allocation: the index, the
   beneficiary, the Meme and Quote amounts, and the proof (a list of 48-byte tree entries). A round
   version 1 published, whose object has no `blast_vault::holder_rewards::SumTreeKey` field, takes
   32-byte siblings instead.
2. Call `blast_vault::holder_rewards::claim` with the round (shared), the package version, those
   values, and the `Clock`. Anyone may relay. The committed beneficiary receives Meme as a coin
   and Quote as a `PayoutCredit<Quote>`, including when Quote is SUI. A round version 1 published
   pays Quote as a coin instead, so skip step 3 for it. Zero amounts create no object.
   `blast_vault_events::RewardClaimed` records this allocation. The leaf cannot be claimed again.
3. The beneficiary redeems the credit in a separate transaction with
   `blast_partners::blast_partners::withdraw_credit` and the shared Sui `DenyList` at `0x403`,
   then uses or transfers the returned coin. A restriction leaves the credit intact. Once claimed,
   the credit remains redeemable after the round closes.

#### Close a round

At or after its claim deadline, anyone calls `blast_vault::holder_rewards::close_round` with the
round, the package version, its vault, and the `Clock`. Every unclaimed balance and any unsettled gas
reserve returns to the vault's holder rewards, and `blast_vault_events::RoundClosed` is emitted.

#### Schedule a round (Blast admin: `RewardsAdmin`)

A round commits a Merkle-sum tree, so its root fixes how many allocations there are and the most they
can add up to. `docs/vectors/holder-rewards.json` is a worked example.

1. Hash each leaf as `blast_core::merkle::leaf` with the domain `blast-holder-rewards-v3` over the
   BCS of the vault ID, round number, index, beneficiary, Meme amount, and Quote amount.
2. Form each node's 48-byte entry: its 32-byte digest, then the Meme and the Quote allocated below
   it, each a little-endian u64. A parent's digest is `blast_core::merkle::node` over its two
   children's entries, and its amounts are their sums. A node without a right neighbour pairs with
   48 zero bytes. The root is the top node's 32-byte digest.
3. Call `blast_vault::holder_rewards::schedule_proven_round` with the treasury, the round's terms and
   the last leaf: its beneficiary, its two amounts, and its proof. The expected treasury must be the
   treasury's current or pending destination, and the claim window one to 365 days. The end
   checkpoint must be at most the clock's milliseconds divided by 100, else `future_checkpoint`:
   later rounds must start at or after it, and nothing lowers it. The call aborts with
   `round_mismatch` unless the last leaf proves the stated leaf count, Meme, and Quote.
4. The call opens only the last leaf. Open every leaf off chain before scheduling, and again during the
   notice while `CancelAdmin` can call `blast_vault::holder_rewards::cancel_round`: a leaf that does
   not verify is never paid. In the same review, check that every beneficiary is an account, not an
   object, and keep the round notice long enough to finish it.

`blast_vault::holder_rewards::schedule_round` always aborts with `unproven_round`.

#### Publish a scheduled round

Once a scheduled round's notice has passed, anyone calls
`blast_vault::holder_rewards::publish_round` with the vault, the package version, the treasury, and
the `Clock`. It reserves the round's budget from the vault, opens claims for the scheduled window,
shares the `Round`, and emits `blast_vault_events::RoundPublished`. A round left scheduled by
version 1 was never checked and aborts with `unproven_round`; schedule it again.

### Economics

- Each collection first takes Blast's share of each asset, rounded up
  (`blast_core::protocol_fees::take_cut`). The rest is apportioned over the fee split's routes by
  largest remainder (`blast_core::fee_split::apportion`), so the routes always sum to what is left.
- Address routes are paid at once. Owner, auto-LP, and holder-reward routes accrue in the vault.
  The burn route's Meme is burned when the supply is burn-only, or sent to `0x0` when it is
  fixed; its Quote is kept for buybacks.
- A venue reward is divided whole over the same fee split: Blast takes no share. In the Meme or the
  Quote it follows every route as a fee would. Of any other token, address routes receive their
  parts as credits, and the parts of the owner, auto-LP, holder-reward, and burn routes go to the
  owner, because the vault can compound, distribute, and burn only its own pair. The split applied
  when the reward is collected decides, and applying a split settles fees but not rewards. Collect
  every reward token before a pending split is applied, or earlier in the same transaction.
- Migration residuals go to Blast or the owner, as the sale's terms say.
- A round's gas reserve is at most 10% of its Quote budget. `RewardsAdmin` calls
  `blast_vault::holder_rewards::settle_gas_reserve` once. The treasury receives a Quote credit
  for the measured reimbursement, or a coin for a round version 1 published. The unused balance returns to the vault immediately.
  `GasReserveSettled` records the credit allocation. Withdrawal is a separate transaction.

### Time rules

- Both admission lists start at zero notice, so Blast lists its products and venues at launch while
  the package is still paused; Blast then raises both notices before unpausing. Afterwards each
  admission and notice change waits its own list's applied notice. Removal takes effect at once:
  a removed venue creates no more vaults, and the sales of a product removed from the list that
  answers the terms check can no longer migrate. Removal also discards a pending admission.
- Fee-split and Blast-share changes always wait 48 hours; no call changes that notice.
- A round waits the vault's round notice, 2 hours at creation, before anyone may publish it.
- Claims are open while the clock is before the deadline; a round closes at or after it.

### Pause

The package is published fully paused. The admin pause bit stops Blast-share changes, buybacks,
auto-LP additions, round scheduling and publication, fee and reward collection and settlement of a
new split. Existing rounds can settle their gas reserve once. Venue admission, owner claims, partner
payouts, holder claims, round closing and cancellations remain available. Address routes and holder
claims deliver Quote as owned payout credits. Owner claims return coins for use in the PTB.
Unpausing with `blast_vault_package::unpause` runs only on the current version and requires a
nonzero admission notice on both lists and a nonzero core `blast_core::blast_treasury::Treasury` notice,
with no pending admission or change to zero; it takes the `Treasury` beside the registry. A
terms-witness list not created yet has no notice to check. If a check on either list
or on the treasury fails, it aborts with `unguarded_delay`.

### Upgrades and immutability

The registry the first release published holds only the venue list, with the launchpad's and the
presale's package witnesses on it beside the venues, and that list answers both checks. The upgrade
to version 2 changes nothing by itself, and neither does any admission or removal: only a
`VenueAdmin` call changes which list answers the terms check.

To switch the terms-witness list on, a `VenueAdmin` schedules the launchpad's and the presale's
package witnesses with `blast_vault_package::schedule_terms_witness`. The first call creates the
list with the venue list's applied notice. After that notice anyone applies each with
`blast_vault_package::apply_terms_witness`. The `VenueAdmin` then calls
`blast_vault_package::use_terms_witness_list`, which aborts with `no_terms_witness` while the list
holds no admitted witness. From then on that list answers alone, even if it is later emptied: a
product missing from it aborts with `unadmitted_package_witness`. While the products are still on the
venue list, `blast_vault_package::use_venue_list_for_terms` undoes the switch. After simulating a
migration of each product, the `VenueAdmin` removes both from the venue list with
`blast_vault_package::remove_witness`. No call moves a witness from one list to the other. Each
change of the answering list emits `blast_vault_events::TermsCheckChanged`.

After the terms-witness list is created its notice is independent of the venue list's: raising one
with `blast_vault_package::schedule_witness_delay` does not raise the other, which
`blast_vault_package::schedule_terms_witness_delay` changes. `blast_vault_package::unpause` aborts
while a terms-witness admission is pending, until it is applied or cancelled.

The vault is upgradeable through `blast_admin`'s generic administration and is to be made
immutable after its audit. An `UpgradeAdmin<BLAST_VAULT_PACKAGE>` schedules that with
`blast_admin::package_admin::schedule_make_immutable` and, once the 48-hour upgrade notice has
passed, executes it with `blast_vault::blast_vault_package::make_immutable` (the shared
`PackageAdmin`, the role witness, the `PackageVersion` and `Clock`). The call runs only on the
current vault version (code 9 from `blast_admin::package_version` otherwise) and then destroys
the `UpgradeCap`; no later upgrade or repair is possible. A vault linked to this Admin
version then ignores any stored upgrade notice during unpause. The current version,
role, package witness, admission, treasury and pause bit checks still apply.

### Reading state

- Find a sale's vault without an indexer: its object ID is derived from the shared
  `blast_vault_package::VaultRegistry` and the key `blast_vault::vault::VaultKey { package_witness, origin }`,
  whose BCS is the sealing package witness's type name as a length-prefixed `String` (ULEB128
  length, then the ASCII name, with the original package ID written without `0x`) followed by the
  sale's 32-byte ID: `0x2::dynamic_field::hash_type_and_key(registry_id,
  0x2::derived_object::DerivedObjectKey<blast_vault::vault::VaultKey>, bcs(key))`. The launchpad's
  sealing package witness is `blast_fun::blast_fun::PackageWitness` and the presale's
  `blast_presale::blast_presale_package::PackageWitness`. Each sale has exactly one vault; a
  second `blast_vault::vault::new` for the same terms aborts in `sui::derived_object`.

- `blast_vault::vault::pool_id`: the pool the vault's position belongs to.
- The venue's positions are dynamic object fields of the vault, under the venue's
  `PositionKey` and, once auto-LP has opened one, `AutoLpPositionKey`; only the venue's own code
  can borrow them, so read them as object fields.
- Events carry every balance change; index `FeesCollected` for per-route amounts.

### Events

- `blast_vault_events::VaultCreated`: vault, pool, position, liquidity, terms, and residuals.
- `blast_vault_events::FeesCollected`: gross amounts, Blast's cut, and each route's amounts, in
  route order.
- `share_with_position` records the original migration liquidity and an initially empty
  last-add timestamp under `AutoLpLimitsKey`. The bound venue calls
  `reserve_auto_lp_liquidity` with its pool's live fee rate in parts per million and the
  liquidity its balances can fund. It adds at most the seed times that rate, rounded down.
  Only a positive addition starts the one-hour cooldown: the call takes the `AutoLpReceipt` of
  this vault's `take_auto_lp`, and `keep_auto_lp` aborts with `reserved_not_added` when liquidity
  was reserved but nothing was added. Failed transactions roll back the reservation. A vault shared by the first release lacks the field, which
  `has_auto_lp_limits` reports. Its bound venue records the seed once from the vault's own
  migration position with `record_auto_lp_seed`, inside the same compounding call.
  Fee collection and other payout routes continue.
- `blast_vault_events::AutoLpPositionOpened`, `blast_vault_events::AutoLiquidityAdded`: auto-LP.
- `blast_vault_events::BuybackBurned`: Quote spent and Meme burned. The vault measures both from
  the buyback receipt, as it measures `AutoLiquidityAdded` from the auto-LP receipt.
- Burned Meme leaves the supply when the Meme `Currency` is burn-only; when its supply is fixed
  it is sent to `0x0` instead. Both supply states are final, so an indexer reads the
  currency's supply state once to tell the two apart.
- `blast_vault_events::OwnerBalancesClaimed`: the owner's payout.
- `blast_vault_events::EmissionCollected`: one venue reward, with its token as the third type
  argument, the amount, and each route's part in route order. For a token other than the Meme and
  the Quote, the burn, auto-LP and holder-reward parts wait for the owner: do not count them as
  burned, added or distributed.
- `blast_vault_events::OwnerEmissionClaimed`: the owner's payout of one venue reward.
- `blast_vault_events::RoundPublished`, `blast_vault_events::RewardClaimed`,
  `blast_vault_events::GasReserveSettled`, `blast_vault_events::RoundClosed`: rounds.

### Aborts

- Vault creation: `unadmitted_venue`, then `unadmitted_package_witness`. Scheduling Blast's share above
  3,000 basis points per asset aborts with `invalid_protocol_bps`.
- Admission: `invalid_witness` for a primitive, Move or Sui framework type, and `too_many_witnesses`
  for a new witness when the list already holds 32.
- Sharing: `wrong_venue` when the witness differs from the venue bound at construction, checked
  before `zero_liquidity`. Re-sharing with the bound venue aborts with the Sui dynamic-field
  `EFieldAlreadyExists` error. Use the existing vault through its venue's calls.
- A venue's buyback or auto-LP return: `wrong_vault` for another vault's receipt,
  `returned_exceeds_taken` when it returns more than it took, `reserved_not_added` when an auto-LP
  cycle reserved liquidity and returned everything.
- Owner claim with nothing accrued, of fees or of one venue reward: `nothing_to_claim`. A proof for another sale or package
  aborts in `blast_core::owner_proof`.
- Holder claim: `claims_closed` past the deadline, `invalid_index`, `already_claimed`,
  `invalid_beneficiary` for `0x0`, `empty_claim` for zero amounts, and `invalid_proof` when any
  leaf value or the proof is wrong.
- Closing a round early: `claims_still_open`; with another vault: `wrong_vault`.
- Scheduling: `zero_treasury` for `0x0`, `treasury_changed` for any other expected treasury that is
  neither the current nor the pending destination, `claim_window_too_short` or
  `claim_window_too_long` for a window outside one to 365 days, `future_checkpoint`, `round_mismatch` when the last leaf does not prove the
  root's leaf count and totals,
  `unproven_round` from the retired `blast_vault::holder_rewards::schedule_round`.
- Publishing: the scheduled round's notice must have passed, the treasury must still be the one it
  expected (`treasury_changed`), and the vault must still hold its budget
  (`insufficient_budget`).

### Pitfalls

- Auto-LP needs both coins. When a route or the market leaves mostly one of them, the surplus waits
  in the vault until the other arrives; no call spends it on anything else.
- The coins from an owner claim must be consumed in the same PTB.
- An `OwnerProof` cannot be stored or dropped; create it in the PTB that uses it.
- A claim relayed by anyone still pays the beneficiary in the leaf, never the relayer.
- Use accounts that can receive Meme and sign for Quote withdrawals as leaf beneficiaries.
  Exclude object-held balances when building the tree. The chain cannot distinguish the two
  kinds of address, and claimed amounts never return to the vault.

### Q&A

**Can anyone withdraw the liquidity?** No. The position is held under the venue's key with no
removal path; only the venue's code can borrow it to collect fees or add auto-LP.
While the vault or venue package remains upgradeable, its authorized upgrades can
change that custody behavior. Cetus burns the migration position separately;
its auto-LP position remains under the vault and venue upgrade authorities.

**Who receives the burn route's Meme?** Nobody: it is burned when the supply is burn-only, or sent
to `0x0` when it is fixed.

**Do claims stop when Blast pauses the vault package?** No. Holder claims, owner claims, gas settlement
and round closing stay available. Collection waits for unpause.

**Can a round promise more than it holds?** No. The amounts on every verified path add up to
the root's total, which scheduling proves equal to the funded budget.

**What happens to unclaimed rewards?** At the deadline anyone closes the round and they return to
the vault's holder rewards for later rounds.

**Can Blast change its share?** Yes, up to 3,000 basis points per asset, after a fixed 48-hour
notice and only for fees collected afterwards.
