## Cetus and Bluefin venues

### What it is

Package `blast_migrators` holds the two venues a Blast sale can migrate to: Cetus
(`blast_migrators::cetus`) and Bluefin (`blast_migrators::bluefin`). Both products use them:
launchpad launches and presales. A venue takes part in a sale twice. At creation its `prepare` call
records the coin's pool tier and returns a sealed `blast_core::migration::VenueTicket` that the
product's `new` (for a launch, `launch::new`) redeems, so the sale can migrate only to that venue.
When the sale is ready, one PTB calls the product's own `migrate` (for a launch, `launch::migrate`),
which returns the sealed `blast_core::migration::Migration`, and then the venue's `migrate`, which
redeems it, creates a new full-range pool seeded with the sale's Meme and Quote, and locks the
position in a new shared `blast_vault::vault::Vault`, which has no removal path. Afterwards anyone
collects the position's trading fees through the venue; the vault pays Blast its share and splits
the rest by the vault's fee split. The vault itself (fee split, owner claims, partner payouts,
holder rewards) is described in the vault guide; this guide covers what the venues do and what each
call needs. The package imports no product and no product imports it.

### Objects and authority

#### Shared objects

| Object | How many | What it does |
| --- | --- | --- |
| `blast_migrators::venue_config::VenueConfig` | singleton | Venue-owned records, written once per coin and never removed: each Cetus coin's `PoolCreationCap` and tick spacing, and each Bluefin coin's tier. |
| `blast_admin::package_version::PackageVersion` | singleton, typed `PackageVersion<BLAST_MIGRATORS>` by `blast_migrators::blast_migrators::BLAST_MIGRATORS` | This package's version; every venue call checks it first. It defines no pause bits. |
| `blast_admin::package_admin::PackageAdmin` | singleton, typed `PackageAdmin<BLAST_MIGRATORS>` | Sealed custody of this package's `Publisher` and `UpgradeCap`, in Blast's generic package administration. |
| `blast_vault::vault::Vault<Meme, Quote>` | one per migrated sale | Created and shared by `migrate`; holds the venue position and the fee balances (vault guide). |

Calls also take objects from other packages:

- The product: at creation the creator passes its owned
  `blast_core::sealed_treasury_cap::SealedTreasuryCap<Meme>` to `prepare`, with, for Cetus, the
  product's `blast_core::sealed_treasury_cap::VenueAdmission` of the venue from an earlier command
  (`launch_config::venue_admission` or `creation_policy::venue_admission`); at migration the venue
  takes the `blast_core::migration::Migration<Meme, Quote>` value the product's `migrate` returned
  earlier in the PTB, and no product object.
- Vault: `blast_vault_package::VaultRegistry` (migrate only), the vault package's
  `blast_admin::package_version::PackageVersion` (typed by `blast_vault_package::BLAST_VAULT_PACKAGE`),
  and the shared `blast_core::blast_treasury::Treasury` that Blast's LP fees go to.
- Sui: the Meme's Coin Registry `Currency<Meme>` (shared; mutable for collections and buybacks,
  which burn Meme; read-only in Bluefin `prepare` and `migrate`), the Quote's `Currency<Quote>`
  (Bluefin migration only), and `Clock` at `0x6`.
- Cetus: `GlobalConfig`, `Pools`, the pair's `Pool<CoinA, CoinB>`, and Cetus LP Burn's
  `BurnManager`, all shared.
- Bluefin: its `GlobalConfig` and the pair's `Pool<Meme, Quote>`, both shared.

#### Venue witnesses

`blast_migrators::cetus::Venue` and `blast_migrators::bluefin::Venue` are the venues'
sealed witnesses; only their own module constructs them. A venue's witness issues its tickets,
redeems its sales' migrations, keys its position inside the vault, and authorizes its fee
collections. Blast admits each witness type in each product's venue list (the launchpad's
`LaunchConfig`, so launches may start on it) and in the vault's `VaultRegistry` (so it may create
vaults), which must also list each product's package witness, for launches
`blast_fun::blast_fun::PackageWitness`, as the package witness that seals its sales' vault terms.

#### Who may call what

