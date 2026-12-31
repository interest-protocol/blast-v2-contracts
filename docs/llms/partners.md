## Partner codes

### What it is

A partner code lets an app that brings flow to Blast earn a share of the fee
Blast charges on that flow. Package `blast_partners` holds the codes for every
Blast product: Boosts, the launchpad (with its post-migration LP vaults), and
presales. A partner is one deal: a shared `Partner` object with a share of
Blast's fee (0% to 80%) and a recipient address. A company holds one
`PartnerCap` that controls the recipient of every deal it was confirmed for.
Users never pay for a partner: a partner is only ever paid out of Blast's own
fee, when the product settles that fee. Boosts settles in each trade's
transaction; launches, presales, and vaults hold the fee until anyone calls
their payout. Initial shares apply immediately. Blast names a managing cap and
its holder, and the cap manages the partner only after that holder confirms it.
A later share applies only when someone applies it, at least seven days after
Blast proposed it; a replacement cap, at least seven days after its holder
confirmed it. The module never changes that notice. The package is upgradeable:
an UpgradeCap manager holds the native cap under a 48-hour notice. It has no
version check and no pause, so every published version of a function stays
callable.

### Objects and authority

| Object | Kind | Held by | Authorizes |
| --- | --- | --- | --- |
| `blast_partners::blast_partners::Partner` | shared (`key` only, never transferable) | nobody; created by `blast_partners::blast_partners::register_with_holder` or `blast_partners::blast_partners::register` | read by products on every trade; mutated only by the calls below |
| `blast_partners::blast_partners::PartnerCap` | owned (`key, store`; transferable, wrappable) | the partner company | `blast_partners::blast_partners::confirm_cap` on a `Partner` that nominates this cap, signed by the nominated holder; `blast_partners::blast_partners::set_recipient` on every `Partner` whose applied cap is this cap's ID |
| `blast_partners::blast_partners::PartnerAdmin` | role type in Blast's ACL | a Blast `AdminCap` granted this role | `blast_partners::blast_partners::register_with_holder`, `blast_partners::blast_partners::schedule_share`, `blast_partners::blast_partners::nominate_cap`, `blast_partners::blast_partners::cancel_share`, `blast_partners::blast_partners::cancel_cap` |

`Partner` fields:

- `recipient: address`: where payments go. Set by the live cap's holder, applies
  at once.
- `share_bps`: the share of Blast's fee, in basis points (BPS, out of 10,000),
  at most 8,000. A `delayed::Delayed<ShareKey, u64>` value.
- `cap_id`: the ID of the one `PartnerCap` that may set `recipient`. A
  `delayed::Delayed<CapKey, ID>` value. It holds the ID `0x0`, which no cap can
  have, with a zero notice until the first cap is confirmed.

A `blast_partners::blast_partners::CapNomination` is an open nomination: the cap
ID Blast named and the one address that may confirm it. The partner stores it as
a dynamic field until it is confirmed, replaced, or cancelled, and
`blast_partners::blast_partners::cap_nomination` returns it.

A `blast_partners::blast_partners::PayoutCredit` is an owned, non-transferable
balance that `blast_partners::blast_partners::credit_partner` sends instead of a
coin. Its owner redeems it whole.

