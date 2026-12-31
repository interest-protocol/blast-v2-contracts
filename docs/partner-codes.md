# Partner codes

Partner codes let apps that build on Blast earn from the flow they bring. A
partner is paid a share of the fees Blast charges on the flow that names it,
straight to its address, when the product settles those fees. Boosts settles in
each trade's own transaction. The launchpad, presales and LP vaults hold Blast's
fees until anyone calls their payout. Holders never pay for it. On the launchpad
and on presales a partner is chosen once, when the coin or the sale is created.

The decisions and their alternatives are recorded in
[ADR 0095](decisions/0095-partner-codes.md), for the launchpad in
[ADR 0098](decisions/0098-launch-creation-fee-and-partners.md), and for presales
in [ADR 0106](decisions/0106-presale-partners.md). This page
explains how the program works for integrators, partners and Blast's operators.

## The idea in one example

A Boost vault charges a fee on every mint and redeem. The fee has two parts:

- the **reserve fee**, which stays in the vault as margin that protects holders;
- **Blast's admin fee**, which is Blast's revenue.

A partner code only ever divides Blast's admin fee. Say a user mints 10,000 USDC
of a Boost through a wallet whose partner share is 40%. The vault charges 30 bps,
and Blast's admin share is 50%.

| Part | Amount | Who gets it |
| --- | --- | --- |
| Fee | 30.00 USDC | charged on the 10,000 USDC mint |
| Reserve fee | 15.00 USDC | stays in the vault for holders, exactly as without a partner |
| Blast's admin fee | 15.00 USDC | split below |
| Partner's share | 6.00 USDC | 40% of Blast's admin fee, sent to the wallet's recipient address |
| Blast keeps | 9.00 USDC | the rest of the admin fee |