| Call | Who |
| --- | --- |
| `blast_migrators::cetus::prepare`, `blast_migrators::bluefin::prepare` | holder of the coin's sealed `TreasuryCap<Meme>` (the creator), in the sale's creation PTB |
| `blast_migrators::cetus::migrate`, `blast_migrators::bluefin::migrate` | anyone, with the `Migration` the product's `migrate` returned in the same PTB |
| `blast_migrators::cetus::collect_fees`, `blast_migrators::bluefin::collect_fees` | anyone |
| `blast_migrators::cetus::collect_reward`, `blast_migrators::bluefin::collect_reward` | anyone |
| `blast_migrators::cetus::readiness`, `blast_migrators::bluefin::readiness` | anyone; only a product's delayed venue recovery uses the result |
| `blast_migrators::cetus::settle_and_apply_fee_split`, `blast_migrators::bluefin::settle_and_apply_fee_split` | anyone, once the vault's proposed split is ready |
| `blast_migrators::cetus::compound_auto_lp`, `blast_migrators::bluefin::compound_auto_lp` | Blast admin: `AutoLpAdmin`, with an `AdminCap` |
| `blast_migrators::cetus::compound_auto_lp_restricted`, `blast_migrators::bluefin::compound_auto_lp_restricted` | Blast admin: `AutoLpAdmin`, with a `RestrictedAdminCap` |
| `blast_migrators::cetus::buyback_and_burn`, `blast_migrators::bluefin::buyback_and_burn` | Blast admin: `blast_core::blast_domain::BuybackAdmin` |
| `blast_admin::package_admin::schedule_upgrade`, `blast_admin::package_admin::authorize_upgrade`, `blast_admin::package_admin::commit_upgrade`, `blast_migrators::blast_migrators::activate_upgrade`, `blast_admin::package_admin::schedule_make_immutable`, `blast_admin::package_admin::make_immutable`, `blast_admin::package_admin::schedule_upgrade_delay`, typed `<BLAST_MIGRATORS>` | Blast admin: `blast_admin::package_admin::UpgradeAdmin<BLAST_MIGRATORS>` |
| `blast_admin::package_admin::cancel_upgrade_action<BLAST_MIGRATORS>` | Blast admin: `blast_admin::package_admin::CancelAdmin<BLAST_MIGRATORS>` |
| `blast_admin::package_admin::wrap<BLAST_MIGRATORS>` | holder of the package's `blast_admin::package_version::Publication` and native `UpgradeCap` (once, at deployment) |

The vault's own calls (owner claims, fee-split proposals, partner payouts, holder rewards) are listed
in the vault guide; the owner acts there with an owner proof from the sale's product (for a launch,
`launch::prove_owner`). A Blast
admin signs in with `blast_acl::sign_in` on the shared `blast_acl::ACL` to get the role's
`blast_acl::AdminWitness`. Integrators cannot call admin functions.

#### Trust assumptions

- **Upgradeable package.** `UpgradeAdmin` can authorize compatible upgrades of this package after
  the upgrade notice (48 hours at publication). Positions are held by the vault package, under the
  venue's key: the Cetus migration liquidity is also burned through Cetus LP Burn, whose
  `CetusLPBurnProof` can only collect fees.
- **Venue operators.** Cetus's pool-manager role can create a reserved pair's pool without the
  coin's `PoolCreationCap`. If it does so first, Cetus migration aborts, and a launch can use delayed
  venue recovery. A funded presale retains its bounded refund exit. If Cetus stops registering the sale's tick spacing, migration
  aborts and the sale stays ready to migrate.
- **Auto-LP price risk.** The keeper chooses when to add and supplies the price bounds. Overly
  broad bounds can allow an unfavorable price. The on-chain cap and cooldown limit how much
  liquidity can be added while a price is distorted. They cannot guarantee price recovery.
- **Buyback timing.** The burn route's Quote waits until a `BuybackAdmin` acts; nothing forces a
  buyback.

### Lifecycle

1. **Prepare** (creation PTB): the venue records the coin's tier in `VenueConfig` and returns a
   `VenueTicket<Meme, Quote>`; the product's `new` redeems it and stores the venue. A coin is
   prepared once. The records are write-once. A later call can reissue a lost ticket
   while the creator still holds the seal.
2. **Sale**: the launch trades until `MigrationReady`, or the presale fills (product guides).
3. **Migrate**: in one PTB the product's `migrate` returns the sale's `Migration`, and the venue's
   `migrate` redeems it, creates the pool, and creates and shares the vault. A `Migration` cannot be
   dropped or stored, so a PTB that does not redeem it aborts, and a failed venue migration aborts the
   whole transaction, product step included: the sale stays ready to migrate.
4. **Collect**: any number of fee collections, fee-split changes, and buybacks through the venue.
   The current code exposes no position withdrawal; vault and venue upgrades can change custody
   behavior while those packages remain upgradeable.

### Flows

Bluefin preparation reserves a trailing mutable `TxContext`, like Cetus preparation.
Sui supplies it for PTB calls; direct Move callers forward their context.

Every venue call takes the migrators `PackageVersion<BLAST_MIGRATORS>` (shared) and checks it
before anything else. Calls that also mutate the vault take the vault package's version too, because
each package checks only its own version.

#### Prepare a coin on Cetus (creator, inside the sale's creation PTB)

`blast_migrators::cetus::prepare` (type arguments `<Meme, Quote>`) takes, in order: the migrators
`PackageVersion`, `VenueConfig` (mutable), Cetus `GlobalConfig`, Cetus `Pools` (mutable), the
`SealedTreasuryCap<Meme>` (owned, by mutable reference), the product's `VenueAdmission` of this
venue (a value from an earlier command of the same PTB), and `tick_spacing: u32`. It:

1. Checks that Cetus registers a fee rate for `tick_spacing` (Cetus aborts otherwise) and that
   Cetus allows both coins (`blast_migrators::errors::ECoinDenied`).
2. Borrows the treasury cap from its seal with the admission (core guide: a wrong product or a
   wrong venue aborts there), mints the Meme type's single Cetus `PoolCreationCap` from it, and
   registers the pair at `tick_spacing`. Cetus aborts if it refuses the pair there.