A `delayed::Delayed<K, T>` comes from Blast's shared administration package
`blast_admin` and has five fields in BCS order: `parent` (the `Partner`'s ID),
`key` (`blast_partners::blast_partners::ShareKey` or
`blast_partners::blast_partners::CapKey`, each a one-byte unit struct), `value`
(the applied value), `delay_ms` (the notice), and `pending: Option<Proposal<T>>`.
A `delayed::Proposal<T>` holds `value`, `delay_ms` and `ready_at_ms`. The applied
value is always `value`; a proposal changes nothing until it is applied, even after
`ready_at_ms`. Both notices are 604,800,000 ms (seven days), the cap's from its
first confirmation, and stay fixed: `blast_partners` exposes no call that changes
them.

Who may call: *anyone* may call `new_cap`, `destroy_cap` (on a cap they hold),
`pay`, `credit`, `credit_partner`, `apply_share`, `apply_cap`, `delay_ms`,
`max_share_bps`, and the readers under Reading state; the *nominated holder*
may call `confirm_cap` with the nominated `PartnerCap`; the *cap holder* (the
applied `PartnerCap`) may call `set_recipient`; the *owner of a credit* may call
`withdraw_credit` (an address that signs) or `receive_credit` (an object, through
its own module); a *Blast admin* with the `PartnerAdmin` role (through
`blast_acl::sign_in`) may call `register_with_holder`,
`schedule_share`, `nominate_cap`, `cancel_share`, and
`cancel_cap`.
Each product keeps its own list of the partners it accepts, managed by that
product's admin.

### Lifecycle

**Cap.** `blast_partners::blast_partners::new_cap` mints an inert cap: it
controls nothing until it is confirmed for a partner. It goes through these
states, per partner:

1. *Nominated.* Blast names the cap ID and the holder, at registration or later
   with `blast_partners::blast_partners::nominate_cap`. Both values must be nonzero.
   A zero value aborts before registration or replacement, preserving any open
   nomination or confirmed replacement and its deadline. A valid nomination
   replaces an open one and cancels a confirmed replacement, even if it is ready.
   The applied cap keeps working.
2. *Confirmed.* The nominated holder signs
   `blast_partners::blast_partners::confirm_cap` and passes the cap. The first cap
   of a partner applies at once. A replacement becomes pending for seven days.
3. *Applied (live).* For a replacement, anyone calls
   `blast_partners::blast_partners::apply_cap` after those seven days; only then
   does the old cap stop working for that partner.

A partner whose first cap is not confirmed earns normally at its registered
recipient, and nobody can change that recipient.
`blast_partners::blast_partners::destroy_cap` deletes a cap, live or not;
destroying a live cap leaves its partners with no working cap until a replacement
is nominated, confirmed, and applied, at least seven days after its confirmation.

**Partner.** `blast_partners::blast_partners::register_with_holder` creates and
shares the partner with the agreed share and recipient in force immediately, and
nominates its cap. `blast_partners::blast_partners::register` does the same with
the recipient as the cap's holder. Registration needs no `Clock`; there is no
initial waiting period. From then on:

1. Blast proposes a new share, or a holder confirms a replacement cap; the applied
   value stays in force.
2. A different proposal replaces the pending one and restarts the full seven
   days, even when the old proposal was already ready. Proposing the applied
   value, or the value already pending, aborts.
3. Blast may discard a proposal with `blast_partners::blast_partners::cancel_share`
   or `blast_partners::blast_partners::cancel_cap`, even after it is ready.
4. From `ready_at_ms`, anyone may call `blast_partners::blast_partners::apply_share`
   or `blast_partners::blast_partners::apply_cap`, the partner included. Nothing
   changes merely because time passes. `blast_partners::blast_partners::is_share_ready`
   and `blast_partners::blast_partners::is_cap_ready` say whether that call would
   succeed now.

There is no delete: a partner exists forever, because launches, presales, and
vaults bind its ID for good and pay Blast's held fees only with it. To switch it
off, Blast proposes and then applies a zero share; products that name it keep
working and simply pay it nothing.

**Product acceptance.** Each product accepts a partner in its own shared config,
mapping the partner's ID to the time it stops being accepted (`u64::MAX` until
removed) in the `acceptance_ends_at_ms` table of a `blast_partners::partner_list::PartnerList`:

| Product | Config object and key | Admin |
| --- | --- | --- |
| Boosts | `blast_boosts_aftermath::blast_boosts_aftermath::Protocol`, its embedded `PartnerList` | core `FeeAdmin` role (`operations::add_partner`, `operations::remove_partner`) |
| Launchpad | `launch_config::LaunchConfig`, its embedded `PartnerList` | core `FeeAdmin` role |
| Presale | `creation_policy::CreationPolicy`, its `partners` `blast_partners::partner_list::PartnerList` | core `FeeAdmin` role (`creation_policy::add_partner`, `creation_policy::remove_partner`) |