The partner's share rounds down, so any leftover fraction of an atom stays with
Blast. [Rounding](#rounding-and-repricing) applies to each payout separately. The rates above are an illustration; Blast sets each vault's live rates
within the caps fixed at issuance.

## What each side gets

**Users** pay the vault's normal fee. Their shares, their redemption amount and
their price are identical with or without a partner.

**Partners** are paid on Boosts in the vault's collateral (USDC at launch) as each
trade they bring happens: nothing accrues on Blast's side and there is nothing to
claim. On the launchpad and presales the fees accrue first and are paid at
settlement, in a call anyone can make.
A partner that wants to charge its users more, or give them something back, does
that in its own transaction.

**Holders** are untouched: a partner is only ever paid out of Blast's own cut.

**Blast** pays partners only from revenue earned on the flow they brought, and
never more than 80% of it.

## For integrators

- Without a partner code, call `mint` and `redeem` as before. Nothing about them
  changed, and they cost nothing extra.
- With a partner code, call `mint_with_partner` or `redeem_with_partner`, passing
  your `Partner` object right after the `Protocol` object. They do exactly what
  the plain calls do, then pay your share of Blast's fee on that trade.
- Boosts pays only partners it accepts; naming any other partner aborts the
  trade. Before building a partner trade, read the partner's `PartnerKey` field
  on the Boosts `Protocol`: it is accepted while the field exists and the clock is
  before its value. Otherwise call the plain entry points.
- The partner object is only read, so naming a busy partner adds no contention
  of its own.
- To charge your own fee, split it from the user's coin in your own transaction
  and send it wherever you like. The user sees and signs it like any other
  transfer, and Blast takes no cut of it.

## For partners

A company holds one `PartnerCap` for all its deals with Blast. Each deal is its
own `Partner`, with its own share and recipient, for example 50% of Blast's fee
on Boosts and 8% on another product.

| Term | Set by | When it takes effect |
| --- | --- | --- |
| Share of Blast's fee, 0% to 80%, per deal | Blast | at registration; each later change once applied, at least seven days after Blast proposes it |
| Recipient address, per deal | you, with your cap | immediately, for every later settlement |
| Which cap manages a deal | Blast names the cap and its holder; the holder confirms | the first cap as soon as you confirm it; a replacement once applied, at least seven days after you confirm it |
| Which products accept a deal | Blast, per product | added at once; removed seven days after Blast removes it |

- You can mint your own cap with `new_cap` (for example straight into your
  multisig) and give Blast its ID and the address that holds it. Blast registers
  each deal and nominates that cap. Each deal earns its agreed share from
  registration.
- Confirm each deal with `confirm_cap`, signed by the holding address and passing
  the cap. Until you do, no cap manages the deal: it is paid at the recipient
  Blast registered, and nobody can change that recipient. Confirming proves that
  the cap exists and that you hold it, so a mistyped ID can never take your deal.
- Change where a deal pays you with `set_recipient`, holding your cap. It applies
  at once. Whoever holds the cap controls where every deal under it pays, so keep
  it somewhere safe.
- Pay to an address that can sign. Quote payouts on the launchpad and presales
  arrive as a `PayoutCredit`, which a signing address redeems with
  `withdraw_credit`. An object address works only if that object's own module
  calls `receive_credit` for credits and receives ordinary coins itself; at any
  other object address the payout is lost for good.
- Blast cannot change your share or your cap without seven days' notice, which
  anyone can read on chain. After the notice anyone, you included, applies the
  change; Blast may cancel it instead. The notice is fixed in the published code.
- A deal pays only on the products that accept it: Boosts accepts a deal once
  Blast adds it there. If Blast removes it, it stays accepted, and paid, for
  seven more days.
- If you lose your cap, mint a new one and ask Blast to nominate it for your
  deals. Confirm each one; each move can be applied seven days after you confirm,
  and until then the old cap still works. Whoever holds it can point your payouts,
  including fees already earned but not yet settled, at their own address. That
  address stays after the new cap applies, so check your recipient then and call
  `set_recipient` if it changed. Hold the cap in a multisig.
- Every payment emits `PartnerPaid` with your partner ID and the amount you
  received, and the product records the trade in its own event (for Boosts,
  `PartnerFeePaid`), so you can reconcile your income from events alone.
- Your code is a public object, and any app can name it on a product that
  accepts it. If another app does, you still earn on that flow.

### Rounding and repricing

- **Each payout rounds down on its own.** A payout gives you
  `floor(balance × share / 10,000)` of each asset it settles. If the same fees are
  settled in two calls instead of one, you can receive one atomic unit less per
  asset, and Blast keeps it. With a 33% share, 10 units settled at once pay 3;
  settled as 5 and 5 they pay 1 and 1. On a coin with six decimals, one unit is
  0.000001. You are owed the sum of the rounded payouts, not the rounded share of
  the total.
- **A share change reprices every unclaimed balance.** Held fees carry no record
  of the share in force when they were earned. Say a launch holds 1,000 USDC of
  Blast fees earned while your share was 40%. Settled now, they pay you 400 USDC.
  Settled after a change to 20% is applied, they pay 200 USDC; after a change to
  60%, 600 USDC. Only Blast's own fees move, and every change is public for seven
  days first. Anyone can settle any balance during those days, so claim before a
  cut can be applied if you want the old share on what you already earned.

## For Blast's operators

- **Registering a deal.** The partner administrator (the
  `blast_partners::PartnerAdmin` role in the Blast ACL) calls `register_with_holder`
  with the company's cap ID, the address that holds it, the recipient and the
  share. The older
  `register` is deprecated and always aborts. For a new company, mint a cap with `new_cap` and send it to them, or
  use a cap they minted. Run `scripts/check_partner_cap.py` on the cap and holder
  first. The deal earns at once; its cap manages it once the holder calls
  `confirm_cap`. A wrong cap ID or holder can never be confirmed by the wrong
  party and is corrected with `nominate_cap`, without a delay. The one mistake the
  chain cannot see is naming a stranger's cap together with that same stranger as
  holder, so agree the holding address over a channel you trust.
- **Use the current package ID.** Version 1 of `register` and `schedule_cap` stays
  callable after the upgrade and still binds any cap ID without confirmation.
  Only a `PartnerAdmin` can call it, so point the console, the SDK and every
  script at the upgraded package ID, and check that each new partner's
  `cap_nomination` is present.
- **Accepting a deal on Boosts.** After registering it, the Boosts risk
  administrator calls `operations::add_partner` with the `Partner`; it applies
  at once. Accept each deal only on the product it was priced for.
- **Ending a deal on Boosts.** `operations::remove_partner` takes effect seven
  days later, after which trades naming it abort. Adding it again meanwhile
  cancels the removal. To keep attributing the flow but pay nothing, schedule
  and apply a zero share instead.
- **Changing a tier.** `schedule_share` proposes the new share; anyone calls
  `apply_share` once seven days have passed. A different proposal replaces a
  pending one and restarts the seven days; `cancel_share` discards one, even
  after it is ready. It reprices every unsettled balance of that partner, so
  settle held fees first if the old share should apply to them. Tiers are
  reviewed off chain from the Blast fee kept on each partner's flow, which wash
  volume and free-riding lower rather than raise.
- **Switching a deal off everywhere.** Schedule and apply a zero share. Apps that
  still name it keep working and pay the normal fee to Blast.
- **Replacing a lost or stolen cap.** `nominate_cap` names the new cap and its
  holder, one call per deal. The holder calls `confirm_cap`, and `apply_cap` moves
  the deal once seven days have passed from that confirmation. A thief holding the old cap can redirect
  payouts until then, so have the company confirm the same day and tell
  integrators to stop naming those deals meanwhile. Launches, presales and vaults already bound to
  the deal keep paying it, and anyone can settle their held fees, so settle them often to keep that
  exposure small. A redirect survives the new cap: its holder must check the recipient, and reset it with
  `set_recipient`, right after `apply_cap`. `cancel_cap` discards a
  nomination or a confirmed cap that has not been applied.
- **At launch,** bind the canonical `blast_partners` and `blast_admin`
  publication records. Their immutability is deferred until final audit; native
  compatible UpgradeCaps are held by the shared manager with a 48-hour wait
  per request. Commit `Published.toml` so the
  adapter's mainnet build links to the intended lineage. Then publish the Boosts adapter fresh,
  grant `PartnerAdmin` on the Blast ACL, and add each Boosts deal. Also set each
  vault's admin share: while it is zero, as it is at activation, Blast earns
  nothing and so partners earn nothing.
- **Deny lists.** If a recipient is blocked by the collateral's deny list, trades
  naming that deal are expected to fail; the release rehearsal confirms it. The
  partner fixes it at once by setting a new recipient; until then integrators
  can call the plain entry points.

### Halting payments

`blast_partners` has no shared version and no pause. `pay`, `credit` and
`credit_partner` are public and spend only the balance their caller passes in,
and every published version of them stays callable after an upgrade. A pause in
this package would therefore stop nothing: a caller could use the original `pay`.
Payments stop in the products that hold Blast's fees:

| To stop | Do this | Takes effect |
| --- | --- | --- |
| New Boosts trades for one deal | `operations::remove_partner` | after seven days |
| Boosts partner mints | pause Boosts deposits, which stops every mint | at once; redemptions stay open and still pay the partner |
| New launches or sales naming a deal | `launch_config::remove_partner`, `creation_policy::remove_partner` | after seven days; existing ones keep paying |
| One deal everywhere | schedule and apply a zero share | after seven days |
| Launch, presale and vault payouts | upgrade that product: the payouts check its package version and have no pause bit | after its upgrade notice, 48 hours |

Revoking `PartnerAdmin` stops new registrations and changes at once, in every
version. It does not stop payments.

## On the launchpad

Launching a coin costs a creation fee in SUI, which Blast sets. A launch can
name one partner, and only when it is created; nothing can change it later.
That partner is paid its share of every fee Blast takes on the launch, all at
once, whenever anyone claims Blast's fees from the launch:

- the creation fee;
- Blast's part of every curve trade fee, the opening round's included, in Meme
  and Quote;
- Blast's one-time Meme and Quote migration fee, which joins the launch's fees
  when it migrates.

The creator's part of each trade fee and the sell burn are never divided with
the partner.

After migration the partner also earns its cut of Blast's LP fees on the
launch's pool and of the migration residuals, which go to Blast
([ADR 0137](decisions/0137-shared-launch-stack-core-vault-and-venues.md)). The
launch's vault inherits its partner and holds Blast's residuals, and at each
fee collection Blast's LP fees, instead of paying them. Anyone may then call
`blast_vault::vault::pay_protocol_fees_with_partner`, which pays the partner its
cut of each asset and the core `Treasury` the rest; the SDK adds it to every
collection on a partnered vault. Vaults of launches without a partner pay
Blast at migration and at each collection.

- **Integrators** that create coins call `launch::set_partner` on the
  initializer, passing the `Partner` object and the `Clock`, alongside the other
  creation settings; `finalize` is the same with or without a partner. The
  creation fee must be exactly the one set in `LaunchConfig`. Trading never
  takes the partner: `buy`, `sell` and the opening round are the same on every
  launch.
- **Partners** are paid at the claim, not when each fee is charged. Anyone may
  claim, the partner included, and no caller chooses where the money goes
  ([ADR 0105](decisions/0105-permissionless-launch-fee-claims.md)):
  `claim_protocol_fees_with_partner` pays the partner its share and Blast's
  treasury the rest, and `claim_protocol_fees` refuses a partnered launch.
  `ProtocolFeesClaimed` records both parts and the treasury paid, and
  `LaunchCreated` records the partner and the creation fee.
- **Operators.** The fee administrator (`FeeAdmin`) schedules the creation fee
  with `launch_config::schedule_creation_fee`, which anyone applies after its
  notice. It also accepts deals with
  `launch_config::add_partner`, which applies at once, and ends them with
  `launch_config::remove_partner`, which applies seven days later. Removing a
  deal only stops new launches from naming it. Launches that already name it
  keep paying it, unless its share is scheduled to zero. The treasury
  administrator (`TreasuryAdmin`) schedules where Blast's fees are paid with
  `blast_treasury::schedule_destination` on the core `Treasury`, once that
  address has signed `blast_treasury::accept_destination`. Anyone
  applies it with `apply_destination` after its notice. Every later claim pays that
  address the creation fee, the migration fee and each launch's trade fees;
  Blast's LP fees and migration residuals go to the same `Treasury`.

## On presales

A presale can name one partner, and only when it is created; nothing can change
it later. When the sale succeeds, that partner is paid its cut of Blast's fee on
the raise and, after migration, of Blast's LP fees on the sale's pool. Blast's
token fee is never divided with a partner.

Say a sale raises 100,000 USDC, Blast's raise fee is 2%, and the partner's cut is
40%. Blast's fee on the raise is 2,000 USDC; the partner receives 800 USDC and
Blast keeps 1,200. Buyers, the creator, the raise recipients and the
pool receive exactly what they would without a partner.

- **Integrators** that create sales call `blast_presale::set_partner` on the
  sale's `PresaleInitializer`, passing the presale `CreationPolicy`, the
  `Partner` object and the `Clock`, after `new` and before `finalize`. Every migrator supports it, a
  partner's own vendor package included. Commitments, claims and migration are
  the same on every sale.
- **Partners** are paid after the sale migrates. A partnered sale's migration
  holds Blast's fees in the sale, and
  `blast_presale::pay_protocol_fees_with_partner` then pays the partner its cut
  in force of Blast's raise fee and pays Blast the rest.
  Anyone can call it, once, and the SDK adds it to the migration transaction.
  Nothing is paid if the sale is refunded. `ProtocolFeesPaid` records what Blast
  kept and the partner's `partner_quote`, and `PresaleOpened` records the
  partner.
- **After migration** the sale's vault inherits its partner, and each LP-fee
  collection holds Blast's LP fees in the vault
  ([ADR 0137](decisions/0137-shared-launch-stack-core-vault-and-venues.md)).
  Anyone may then call `blast_vault::vault::pay_protocol_fees_with_partner`,
  which pays the partner its cut of each asset and the core `Treasury` the
  rest; the SDK adds it to every collection on a partnered vault.
  `blast_core_events::ProtocolFeesPaid` records the payment. A presale's
  migration residuals belong to its owner, so the partner takes no cut of
  them.
- **Operators.** The presale `FeeAdmin` accepts deals with
  `creation_policy::add_partner`, which applies at once, and ends them with
  `creation_policy::remove_partner`, which applies seven days later. Removing a
  deal only stops new sales from naming it; sales that already name it keep
  paying it, unless its share is scheduled to zero.

## Guarantees

These properties are enforced by the contracts and covered by tests; the fourth
also rests on how each package is published:

1. The reserve fee, the shares minted and the redemption payout are the same with
   or without a partner. On the launchpad, trades, the creator's fees and the
   sell burn are the same with or without a partner. On presales, what buyers,
   the creator, the recipients and the pool receive is the same with or without
   a partner.
2. A partner is paid at most 80% of Blast's fee, rounded down; Blast keeps the
   rest.
3. Minting and redeeming through your own code always costs at least as much as
   it pays back: the reserve fee and at least a fifth of Blast's fee are still
   charged.
4. No change of share, and no replacement of a confirmed cap, takes effect sooner
   than seven days after it was last proposed or confirmed, under the published
   code. The partner package is upgradeable, so upgrades remain a trust
   assumption; the Boosts removal notice holds as
   long as the Boosts adapter, which is upgradeable, keeps it.
5. Only the cap managing a deal can change its recipient, and under the current
   version a cap manages a deal only after the holder Blast named presented it;
   only Blast's partner
   administrator can register deals, schedule shares and nominate caps;
   only the Boosts risk administrator can add or remove deals on Boosts, only
   the launchpad fee administrator on the launchpad, and only the presale
   fee administrator on presales. A launch's or a sale's partner never changes.
6. On Boosts, Blast never holds partner money, and there is no claim step to
   miss. On the launchpad, a partner's share of Blast's fees waits in the launch
   until anyone claims, the partner included, and no claim pays Blast without
   paying the partner in the same call. On presales, a partnered sale's Blast
   fees wait in the sale until anyone pays them, and Blast cannot be paid
   without paying the partner in the same call. After migration, on both
   products, a partnered vault's Blast LP fees wait in the vault on the same
   terms.