3. Stores the cap under `blast_migrators::cetus::CreationCapKey` and the tick spacing under
   `blast_migrators::cetus::PoolTierKey` in `VenueConfig`, with no path to remove either, and
   emits `blast_migrators::events::CetusPoolReserved`.
4. Returns a `blast_core::migration::VenueTicket<Meme, Quote>` sealed by
   `blast_migrators::cetus::Venue`.

After this, only that cap (or Cetus's pool-manager role) can create the pair's Cetus pool at that
tick spacing, so no buyer can pre-create the migration pool at a price of their choosing. The fee
rate is whatever Cetus registers for the tick spacing.

`prepare` cannot tell whether a pool for the pair already exists, because Cetus's own lookups abort
when there is none. Only `migrate` establishes that. Cetus can also deny a coin after `prepare`.
In both cases the sale stays ready to migrate and its recovery path applies.

#### Prepare a coin on Bluefin (creator, inside the sale's creation PTB)

`blast_migrators::bluefin::prepare` (type arguments `<Meme, Quote>`) takes, in order: the migrators
`PackageVersion`, `VenueConfig` (mutable), the `SealedTreasuryCap<Meme>` (owned, by immutable
reference, proving the caller controls the coin; Bluefin never borrows the cap), the Meme's
`Currency<Meme>` (read-only), `tick_spacing: u32`,
and `fee_rate: u64`. It aborts with `blast_migrators::errors::EInvalidTier` unless `tick_spacing` is
in 1..=400 and `fee_rate` in 1..=20,000 (Bluefin's own pool-creation bounds, checked here because
Bluefin checks them only at pool creation), then with `blast_migrators::errors::ESymbolTooLong`
when the Meme symbol is longer than 32 bytes (the pool and its position store it). It stores a
`blast_migrators::bluefin::PoolTier` under `blast_migrators::bluefin::PoolTierKey` in `VenueConfig`,
emits `blast_migrators::events::BluefinPoolTierRecorded`, and returns a `VenueTicket<Meme, Quote>`
sealed by `blast_migrators::bluefin::Venue`. It needs no Bluefin objects.

Either way, pass the ticket to the product's `new` in the same PTB (for a launch, `launch::new`,
with the same sealed `TreasuryCap` by value, which only the product opens; launchpad guide, Flow 3).
The ticket cannot be stored or dropped.

#### Migrate to Cetus (anyone)

Nothing requires a separate transaction, so the PTB that completes a sale can migrate too.

1. Work out Cetus's coin order. Cetus orders a pool's coins `CoinA` and `CoinB` by type name, and
   the venue checks the order with Cetus's own `is_right_order<CoinA, CoinB>` (in Cetus's `factory`
   module). Dev-inspect it, or dry-run `migrate` with either order: the wrong one aborts with
   `blast_migrators::errors::EInvalidCoinOrder`.
2. Call the product's `migrate` (for a launch, `launch::migrate`; launchpad guide). It returns the
   sale's `Migration<Meme, Quote>`.
3. Call `blast_migrators::cetus::migrate` with type arguments `<Meme, Quote, CoinA, CoinB>` and, in
   order: the `Migration` result of step 2 (by value), the migrators `PackageVersion`,
   `VenueConfig`, Cetus `GlobalConfig`, Cetus `Pools` (mutable), LP Burn `BurnManager` (mutable),
   `VaultRegistry` (mutable), the vault `PackageVersion`, `Treasury`, and `Clock`. It returns
   nothing; the caller receives no object.

Inside the venue call, in order:

1. Checks the coin order (`blast_migrators::errors::EInvalidCoinOrder`) and that `{CoinA, CoinB}`
   is exactly `{Meme, Quote}` (`blast_migrators::errors::EWrongCoinPair`).
2. Redeems the `Migration` with its witness, receiving the pool's Meme and Quote and the vault's
   terms; a hand-off sealed for any other venue aborts.
3. Reads the coin's tick spacing from `VenueConfig` and Cetus's full-range ticks for it.
4. Computes the opening price from those atomic amounts with
   `blast_core::migration::sqrt_price_x64` (see Economics), creates the pool with the reserved
   `PoolCreationCap` at the recorded tick spacing, and seeds full-range liquidity with exactly the
   handed-off balances. It never adopts an existing pool.