Adding applies at once (and cancels a pending removal). Removing sets the value
to `now` plus `blast_partners::blast_partners::delay_ms()`: the partner stays
accepted for seven more days. A partner is accepted while the field exists and
`now < value`.

**Shared acceptance list.** `blast_partners::partner_list::PartnerList` is the
same acceptance rule as one embeddable value, for a product to keep inside its
own config. The launchpad embeds one in `launch_config::LaunchConfig` (its
`partners` field), changed by the `FeeAdmin` role through
`launch_config::add_partner` and `launch_config::remove_partner`. It maps each partner's ID to the time, in Unix epoch milliseconds,
it stops being accepted (`u64::MAX` until removed), held in a `Table`, and
records the `parent` object that embeds it. It has no authority of its own: only
the embedding module can reach it mutably, so that product decides who may
change it.

- `blast_partners::partner_list::new` creates an empty list for a parent.
- `blast_partners::partner_list::add` accepts a `Partner` at once, cancelling a
  pending removal or accepting a removed partner again; it aborts when the
  partner is already accepted with no removal pending.
- `blast_partners::partner_list::remove` keeps a partner accepted until `now`
  plus `delay_ms()`; it aborts unless the partner is accepted now with no
  removal pending.
- `blast_partners::partner_list::assert_accepted` aborts unless the list
  accepts the partner now; `blast_partners::partner_list::is_accepted` returns
  the same answer as a `bool`.
- `blast_partners::partner_list::contains` says whether the list has an entry
  for a partner (accepted, removal pending, or removed);
  `blast_partners::partner_list::acceptance_ends_at_ms` returns that entry's end
  time and aborts in `sui::dynamic_field` without one;
  `blast_partners::partner_list::length` counts entries, removed ones included;
  `blast_partners::partner_list::parent` returns the embedding object's ID.
- `blast_partners::partner_list::destroy` drops the table handle and emits
  `PartnerListDestroyed`. All acceptances end immediately, so destroy the list
  only with the object that embeds it. The entries remain on-chain and become
  unreachable, forfeiting their storage rebates. This includes removed partners
  because `blast_partners::partner_list::remove` only sets an expiry time.

### Flows

#### Become a partner (company)

1. Call `blast_partners::blast_partners::new_cap` (*anyone*). It returns a
   `PartnerCap`; send it with a TransferObjects command to the address that will
   manage your deals (for example your multisig).
2. Give Blast the cap's object ID, the address that holds it, the recipient
   address, and the agreed share.
3. Blast's partner admin, in one PTB: `blast_acl::sign_in` with type argument
   `blast_partners::blast_partners::PartnerAdmin`, passing the shared `ACL` and
   its owned `AdminCap`; then `blast_partners::blast_partners::register_with_holder`
   with a reference to that `AdminWitness<PartnerAdmin>`, your cap ID, its holder,
   the recipient, and the share. The new `Partner` is shared; its ID is in the `PartnerUpdated`
   event and the transaction's created objects. Its initial share is active immediately.
   Registration also emits `blast_partners::blast_partners::CapNominated`, and
   `delayed::DelayedCreated` for the share and for the cap (value `0x0`, notice 0).
4. The holding address signs `blast_partners::blast_partners::confirm_cap` with the
   shared `Partner` (mutable), the `PartnerCap` (by reference), and `Clock` at
   `0x6`. Your cap manages the partner from that transaction on.
5. Blast's admin for each product adds the partner to that product's list.

Confirmation proves that the cap exists and that the address Blast named holds it
at that moment. It does not prove who controls that address or the recipient, so
agree both with Blast over a channel you trust, and check the recipient on the
new `Partner`. A wrong cap ID or holder cannot be confirmed by you or by a
stranger unless both name the same stranger; Blast corrects it at once with
`blast_partners::blast_partners::nominate_cap`. The cap can still be transferred
or destroyed after confirmation.

#### Change where a partner pays you (cap holder)

1. Call `blast_partners::blast_partners::set_recipient` with the shared
   `Partner` (mutable), your owned `PartnerCap` (by reference), and the new
   address. It takes no `Clock`.
2. It applies at once and emits `PartnerUpdated`. One call per partner.

Choose an address that can sign. Quote payouts on launches, presales, and vaults
arrive as a `PayoutCredit`. An object can be the recipient only when its own
module calls `blast_partners::blast_partners::receive_credit` for credits and
receives coins itself. The call accepts any non-zero address and cannot tell; a
payout to an object without that module is lost.

#### Redeem a Quote credit (payee)

- **An address:** call `blast_partners::blast_partners::withdraw_credit` with the
  owned `PayoutCredit`, the shared Sui `DenyList` at `0x403`, and the context. It
  returns the whole `Coin`; use or transfer it in the same PTB.
- **An object:** its module calls
  `blast_partners::blast_partners::receive_credit` with its own `&mut UID`, a
  `vector<Receiving<PayoutCredit<Asset>>>`, and the `DenyList`. One call redeems
  every credit in the vector and returns their sum as one `Coin`; an empty vector
  returns a zero coin. That module decides who may trigger it and where the coin goes.

Both abort while the owner is denied the asset or its issuer has paused it; for an
object, the owner checked is the object's address. The credit stays and can be
redeemed later.

#### Change a share or replace a lost cap (Blast admin)

1. `blast_acl::sign_in` with `blast_partners::blast_partners::PartnerAdmin`.
2. For a share, `blast_partners::blast_partners::schedule_share` with the shared
   `Partner`, the witness, the value, and `Clock`. For a cap,
   `blast_partners::blast_partners::nominate_cap` with the `Partner`, the witness,
   the new cap ID, and its holder; the holder then signs
   `blast_partners::blast_partners::confirm_cap`.
3. The proposal, or the confirmation, emits `delayed::DelayedScheduled` (after
   `delayed::DelayedCancelled` when it replaces a pending one) with `ready_at_ms`,
   seven days later.
4. From `ready_at_ms`, *anyone* calls `blast_partners::blast_partners::apply_share`
   or `blast_partners::blast_partners::apply_cap` with the shared `Partner`
   (mutable) and `Clock` at `0x6`; each emits `delayed::DelayedApplied`. Until a
   cap change is applied, the old cap keeps working, including for a thief
   holding it. The new cap does not undo a redirect: its holder reads the
   recipient and resets it with `blast_partners::blast_partners::set_recipient`
   right after `apply_cap`.
5. Instead, Blast may sign in and call `blast_partners::blast_partners::cancel_share`
   or `blast_partners::blast_partners::cancel_cap` (no `Clock`), even after
   readiness; each emits `delayed::DelayedCancelled`. `cancel_cap` also discards an
   open nomination, which emits
   `blast_partners::blast_partners::CapNominationCancelled`.

#### Pay a partner (products, or anyone)

`blast_partners::blast_partners::pay<T>` takes the shared `Partner` by immutable
reference, a `&mut Balance<T>` holding Blast's fee on a trade, and the
transaction context; it takes no `Clock`. It splits off `floor(fee * applied_share / 10,000)`, sends it to the partner's
`recipient`, emits `PartnerPaid<T>`, and returns the amount. The rest stays in
the caller's balance. With a zero share (or a fee too small to round above zero)
it sends nothing, emits nothing, and returns 0.
`blast_partners::blast_partners::credit_partner<T>` is the same payment delivered
as a `PayoutCredit<T>`. Each positive payment by `pay` creates
a `Coin<T>` and transfers it to the recipient with `public_transfer`. Integrators
never call these directly; products call them inside their own partnered functions.

### How each product uses a partner