5. Burns the position through Cetus LP Burn; Cetus records the liquidity as permanently locked.
6. Creates the vault from the terms with `blast_vault::vault::new` (aborts unless the registry
   admits `blast_migrators::cetus::Venue` and the terms' package witness), attaches the `CetusLPBurnProof`
   and Cetus's leftover coins with `blast_vault::vault::share_with_position`, and shares the vault.
   The leftovers are migration residuals, settled by the terms.

#### Migrate to Bluefin (anyone)

Bluefin pools always have Meme as coin A: `Pool<Meme, Quote>`.

1. Split a `Coin<SUI>` worth exactly the SUI pool-creation fee Bluefin currently configures. Bluefin
   aborts on any other amount, and the whole coin is paid.
2. Call the product's `migrate`; it returns the sale's `Migration<Meme, Quote>`.
3. Call `blast_migrators::bluefin::migrate` with type arguments `<Meme, Quote>` and, in order: the
   `Migration` result (by value), the migrators `PackageVersion`, `VenueConfig`, `Currency<Meme>`,
   `Currency<Quote>`, Bluefin `GlobalConfig` (mutable), `VaultRegistry` (mutable), the vault
   `PackageVersion`, `Treasury`, the `Coin<SUI>` fee (by value), and `Clock`.

The call redeems the hand-off and uses the prepared tier. When a recovered launch has no
Bluefin record, the tier is spacing 60 and fee rate 3,000.
The pool's name is a display label, not an identifier: symbols are not unique, so identify a pool by
its object ID or coin types. The pool uses the first 32 bytes of each symbol and empty icons, so a long symbol never blocks a
migration. Before opening the full-range position, Blast
sets the pool manager to `0x0`. The caller retains no manager authority. The position and
residuals follow the vault terms.

#### State a venue's readiness (anyone, for a delayed venue recovery)

A launch's `VenueAdmin` can move a graduated launch to another venue after a notice (launchpad
guide). The launchpad takes a `blast_core::migration::VenueReadiness<Meme, Quote>` from that venue,
in the same PTB, so a venue that cannot take the coin is refused before the notice starts.

- Cetus: `blast_migrators::cetus::readiness`, type arguments `<Meme, Quote, CoinA, CoinB>` with the
  coins in Cetus's order, takes the migrators `PackageVersion`, `VenueConfig`, Cetus `GlobalConfig`,
  and Cetus `Pools` (mutable). It aborts with `blast_migrators::errors::EVenueNotPrepared` unless
  the coin was prepared on Cetus at creation and Cetus still holds that reservation, and with
  `blast_migrators::errors::ECoinDenied` when Cetus denies a coin. A sale that started on another venue
  has no Cetus reservation, and can never get one.
- Bluefin: `blast_migrators::bluefin::readiness<Meme, Quote>` takes only the migrators
  `PackageVersion`. Bluefin needs no reservation.

The value says the venue is ready now. It can be dropped, and it does not bind the venue later.

#### Collect LP fees (anyone)

Anyone may collect, as often as they like. A collection that finds no fees is valid.

- Cetus: `blast_migrators::cetus::collect_fees`, type arguments `<Meme, Quote, CoinA, CoinB>`,
  with the `Vault<Meme, Quote>` (mutable), migrators `PackageVersion`, vault `PackageVersion`,
  `Treasury`, `Currency<Meme>` (mutable), Cetus `GlobalConfig`, LP Burn `BurnManager`, and the
  vault's Cetus `Pool<CoinA, CoinB>` (mutable). It takes no `Clock`.
- Bluefin: `blast_migrators::bluefin::collect_fees`, type arguments `<Meme, Quote>`, with the
  `Vault<Meme, Quote>` (mutable), migrators `PackageVersion`, vault `PackageVersion`, `Treasury`,
  `Currency<Meme>` (mutable), Bluefin `GlobalConfig`, the vault's `Pool<Meme, Quote>` (mutable), and
  `Clock`.

Order of operations:

1. On Cetus, prove the coin pair (`blast_migrators::errors::EWrongCoinPair`). Check the pool is
   the vault's own (`blast_migrators::errors::EPositionPoolMismatch`).
2. Collect fees. Cetus: from the burned position through LP Burn, plus the auto-LP position's fees
   once it exists. Bluefin: from the migration position.
3. Split through `blast_vault::vault::split_fees`: Blast's share of each asset (rounded up) is paid to
   the `Treasury` at once, or held for the partner when the sale named one; the rest is apportioned
   over the vault's fee split. Address routes are paid as coins; the owner, auto-LP, and
   holder-reward routes accrue in the vault; the burn route's Meme is burned and its Quote kept for
   buybacks. A zero collection moves and emits nothing.

Collection never adds liquidity: the auto-LP share waits in the vault for `compound_auto_lp`
below, so a venue refusing an add can never block collecting fees.

#### Collect venue rewards (anyone)

A venue can pay reward tokens to the liquidity in a pool. Call `collect_reward` once per reward
token `Reward`; read the pool's reward list for the tokens it pays.

- Cetus: `blast_migrators::cetus::collect_reward`, type arguments
  `<Meme, Quote, CoinA, CoinB, Reward>`, with the `Vault<Meme, Quote>` (mutable), migrators
  `PackageVersion`, vault `PackageVersion`, `Currency<Meme>` (mutable), Cetus `GlobalConfig`,
  LP Burn `BurnManager`, Cetus `RewarderGlobalVault` (mutable), the vault's `Pool<CoinA, CoinB>`
  (mutable), and `Clock`. It collects for the burned position and the auto-LP position.
- Bluefin: `blast_migrators::bluefin::collect_reward`, type arguments `<Meme, Quote, Reward>`, with
  the `Vault<Meme, Quote>` (mutable), migrators `PackageVersion`, vault `PackageVersion`,
  `Currency<Meme>` (mutable), Bluefin `GlobalConfig`, the vault's `Pool<Meme, Quote>` (mutable), and
  `Clock`.