| Product | When the partner is named | Blast fee divided | Payment |
| --- | --- | --- | --- |
| Boosts | on each trade: `operations::mint_with_partner` or `operations::redeem_with_partner`, passing the `Partner` immediately before the Aftermath account | Blast's admin fee that trade retained; never the reserve fee | push: paid in the same call |
| Launchpad | once, at creation: `launch::set_partner` on the `LaunchInitializer` before `launch::finalize`; fixed for good | Blast's whole fee ledger on the launch: the creation fee (SUI), Blast's share of every curve trade fee (Meme and Quote), and Blast's one-time migration fee | held in the launch; paid when anyone calls `launch::claim_protocol_fees_with_partner` |
| LP vault (launchpad and presale) | inherited from the launch or sale at migration, in its vault terms | Blast's LP fees on each collection, and protocol migration residuals | held in the vault; paid when anyone calls `blast_vault::vault::pay_protocol_fees_with_partner` |
| Presale | once, at creation: `blast_presale::blast_presale::set_partner` on the `PresaleInitializer` before `blast_presale::blast_presale::finalize`; fixed for good | Blast's raise fee (Quote) and token fee | held at migration; paid when anyone calls `blast_presale::blast_presale::pay_protocol_fees_with_partner` (once) |

Rules common to every product:

- Naming a partner requires that the product accepts it at that moment;
  otherwise the call aborts. Launches and sales that already name a removed
  partner keep paying it.
- The claim and payment calls are *anyone*: both payees are fixed, so no caller
  chooses where money goes. Each checks that the `Partner` passed is the one the
  launch, sale, or vault named, and aborts otherwise.
- A launch that names a partner cannot use `launch::claim_protocol_fees`; it
  must use `launch::claim_protocol_fees_with_partner`.
- Held fees are divided at the share **applied when they are paid**, not when
  they accrued.
- The `Partner` is read by immutable reference, so naming a busy partner adds no
  contention of its own.

### Economics

- Partner amount per payment: `floor(fee * share_bps / 10,000)` in atomic units
  of `T`, where `share_bps` is the applied share when the payment executes.
  Blast keeps the remainder, including every rounding dust.
- Each payment rounds down on its own, per asset. Fees settled in two payments can
  pay one atomic unit less per asset than the same fees settled in one: at 3,300
  BPS, 10 units pay 3, while 5 and 5 pay 1 and 1. A partner is owed the sum of the
  rounded payments.
- An applied share change reprices every unclaimed balance, including fees earned
  under the previous share. 1,000 USDC of held fees pay 400 USDC at 4,000 BPS and
  200 USDC once a change to 2,000 BPS is applied. Anyone may settle the balances
  during the seven days before it can apply.
- `share_bps` is between 0 and 8,000 (80%). Blast always keeps at least 20% of
  its fee.
- Users, holders, creators, buyers, and pools receive exactly the same amounts
  with or without a partner.
- Example (Boosts): a mint retains a 15.00 USDC admin fee and the partner's
  share is 4,000 BPS. The partner receives 6.00 USDC; Blast keeps 9.00 USDC.
- Example (presale): Blast's raise fee is 2,000 USDC and the share is 4,000 BPS.
  The partner receives 800 USDC; Blast keeps 1,200 USDC and all of its token
  fee.

### Time rules

- Delay: `blast_partners::blast_partners::delay_ms()` returns 604,800,000 (seven
  days). It is a compile-time constant; current upgrade authority is recorded in the deployment record.
- The initial share applies at registration, without a Clock. The first managing
  cap applies when its holder confirms it. A nomination has no deadline.
- A proposed share or a confirmed replacement cap can be applied by the first
  transaction whose `Clock` reads `ready_at_ms` or later; it takes effect only when
  `apply_share` or `apply_cap` succeeds. A replacement restarts the full seven days.
- A recipient change applies in the same transaction.
- A product removal keeps the partner accepted until `now + delay_ms()`; a trade
  or creation at or after that time aborts.

### Reading state

Move callers read a partner with `blast_partners::blast_partners::recipient`,
`blast_partners::blast_partners::share_bps` (applied),
`blast_partners::blast_partners::pending_share_bps`,
`blast_partners::blast_partners::cap_id` (applied), and
`blast_partners::blast_partners::pending_cap_id`; each pending reader returns an
`Option<delayed::Proposal<T>>`. `blast_partners::blast_partners::cap_nomination`
returns the open `CapNomination`, if any, read with
`blast_partners::blast_partners::nominated_cap_id` and
`blast_partners::blast_partners::nominated_holder`. `blast_partners::blast_partners::is_share_ready`
and `blast_partners::blast_partners::is_cap_ready` take the `Clock` and return
whether `apply_share` or `apply_cap` would succeed now: a proposal is pending,
the clock reads its `ready_at_ms` or later, and the clock plus the seven-day
notice still fits in a `u64`. They return false with nothing proposed, before
`ready_at_ms`, and after a cancel or an apply. The share readers keep the field's name,
`share_bps`, the repository's term for a partner's share in basis points.
`blast_partners::blast_partners::max_share_bps` returns the 8,000 BPS ceiling
`register_with_holder` and `schedule_share` enforce. Off chain, read the shared `Partner`
object's content over RPC, or replay the events below.

- Applied share: `share_bps.value`.
- Pending share: `share_bps.pending`, with its `value` and `ready_at_ms`;
  readiness does not clear it.
- Which cap controls the recipient: `cap_id.value`, where `0x0` means that no cap
  was confirmed yet; a confirmed replacement that waits is `cap_id.pending`.
- Whether a product's `PartnerList` accepts a partner now:
  `blast_partners::partner_list::is_accepted`.
- Whether a product accepts a partner: read the entry for `partner_id` in the product config’s
  embedded `PartnerList` table. Acceptance lasts while the entry exists and `now < value`.
- Which partner a launch, sale, or vault names: its `partner_id: Option<ID>`
  field; a vault's comes from its terms, recorded in
  `blast_vault::blast_vault_events::VaultCreated`.

### Events

Every event is emitted directly (no envelope).

- `blast_partners::blast_partners::PartnerUpdated`: emitted by
  `blast_partners::blast_partners::register_with_holder` and
  `blast_partners::blast_partners::set_recipient`. Fields: `partner_id`,
  `recipient`. The latest one per `partner_id` gives the recipient.
- `blast_partners::blast_partners::CapNominated`: emitted at registration and by
  `blast_partners::blast_partners::nominate_cap`.
  `blast_partners::blast_partners::CapNominationCancelled`: a nomination replaced or
  cancelled before its confirmation. `blast_partners::blast_partners::CapConfirmed`:
  the holder presented the cap. Fields of each: `partner_id`, `cap_id`, `holder`.
  The cap is live when `delayed::DelayedApplied` reports it, not when it is
  confirmed.
- Share and cap lifecycle events come from `blast_admin`'s `delayed` module,
  generic in the key (`ShareKey` for the share, `CapKey` for the cap) and the
  value type (`u64` or `ID`), with `parent` set to the `Partner`'s ID:
  `delayed::DelayedCreated` (registration: initial value and notice; `0x0` and zero
  for the cap),
  `delayed::DelayedScheduled` (proposal: value, notice, `ready_at_ms`),
  `delayed::DelayedCancelled` (a cancel, or a proposal a new one replaced) and
  `delayed::DelayedApplied` (previous and new value, notice). Replaying them per
  `parent` and key reconstructs the applied and pending terms; `blast_partners`
  emits no event of its own for them.
- `blast_partners::partner_list::PartnerAdded`: emitted by
  `blast_partners::partner_list::add`. Fields: `parent` (the object embedding
  the list), `partner_id`.
- `blast_partners::partner_list::PartnerRemoved`: emitted by
  `blast_partners::partner_list::remove`. Fields: `parent`, `partner_id`,
  `acceptance_ends_at_ms` (exclusive). Replaying both per `parent` gives that
  list's accepted partners.
- `blast_partners::partner_list::PartnerListDestroyed`: emitted by
  `blast_partners::partner_list::destroy`. Field: `parent`. From then on the
  parent's list accepts no partner.