It checks the pool is the vault's own (`blast_migrators::errors::EPositionPoolMismatch`), collects,
and divides the whole amount with `blast_vault::vault::split_emission` (vault guide). Blast takes no
share. A reward in the Meme or the Quote follows every route of the fee split. Of another token,
address routes receive their parts and the owner claims the rest with
`blast_vault::vault::claim_owner_emission`. The vault's current split applies when the call runs, and
`settle_and_apply_fee_split` does not collect rewards. Collect every reward token before it, or
earlier in the same transaction.

#### Compound auto-LP (Blast admin: `AutoLpAdmin`)

A keeper supplies its owned `AdminCap` and the shared `ACL`. A keeper that holds the soulbound
`RestrictedAdminCap` calls `compound_auto_lp_restricted` instead, with the same other arguments.
Each private `entry` checks the live `AutoLpAdmin` role internally. The keeper supplies positive,
ordered, inclusive minimum and maximum Q64.64 sqrt prices in the pool's coin order, derived from a
trusted off-chain quote and its maximum slippage. A spot read from the same pool alone is not a
trusted reference. Convert price slippage to sqrt-price bounds with outward rounding; do not apply
price BPS directly to the sqrt price. A call that finds nothing the pool takes is valid and adds nothing.

Each endpoint takes the shared pool by value and re-shares it as its final operation. The input
cannot be used by later PTB commands; the same pool remains available to later transactions.
Private entry prevents cross-package Move wrappers and restricts compositions involving live hot
potatoes. It does not isolate preceding completed swaps in a PTB. The live role and bounds
remain the economic guard. Revoking the role stops compounding immediately, and so does the
vault's admin pause. Fee collection and settled split application remain permissionless; keeper
downtime leaves auto-LP balances waiting.
Sui supplies `TxContext` for every entry; PTB callers omit it.

- Cetus: `blast_migrators::cetus::compound_auto_lp`, type arguments `<Meme, Quote, CoinA, CoinB>`,
  with the `Vault<Meme, Quote>` (mutable), migrators `PackageVersion`, vault `PackageVersion`,
  the `ACL`, `AdminCap`, Cetus `GlobalConfig`, the vault's Cetus `Pool<CoinA, CoinB>` (by value),
  sqrt-price bounds, and `Clock`.
- Bluefin: `blast_migrators::bluefin::compound_auto_lp`, type arguments `<Meme, Quote>`, with the
  `Vault<Meme, Quote>` (mutable), migrators `PackageVersion`, vault `PackageVersion`, the `ACL`, `AdminCap`, Bluefin
  `GlobalConfig`, the vault's `Pool<Meme, Quote>` (by value), sqrt-price bounds, and `Clock`.

Malformed bounds or a spot price outside them abort with `blast_migrators::errors::EInvalidAutoLpPrice`.
A foreign pool aborts with `blast_migrators::errors::EPositionPoolMismatch`.

Each vault can add liquidity at most once per hour, starting with an immediate first add.
The vault caps each add at its recorded seed, the migration liquidity, multiplied by the pool's current
swap fee rate, rounded down. At a 0.30% fee, a seed of 1,000,000 liquidity units permits 3,000
units per add. Fees left over stay in the vault. Only a successful positive addition starts
the cooldown and emits `blast_vault_events::AutoLiquidityAdded`. Empty or insufficient balances,
or a running cooldown leave the balances pending. A vault shared by the first release has no
stored seed. The first add that reaches the limit records it once from the vault's own migration
position and emits `blast_vault_events::AutoLpSeedRecorded`: the burned position's liquidity on Cetus,
the live position's on Bluefin. The live position includes anything the first release's
`compound_auto_lp` added, which would raise that vault's cap for good, so do not grant
`blast_core::blast_domain::AutoLpAdmin` until the vault and migrators upgrades are active.

- Cetus burns the migration position. When both balances are available, the vault opens a
  second full-range position in the same pool (`blast_vault_events::AutoLpPositionOpened`)
  and keeps it with no removal path. No position opens while the price is at or outside the
  full range.
- Bluefin adds to the migration position and holds back two atoms of each balance as a rounding
  margin. On both venues the scarcer balance limits the addition (see Economics).

#### Settle and apply a new fee split (anyone)

The owner proposes a split on the vault with an owner proof from the sale's product (for a launch,
`launch::prove_owner`), then `blast_vault::vault::schedule_fee_split` (product and vault guides). It
is ready after a fixed 48-hour notice. Once ready, anyone calls
`blast_migrators::cetus::settle_and_apply_fee_split` (`<Meme, Quote, CoinA, CoinB>`) or
`blast_migrators::bluefin::settle_and_apply_fee_split` (`<Meme, Quote>`) with the same arguments
as `collect_fees`, plus the `Clock` on Cetus. It checks the proposal is ready
(`blast_vault::vault::assert_fee_split_ready`), collects and splits every position's fees under the
current split, and then applies the new split (`blast_vault::vault::apply_fee_split`), so each fee
follows the split it accrued under. The call takes no split of its own: it applies only the stored
proposal.