- `blast_partners::blast_partners::PartnerPaid<T>`: emitted by
  `blast_partners::blast_partners::pay` and
  `blast_partners::blast_partners::credit_partner` when they send a positive
  amount. Fields:
  `partner_id`, `amount` (atomic units of `T`). The product records the payment in
  its own event in the same transaction:
  `blast_boosts_aftermath::events::PartnerFeePaid` (Boosts),
  `blast_core::blast_core_events::ProtocolFeesPaid` (launch claims, LP vaults and presale fees).
  `blast_fun::events::LaunchCreated` and
  `blast_presale::events::PresaleOpened` record the partner a launch or
  sale names.

### Aborts

| Code | Constant | Raised by | Fix |
| --- | --- | --- | --- |
| 0 | `EInvalidRecipient` | `register_with_holder`, `set_recipient`, `credit` | use a non-zero recipient |
| 1 | `EShareAboveMax` | `register_with_holder`, `schedule_share` | share at most 8,000 BPS |
| 2 | `EUnchanged` | `schedule_share` (value equals the pending proposal), `nominate_cap` (the cap is applied or confirmed, or the same nomination is open), `set_recipient` (same recipient) | pass a different value; to restart a pending proposal with the same value, cancel it first |
| 3 | `ENotLiveCap` | `set_recipient` | use the partner's applied cap; a ready but unapplied cap is refused until `apply_cap` |
| 4 | `EPartnerNotAccepted` | `partner_list::assert_accepted`, `partner_list::remove` | name a partner the list accepts now |
| 5 | `EWithdrawalRestricted` | `withdraw_credit`, `receive_credit` | the owner is denied the asset, or its issuer paused it; redeem the same credit later |
| 6 | `ENoCapNomination` | `confirm_cap` | nothing is nominated: ask Blast to nominate the cap; a confirmed cap needs no second confirmation |
| 7 | `ENotNominatedCap` | `confirm_cap` | pass the cap whose ID is nominated |
| 8 | `ENotNominatedHolder` | `confirm_cap` | sign with the nominated holder's address |
| 9 | `EDeprecatedFunction` | `register`, `schedule_cap` | call `register_with_holder` or `nominate_cap` and name the address that holds the cap |
| 10 | `EInvalidCapId` | `register_with_holder`, `nominate_cap` | supply a nonzero cap ID |
| 11 | `EInvalidHolder` | `register_with_holder`, `nominate_cap` | supply a nonzero holder address |

The codes come from the package registry `blast_partners::errors`. Codes 0 to 3
and 5 to 11 are raised in module `blast_partners`. `partner_list::add` and
`partner_list::remove` also raise `EUnchanged` (adding an accepted partner, or
removing one whose removal is pending), and code 4 is raised in module
`partner_list`. The share and cap calls also
abort in module `blast_admin::delayed` with `blast_admin`'s error codes:
`ENotReady` (13, `apply_share` or `apply_cap` before `ready_at_ms`),
`ENoPending` (14, apply or cancel with nothing proposed; `apply_cap` on a cap
that is nominated but not confirmed), `EInvalidDelay` (15, a
`ready_at_ms` that would overflow) and `EUnchanged` (16, proposing the applied
share). A product call that names a
partner it does not accept, or passes the wrong `Partner` to a claim, aborts in
that product's module with that product's own error.

### Pitfalls

- `PartnerPaid` alone does not prove a Blast trade:
  `blast_partners::blast_partners::pay` is public, and anyone can pay a partner
  from their own balance. Pair it with the product event in the same
  transaction.
- The applied share prices every unsettled balance, including older accruals. The cut
  rounds down per asset and payment. Fractional dust stays with Blast.
- The launch stack uses `credit_partner` for Quote and `pay` for the other legs.
  Each nonzero Quote payment creates a separate owned credit. The event records allocation.
  The recipient calls `blast_partners::blast_partners::withdraw_credit<Quote>` with each credit
  and a read-only reference to the shared Sui `DenyList`. A restricted signer or global
  pause blocks withdrawal. Use, merge or transfer the returned coin in the same PTB.