#### Buyback and burn (Blast admin: `blast_core::blast_domain::BuybackAdmin`)

A `BuybackAdmin` calls `blast_migrators::cetus::buyback_and_burn` (`<Meme, Quote, CoinA, CoinB>`)
or `blast_migrators::bluefin::buyback_and_burn` (`<Meme, Quote>`) with the vault, the migrators
`PackageVersion`, the vault `PackageVersion`, the `AdminWitness` for `BuybackAdmin`,
`Currency<Meme>`, the venue's `GlobalConfig`, the vault's pool, `quote_in` (atomic Quote),
`min_meme_out` (atomic Meme), and `Clock`. It checks the pool is the vault's
(`blast_migrators::errors::EPositionPoolMismatch`), takes exactly `quote_in` of the vault's burn
Quote, swaps it for Meme in the vault's pool up to the widest price limit, burns the Meme bought (or
sends it to `@0x0` when the supply is fixed), keeps any Quote the pool did not take for the next
buyback, and emits `blast_vault_events::BuybackBurned`. The admin sets `min_meme_out` from an
off-chain price, because anyone can move the pool price inside a transaction.

#### Package upgrades (Blast admin: `UpgradeAdmin<BLAST_MIGRATORS>`)

The package uses Blast's generic package administration, typed by
`blast_migrators::blast_migrators::BLAST_MIGRATORS`. `blast_admin::package_admin::schedule_upgrade`
announces an exact 32-byte digest. After the notice, `blast_admin::package_admin::authorize_upgrade`
returns its upgrade ticket, and `blast_admin::package_admin::commit_upgrade` commits the
receipt while the old package keeps serving. `blast_migrators::blast_migrators::activate_upgrade` in the
new package then moves `PackageVersion<BLAST_MIGRATORS>` to the higher compiled version. From then on every call to the old package's code aborts the version check, so integrators must
call the current package address; type names keep the original address. Upgrading this package
leaves the products and the vault on their own versions; an upgrade of the vault requires a
relink of this package, activated in the same transaction. `blast_admin::package_admin::schedule_make_immutable` schedules the end of upgrades, which
`blast_admin::package_admin::make_immutable` executes only from this package's own code (a later
upgrade must add that wrapper);
`blast_admin::package_admin::schedule_upgrade_delay` changes the notice. The package defines no
pause bits: migration stops with the product's migration pause bit, and collections and buybacks with the vault's
admin pause bit.

### Economics

All amounts are atomic units. BPS are out of 10,000.

#### Migration seed and residuals

The opening sqrt price is `blast_core::migration::sqrt_price_x64`,
`floor(sqrt(coin_b / coin_a) × 2^64)` from the handed-off atomic amounts: Quote/Meme when Meme is
coin A, Meme/Quote otherwise. Display decimals never enter it. The seed fixes
the side with more atoms (Meme on a tie), unless the venue's math says that would overdraw the other
side by rounding, in which case it fixes the other side. Whatever the venue does not take is the
migration residual, settled by the sale's terms: residuals to Blast are paid to the `Treasury` at
once, or held for the partner when the sale named one; residuals to the owner wait in the vault.
Position principal plus residuals equals the hand-off.

#### Blast's LP-fee share and the split

Each collection takes Blast's share of each asset, `ceil(gross × bps / 10,000)`, with the vault's
per-asset share. A sale's vault starts with the share its product sealed into the `Migration`
(for a launch, the `LaunchConfig.protocol_lp_fees` value applied at migration), at most 3,000 BPS; Blast can change one vault's share only after a
fixed 48-hour notice. The rest of each asset is apportioned over the fee split's routes by largest
remainder, so the routes always sum to what is left. This is separate from Blast's one-time
fees a product takes at migration. The vault guide has the details,
including partner payouts.

#### Auto-LP math

Auto-LP never swaps. Both venues add the exact smaller value of the affordable liquidity and
`floor(seed_liquidity × fee_rate_ppm / 1,000,000)`. They pay only the coins required at the
current price. With `P`, `L`, `U` the current, lower, and upper sqrt prices (Q64.64) and `a`, `b`
the balances in the pool's coin order, the affordable liquidity is the smaller of
`a × (P × U / 2^64) / (U − P)` and `b × 2^64 / (P − L)`, each rounded down. Bluefin first takes 2
atoms off each balance as a rounding margin; Cetus needs none. A price at or outside the range adds
nothing, and on Cetus opens no position.

#### Buybacks

A buyback spends exactly `quote_in` of the burn Quote; Quote the pool does not take returns to the
burn Quote. Every Meme bought is burned, or sent to `@0x0` under a fixed supply.

### Time rules

- Prepare in the sale's creation PTB. The pair and tier stay fixed on retry.
- The venue adds no migration deadline: the product decides when its `migrate` may return a
  `Migration`, and its migration pause bit stops it.
- A proposed fee split waits a fixed 48 hours; once ready it stays ready until someone settles and
  applies it, or the owner cancels it. Until then collections use the current split.
- Collections have no deadline or cooldown.

### Reading state