- An object address as a recipient loses payouts unless that object's module calls
  `blast_partners::blast_partners::receive_credit` for credits and receives
  coins itself.
- A new partner cannot change its recipient until its holder calls
  `blast_partners::blast_partners::confirm_cap`.
- `blast_partners::blast_partners::register` and
  `blast_partners::blast_partners::schedule_cap` are deprecated and always abort with
  code 9. Use `register_with_holder` and `nominate_cap`.
- Version 1 of `register` and `schedule_cap` stays callable by a `PartnerAdmin`
  and binds a cap ID without confirmation. A partner made that way has a non-zero
  `cap_id.value` and no `CapConfirmed` event; check on chain who holds that cap.
- On Boosts, check acceptance before building a partnered trade; otherwise call
  the plain `mint` or `redeem`.
- On the launchpad and presales the partner is fixed at creation. Forgetting
  `launch::set_partner` or `blast_presale::blast_presale::set_partner` cannot be
  fixed later.
- Held fees are divided at the share applied at payment time. An applied cut
  to zero also cuts fees accrued earlier but paid later.
- A ready proposal is not in force. Payments keep the old share and the old cap
  keeps working until someone calls `apply_share` or `apply_cap`; a partner
  waiting on a raise can apply it itself.
- Whoever holds the cap controls the recipient of every deal under it. A stolen
  cap can redirect payments until a confirmed replacement is applied, including
  fees that bound launches, presales and vaults hold unsettled: anyone may settle
  them, so the thief can redirect and collect at once. Settle held fees often and
  keep the cap in a multisig.

### Q&A

**How much can a partner earn?** Up to 80% of Blast's fee on the flow that names
it, as agreed with Blast and set at registration.
Users pay the same fee with or without a partner.

**When am I paid?** On Boosts, in the same transaction as each mint or redeem.
On the launchpad and presales, when anyone calls the product's `*_with_partner`
claim or payment call; you may call it yourself.

**In which asset am I paid?** In the asset of the fee divided: Boost collateral;
launch Meme, Quote, and SUI; presale Quote; LP fees in both pool assets.

**Can Blast change my share without notice?** No. Every share change and every
replacement of a confirmed cap waits seven days, visible on chain, and only then
can anyone apply it. The notice is fixed in the published code, and the package
is upgradeable under a 48-hour notice. An applied share prices everything not yet
paid out, so settle held fees before a cut applies if you want the old share on
them.

**Can Blast stop partner payments?** Not in this package: it has no pause, and
every published version of `pay` stays callable with the caller's own balance.
Each product controls its own fees. A product can stop accepting a partner with a
seven-day notice, Blast can set a share to zero after seven days, and an upgrade
of a product can stop its payout call after that product's upgrade notice.

**Can I change my recipient myself?** Yes, with your `PartnerCap` through
`blast_partners::blast_partners::set_recipient`; it applies at once.

**I lost my cap. What now?** Mint a new cap with
`blast_partners::blast_partners::new_cap` and ask Blast to call
`blast_partners::blast_partners::nominate_cap` for each of your partners. Confirm
each with `blast_partners::blast_partners::confirm_cap`; seven days later anyone, you included, calls `blast_partners::blast_partners::apply_cap`;
until then the old cap still works. Then check the recipient and reset it with
`blast_partners::blast_partners::set_recipient` if the old cap changed it.

**Can one company have several deals?** Yes. Each deal is its own `Partner` with
its own share and recipient; one `PartnerCap` can manage all of them.

**Can another app use my partner code?** Yes. The `Partner` is a public shared
object; any app can name it on a product that accepts it, and you earn on that
flow.

**How do I reconcile income?** Sum `PartnerPaid<T>` by `partner_id` and coin
type, and join each with the product event in the same transaction for trade
detail.

**Can I charge my own users an extra fee?** Not through `blast_partners`. Take
your own fee in your own PTB commands (split it from the user's coin and send it
where you like); Blast takes no cut of it.