- Which venue a sale uses: the sale's stored venue, the type name of
  `blast_migrators::cetus::Venue` or `blast_migrators::bluefin::Venue`.
- A Cetus coin's tier: the `u32` tick spacing in the `VenueConfig` dynamic field keyed by
  `blast_migrators::cetus::PoolTierKey` (typed by the Meme); its `PoolCreationCap` is the dynamic
  object field keyed by `blast_migrators::cetus::CreationCapKey`, whose ID matches
  `CetusPoolReserved`.
- A Bluefin coin's tier: the `blast_migrators::bluefin::PoolTier` (`tick_spacing`, `fee_rate`)
  in the `VenueConfig` dynamic field keyed by `blast_migrators::bluefin::PoolTierKey`.
- A vault's pool: `blast_vault::vault::pool_id`, or the `pool_id` in its `VaultCreated` event. The
  vault's type arguments name the Meme and Quote; the `VaultCreated` event's third type argument
  names the venue.
- The positions: dynamic object fields of the vault keyed by `blast_vault::vault::PositionKey` (the
  Cetus `CetusLPBurnProof` or the Bluefin `Position`) and, on Cetus, `blast_vault::vault::AutoLpPositionKey`
  (the auto-LP `Position`), each typed by the venue witness.
- Pending LP fees: dev-inspect `collect_fees` against the live vault and pool.

### Events

| Event | Emitted by | What to derive |
| --- | --- | --- |
| `blast_migrators::events::CetusPoolReserved` | `blast_migrators::cetus::prepare` | type arguments `<Meme, Quote>`, `pool_creation_cap_id`, `tick_spacing`: the Cetus pair is reserved |
| `blast_migrators::events::BluefinPoolTierRecorded` | `blast_migrators::bluefin::prepare` | type arguments `<Meme, Quote>`, `tick_spacing`, `fee_rate`: the Bluefin tier |
| the product's migration events | the product's `migrate`, earlier in the same PTB | recipients paid, Blast's one-time fees, pool amounts (product guides) |
| `blast_vault_events::VaultCreated` | `migrate` | `vault_id`, `pool_id`, `position_id`, `liquidity`, the sealed `terms`, residual amounts; type arguments `<Meme, Quote, Venue>` |
| `blast_vault_events::FeesCollected` | `collect_fees`, `settle_and_apply_fee_split` | gross amounts, Blast's cut, each route's amounts in route order |
| `blast_vault_events::EmissionCollected` | `collect_reward` | type arguments `<Meme, Quote, Reward>`; the amount and each route's part in route order |
| `blast_vault_events::AutoLpSeedRecorded` | `compound_auto_lp`, `compound_auto_lp_restricted` | once per vault shared by the first release: `vault_id` and the `seed_liquidity` that caps its adds. Other vaults use `VaultCreated.liquidity` |
| `blast_vault_events::AutoLpPositionOpened`, `blast_vault_events::AutoLiquidityAdded` | `compound_auto_lp` | Cetus's auto-LP position; liquidity added and what still waits |
| `blast_vault_events::BuybackBurned` | `buyback_and_burn` | `quote_spent`, `meme_burned`, burn Quote still waiting |
| `blast_core::blast_core_events::ProtocolFeesPaid` | migration and collections on a vault without a partner | Blast's residuals and LP-fee cut paid to the treasury |
| `delayed::DelayedApplied` | `settle_and_apply_fee_split` | keyed by `blast_vault::vault::FeeSplitKey` with the vault ID as `parent`: the previous and new split |

The migrators, vault, and core events are plain Sui events (not wrapped in an envelope), typed by
the pair's `Meme` and `Quote`. Cetus and Bluefin emit their own pool, position, and swap events in
the same transactions.

### Aborts

| Flow | Abort | Fix |
| --- | --- | --- |
| any | code 9 in `blast_admin::package_version` | call the current package ID of the migrators, product, or vault package |
| Cetus prepare | Cetus aborts in its own modules; 7 `blast_migrators::errors::ECoinDenied` | choose a tick spacing Cetus registers, for a pair it accepts and coins it allows |
| Cetus readiness | 6 `blast_migrators::errors::EVenueNotPrepared`, 7 `blast_migrators::errors::ECoinDenied` | recover on a venue that can take the coin; Bluefin needs no reservation |
| Bluefin prepare | 3 `blast_migrators::errors::EInvalidTier`, then 4 `blast_migrators::errors::ESymbolTooLong` | tick spacing 1..=400, fee rate 1..=20,000; a Meme symbol of at most 32 bytes |
| Cetus migrate, collect, buyback | 0 `blast_migrators::errors::EInvalidCoinOrder` (migrate), 2 `blast_migrators::errors::EWrongCoinPair` | pass the pool's coin order; `CoinA` and `CoinB` must be the sale's Meme and Quote |
| migrate | `sui::dynamic_field` code 1 reading the tier; 8 `blast_core::errors::EWrongVenue` in `blast_core::migration` | call the migrate of the venue the sale stores, with that sale's `Migration` |
| migrate | the product's own lifecycle or pause abort in its `migrate` (product guides) | wait until the sale is ready to migrate and its migration is unpaused |
| migrate | 1 `blast_vault::errors::EUnadmittedVenue`, 33 `blast_vault::errors::EUnadmittedPackageWitness`, 4 `blast_vault::errors::EZeroLiquidity` (vault) | the venue and the product's package witness must be listed in `VaultRegistry`; the seed must give positive liquidity |
| migrate | Cetus aborts when the pair's pool already exists or the tick spacing is no longer registered; Bluefin aborts on a wrong creation fee | the sale stays ready to migrate; pass the exact Bluefin fee |
| collect fees or rewards, settle, buyback | 1 `blast_migrators::errors::EPositionPoolMismatch` in the venue's module | pass the vault's own pool |
| settle and apply | 14 `ENoPending` or 13 `ENotReady` from Blast admin's `delayed` module | wait until the scheduled split is ready |
| buyback | 7 `blast_vault::errors::EBuybackQuoteOutOfRange`, 8 `blast_vault::errors::EBuybackBelowMinimum`; Blast admin `EPaused` when the vault's admin bit is set | spend a positive amount up to the burn Quote; re-quote `min_meme_out` |

### Pitfalls

- Consuming a ticket without starting a sale. The holder of the still-sealed cap can
  call `prepare` again with the same pair and tier. Cetus requires a fresh venue admission.
  Neither venue emits a second tier or reservation event. A missing pair marker or a different
  Quote aborts with `EWrongCoinPair`. A changed tier aborts with `EInvalidTier`.
- Passing the sealed `TreasuryCap` by value to `prepare`. Cetus takes it by mutable reference and
  Bluefin by immutable reference; the product's `new` takes it by value afterwards.
- Preparing on Cetus without the product's admission of the venue, or with another product's
  admission: the borrow aborts in `blast_core::sealed_treasury_cap`.
- Choosing a Cetus tick spacing Cetus does not register, a Bluefin tier outside its bounds, or a
  Meme symbol longer than 32 bytes on Bluefin: creation aborts, and the tier can never change after
  creation.
- Passing Cetus coin types in Meme/Quote order instead of the pool's order.
- Calling the product's `migrate` without the venue's `migrate` in the same PTB. Its `Migration`
  cannot be dropped, so the transaction aborts; pass it to the stored venue's `migrate`.
- Forgetting the Bluefin pool-creation fee coin, or passing a different amount.
- Expecting the burned Cetus position to grow: auto-LP goes to the second position.
- Expecting `collect_fees` to collect a venue's reward tokens. Call `collect_reward` for each one.
- Expecting a ready fee split to apply by itself. Someone must call `settle_and_apply_fee_split`.
- Calling an old package ID after an upgrade.

### Q&A

**Which venue does a sale migrate to?** The one whose `prepare` produced the ticket the sale
redeemed; the sale stores that venue's witness type. Only that venue's `migrate` can redeem its
`Migration`.

**What is the PTB to start a launch on Cetus?** `launch_config::venue_admission` for
`blast_migrators::cetus::Venue` (returns the `VenueAdmission`), `blast_migrators::cetus::prepare`
with the sealed `TreasuryCap` by mutable reference and that admission (returns the `VenueTicket`),
`launch::new` with the ticket and the sealed `TreasuryCap` by value, the launch setters,
`launch::finalize`, and `launch::share`, in that order.

**What is the PTB to migrate?** Two calls: the product's `migrate` (for a launch, `launch::migrate`),
then the venue's `migrate` with the returned `Migration` as its first argument. They succeed or abort
together.

**Can anyone withdraw the migrated liquidity?** No. The vault holds the position under the venue's
key with no removal path, and the Cetus migration position is also burned through Cetus LP Burn.

**Who can migrate a sale?** Anyone, once the product's `migrate` accepts it. The PTB that completes
the sale can migrate in the same transaction.

**Why do Cetus calls take `CoinA` and `CoinB`?** Cetus orders a pool's coins by type name, so the
pool's types may be `Pool<Quote, Meme>`. The venue proves the pair matches the sale and retypes
balances between the two orders.

**Who receives the migration residuals?** Whoever the sale's terms name: Blast, paid to the
`Treasury` or held for the partner payout, or the owner, held in the vault.

**How often should LP fees be collected?** As often as useful; collection is permissionless and
cheap to retry. An `AutoLpAdmin` keeper separately calls `compound_auto_lp` under trusted price
bounds. Collection frequency alone does not protect compounding from manipulated prices.

**How does the creator change the LP-fee split?** With an owner proof from the product (for a
launch, the curve-fee cap and `launch::prove_owner`), call `blast_vault::vault::schedule_fee_split`
in one PTB. After 48 hours anyone applies it with the venue's `settle_and_apply_fee_split`, which
first settles fees under the old split.

**Does pausing a product stop collections?** No. A product's migration pause stops new migrations
only. The vault admin pause stops fee collection, split settlement and buybacks.

**Why might a Cetus migration fail?** Cetus no longer registers the tick spacing, Cetus's
pool-manager role created the pair's pool first, the vault registry does not admit the venue or the
product's witness, or the product's migration is paused. The sale stays ready to migrate in every
case.
