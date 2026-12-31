// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// Package error macros preserve the venue's abort location.
#[allow(lint(abort_without_constant))]
/// Cetus coin preparation, pool-creation reservation, migration into `blast_vault` custody, and
/// collection, for launches and presales alike.
///
/// Anyone holding Meme can create a Cetus pool, and Cetus allows one pool per pair and tick
/// spacing, so a buyer could pre-create the migration pool at a price of their choosing.
/// Preparing the coin therefore mints the Meme type's single Cetus `PoolCreationCap` from its
/// treasury capability, borrowed from the product's seal with that product's admission of this
/// venue, before any Meme can leave the sale's custody, registers the pair at the creator's tick
/// spacing, and returns a `VenueTicket` for that pair the sale redeems; afterwards
/// only that capability or Cetus's pool-manager role can create the pair's pool there. Trusting
/// that role is a venue-operator assumption: a pool it creates first makes the pair's migration
/// abort, and only a migrators upgrade could recover the sale.
/// The capability stays in `VenueConfig` under a key only this module constructs, with no
/// extraction or unregistration path.
///
/// Migration redeems the `Migration` the sale's own `migrate` returned earlier in the transaction
/// and burns the full-range position through Cetus LP Burn, so Cetus itself records the sale's
/// liquidity as permanently locked; the `blast_vault` vault keeps the `CetusLPBurnProof`, which can
/// only collect fees. A burned position cannot receive liquidity, so auto-LP adds to a second
/// full-range position the vault opens on first use and keeps with no removal path.
///
/// Cetus orders a pool's coin types by type name. Each route after `prepare` takes the pool's coin
/// types as `CoinA` and `CoinB` beside the sale's `Meme` and `Quote`, proves they are the same
/// pair, and retypes balances between the two orders through a checked dynamic-field round trip
/// (ADR 0100).
module blast_migrators::cetus;

// === Public Types ===

/// The Cetus venue's sealed witness: it issues tickets, redeems migrations, and keys the position
/// in the vault, so each product's venue list and the vault registry admit this one type.
public struct Venue() has drop;

/// Sealed `VenueConfig` object-field name for the Meme type's Cetus `PoolCreationCap`.
///
/// The capability is a dynamic object field, so it keeps the ID that Cetus's permission registry
/// and every `CetusPoolReserved` event record, and stays readable by that ID.
public struct CreationCapKey<phantom Meme>() has copy, drop, store;

/// Sealed `VenueConfig` field name for the Meme type's Cetus tick spacing.
public struct PoolTierKey<phantom Meme>() has copy, drop, store;

/// The exact pair whose sealed-cap holder may request another ticket at the original tier.
public struct PreparedPairKey<phantom Meme, phantom Quote>() has copy, drop, store;

/// Transient dynamic-field name `cast` uses to retype a coin or balance.
public struct CastKey() has copy, drop, store;

// === Public Functions ===

/// Prepares `Meme` for a Cetus sale in `Quote` at the creator's `tick_spacing`, reserving Cetus
/// pool creation for the pair, and returns the ticket the product's `new` redeems.
///
/// The Meme type's single `PoolCreationCap` is minted from the coin's sealed `TreasuryCap`, which
/// this venue borrows with `admission`, the product's admission of this venue, before any Meme
/// can leave the sale's custody; the pair is registered at `tick_spacing`, and the spacing is
/// recorded. Aborts, leaving Cetus unchanged, when Cetus denies either coin, does not register the
/// spacing or refuses the pair at it, so the creator can choose another tier or venue instead.
/// Cetus offers no read of whether the pair's pool already exists that does not abort when it is
/// absent, so a pool its pool-manager role created first shows only at `migrate`.
/// If a ticket was consumed without starting the sale, the sealed-cap holder may retry
/// the original pair and tier. A retry creates no new reservation or tier event.
public fun prepare<Meme, Quote>(
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    venue_config: &mut VenueConfig,
    cetus_config: &GlobalConfig,
    pools: &mut Pools,
    sealed_treasury_cap: &mut SealedTreasuryCap<Meme>,
    admission: VenueAdmission,
    tick_spacing: u32,
    ctx: &mut TxContext,
): VenueTicket<Meme, Quote> {
    migrators_version.assert_current(constants::version!());

    // Aborts unless Cetus registers the spacing.
    let _ = config::get_fee_rate(tick_spacing, cetus_config);

    assert_coins_allowed(
        factory::is_allowed_coin_v2<Meme>(pools),
        factory::is_allowed_coin_v2<Quote>(pools),
    );

    let treasury_cap = sealed_treasury_cap.treasury_cap_mut(admission, Venue());
    let pair = PreparedPairKey<Meme, Quote>();

    if (venue_config.has_value(PoolTierKey<Meme>())) {
        assert!(venue_config.has_value(pair), blast_migrators::errors::wrong_coin_pair!());

        let spacing: u32 = *venue_config.value(PoolTierKey<Meme>());
        assert!(spacing == tick_spacing, blast_migrators::errors::invalid_tier!());
    } else {
        let pool_creation_cap = factory::mint_pool_creation_cap(
            cetus_config,
            pools,
            treasury_cap,
            ctx,
        );

        factory::register_permission_pair<Meme, Quote>(
            cetus_config,
            pools,
            tick_spacing,
            &pool_creation_cap,
            ctx,
        );

        let pool_creation_cap_id = object::id(&pool_creation_cap);
        venue_config.add_object(CreationCapKey<Meme>(), pool_creation_cap);
        venue_config.add_value(PoolTierKey<Meme>(), tick_spacing);
        venue_config.add_value(pair, true);

        events::cetus_pool_reserved<Meme, Quote>(pool_creation_cap_id, tick_spacing);
    };

    migration::issue_ticket(Venue())
}

/// States that Cetus can migrate a sale of `Meme` in `Quote` now, for a product that would send an
/// existing sale here. `CoinA` and `CoinB` name the pair in Cetus's canonical coin order.
///
/// Aborts unless this venue prepared the coin, holds the pool reservation of exactly this pair,
/// Cetus still registers the recorded spacing, and Cetus allows both coins. Only `prepare` makes
/// the reservation, before the sale starts, so an unprepared coin can never become ready.
public fun readiness<Meme, Quote, CoinA, CoinB>(
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    venue_config: &VenueConfig,
    cetus_config: &GlobalConfig,
    pools: &mut Pools,
): VenueReadiness<Meme, Quote> {
    migrators_version.assert_current(constants::version!());

    is_meme_coin_a<Meme, Quote, CoinA, CoinB>();
    assert!(
        factory::is_right_order<CoinA, CoinB>(),
        blast_migrators::errors::invalid_coin_order!(),
    );

    let tick_spacing = venue_config.prepared_tick_spacing<Meme>();
    // Aborts unless Cetus still registers the spacing.
    let _ = config::get_fee_rate(tick_spacing, cetus_config);

    // The reservation names its pair on Cetus, so it also covers coins prepared before this package
    // recorded the pair itself.
    assert!(
        factory::is_permission_pair<CoinA, CoinB>(pools, tick_spacing)
            && factory::permission_pair_cap<CoinA, CoinB>(pools, tick_spacing)
                == object::id(venue_config.pool_creation_cap<Meme>()),
        blast_migrators::errors::venue_not_prepared!(),
    );

    assert_coins_allowed(
        factory::is_allowed_coin_v2<Meme>(pools),
        factory::is_allowed_coin_v2<Quote>(pools),
    );

    migration::venue_ready(Venue())
}

/// Migrates a sale into a Cetus pool and a `blast_vault` vault: `migration` is the hand-off the
/// launch's or presale's own `migrate` returned earlier in the transaction. `CoinA` and `CoinB`
/// name the sale's Meme and Quote in Cetus's canonical coin order.
///
/// Redeems the hand-off, creates the pair's pool with the reserved capability at the recorded
/// tick spacing, priced from the handed-off balances, seeds full-range liquidity with exactly
/// those balances on the side `is_coin_a_seed_side` chooses, burns the position, and creates the
/// vault from the sale's terms with the burn proof and Cetus's residual. Any Cetus refusal,
/// including a tier Cetus no longer registers, aborts the whole transaction, the product's
/// `migrate` with it, so the sale stays ready to migrate.
public fun migrate<Meme, Quote, CoinA, CoinB>(
    migration: Migration<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    venue_config: &VenueConfig,
    cetus_config: &GlobalConfig,
    pools: &mut Pools,
    burn_manager: &mut BurnManager,
    registry: &mut VaultRegistry,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());

    assert!(
        factory::is_right_order<CoinA, CoinB>(),
        blast_migrators::errors::invalid_coin_order!(),
    );

    let meme_is_a = is_meme_coin_a<Meme, Quote, CoinA, CoinB>();
    let (meme, quote, terms) = migration.redeem(Venue());

    let tick_spacing = venue_config.prepared_tick_spacing<Meme>();
    let (tick_lower, tick_upper) = pool_creator::full_range_tick_range(tick_spacing);

    let meme_amount = meme.value();
    let quote_amount = quote.value();
    let sqrt_price = migration::sqrt_price_x64(meme_amount, quote_amount, meme_is_a);
    let fix_a = is_coin_a_seed_side(
        tick_lower,
        tick_upper,
        sqrt_price,
        meme_amount,
        quote_amount,
        meme_is_a,
    );
    let (coin_a, coin_b) = reorder(meme.into_coin(ctx), quote.into_coin(ctx), meme_is_a, ctx);

    let (position, residual_a, residual_b) =
        pool_creator::create_pool_v3_with_creation_cap<CoinA, CoinB>(
            cetus_config,
            pools,
            venue_config.pool_creation_cap<Meme>(),
            tick_spacing,
            sqrt_price,
            b"".to_string(),
            tick_lower,
            tick_upper,
            coin_a,
            coin_b,
            fix_a,
            clock,
            ctx,
        );
    let (residual_meme, residual_quote): (Coin<Meme>, Coin<Quote>) = reorder(
        residual_a,
        residual_b,
        meme_is_a,
        ctx,
    );

    let pool_id = position.pool_id();
    let liquidity = position.liquidity();
    let burn_proof = lp_burn::burn_lp_v2(burn_manager, position, ctx);

    vault::new<Meme, Quote, _>(registry, &Venue(), vault_version, terms, pool_id, ctx)
        .share_with_position(
            &Venue(),
            treasury,
            burn_proof,
            liquidity,
            residual_meme.into_balance(),
            residual_quote.into_balance(),
            ctx,
        );
}

/// Collects the vault position's fees from its pool, splits them, and burns the burn share's Meme;
/// the auto-LP share waits in the vault for `compound_auto_lp`. Anyone may call it. `CoinA` and
/// `CoinB` are the pool's coin order.
public fun collect_fees<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    currency: &mut Currency<Meme>,
    cetus_config: &GlobalConfig,
    burn_manager: &BurnManager,
    pool: &mut Pool<CoinA, CoinB>,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());
    let meme_is_a = is_meme_coin_a<Meme, Quote, CoinA, CoinB>();

    self.settle_fees(
        vault_version,
        treasury,
        currency,
        cetus_config,
        burn_manager,
        pool,
        meme_is_a,
        ctx,
    );
}

/// Collects the burned migration position's emission in `Reward` and, once it exists, the auto-LP
/// position's, and divides both by the vault's fee split, with no Blast share. Anyone may call it,
/// once per reward token; Cetus refuses a token the pool does not emit. An emission follows the
/// split applied when it is collected. `CoinA` and `CoinB` are the pool's coin order.
public fun collect_reward<Meme, Quote, CoinA, CoinB, Reward>(
    self: &mut Vault<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    currency: &mut Currency<Meme>,
    cetus_config: &GlobalConfig,
    burn_manager: &BurnManager,
    reward_vault: &mut RewarderGlobalVault,
    pool: &mut Pool<CoinA, CoinB>,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());
    is_meme_coin_a<Meme, Quote, CoinA, CoinB>();
    assert!(self.pool_id() == object::id(pool), blast_migrators::errors::position_pool_mismatch!());

    let mut reward = lp_burn::collect_reward<_, _, Reward>(
        burn_manager,
        cetus_config,
        pool,
        self.position_mut<_, _, _, CetusLPBurnProof>(&Venue(), vault_version),
        reward_vault,
        clock,
        ctx,
    ).into_balance();

    if (self.has_auto_lp_position(&Venue())) {
        let position = self.auto_lp_position<_, _, _, Position>(&Venue());
        reward.join(pool::collect_reward(cetus_config, pool, position, reward_vault, true, clock));
    };

    self.split_emission(&Venue(), vault_version, currency, reward, ctx);
}

/// Anyone may settle accrued fees under the current split, then apply the stored ready proposal. `CoinA`
/// and `CoinB` are the pool's coin order.
/// Emissions are not settled: call `collect_reward` for every reward token first, in the same
/// transaction or before the split is ready, or they follow the new split.
public fun settle_and_apply_fee_split<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    currency: &mut Currency<Meme>,
    cetus_config: &GlobalConfig,
    burn_manager: &BurnManager,
    pool: &mut Pool<CoinA, CoinB>,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());
    let meme_is_a = is_meme_coin_a<Meme, Quote, CoinA, CoinB>();
    self.assert_fee_split_ready(clock);

    self.settle_fees(
        vault_version,
        treasury,
        currency,
        cetus_config,
        burn_manager,
        pool,
        meme_is_a,
        ctx,
    );

    self.apply_fee_split(&Venue(), vault_version, clock);
}

/// Swaps `quote_in` of the vault's burn Quote for Meme in its pool and burns it, under a buyback
/// admin. Aborts unless `quote_in` is positive and at most the burn Quote held, and unless the swap
/// returns at least `min_meme_out`; the admin sets it from an off-chain price, since anyone can move
/// the pool's price within a transaction. Quote the pool does not take stays for the next buyback.
/// `CoinA` and `CoinB` are the pool's coin order.
public fun buyback_and_burn<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    admin_witness: &AdminWitness<BuybackAdmin>,
    currency: &mut Currency<Meme>,
    cetus_config: &GlobalConfig,
    pool: &mut Pool<CoinA, CoinB>,
    quote_in: u64,
    min_meme_out: u64,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());
    let meme_is_a = is_meme_coin_a<Meme, Quote, CoinA, CoinB>();
    assert!(self.pool_id() == object::id(pool), blast_migrators::errors::position_pool_mismatch!());

    let (quote, receipt) = self.take_buyback_quote(&Venue(), admin_witness, vault_version, quote_in);
    let (meme, quote) = pool.swap_quote_for_meme(cetus_config, quote, meme_is_a, clock, ctx);

    self.burn_buyback(&Venue(), vault_version, receipt, currency, meme, quote, min_meme_out, ctx);
}

// === Private Functions ===

/// Reinvests waiting auto-LP fees under a live `AutoLpAdmin` capability. The admin derives
/// inclusive Q64.64 sqrt-price bounds from a trusted off-chain quote, in the pool's coin order.
/// Invalid bounds or a price outside them abort before taking any vault balances. Collection
/// stays permissionless and independent, so a refused add never blocks fee collection.
///
/// Taking the pool by value and re-sharing it prevents later PTB reuse.
/// Private entry restricts Move callers and runtime-sensitive PTB compositions; it does not
/// isolate swaps earlier in the transaction. Authorization and price bounds are required together.
entry fun compound_auto_lp<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    acl: &ACL,
    admin_cap: &AdminCap,
    cetus_config: &GlobalConfig,
    pool: Pool<CoinA, CoinB>,
    min_sqrt_price: u128,
    max_sqrt_price: u128,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());
    acl.sign_in<AutoLpAdmin>(admin_cap);

    self.compound_within_bounds(
        vault_version,
        cetus_config,
        pool,
        min_sqrt_price,
        max_sqrt_price,
        clock,
        ctx,
    );
}

/// `compound_auto_lp` for a keeper that holds the soulbound `RestrictedAdminCap`.
entry fun compound_auto_lp_restricted<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    migrators_version: &PackageVersion<BLAST_MIGRATORS>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    acl: &ACL,
    admin_cap: &RestrictedAdminCap,
    cetus_config: &GlobalConfig,
    pool: Pool<CoinA, CoinB>,
    min_sqrt_price: u128,
    max_sqrt_price: u128,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    migrators_version.assert_current(constants::version!());
    acl.sign_in_restricted<AutoLpAdmin>(admin_cap);

    self.compound_within_bounds(
        vault_version,
        cetus_config,
        pool,
        min_sqrt_price,
        max_sqrt_price,
        clock,
        ctx,
    );
}

/// Checks the keeper's bounds and the vault's pool, compounds, and re-shares the pool. Both entries
/// check the version and the live role first.
fun compound_within_bounds<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    cetus_config: &GlobalConfig,
    mut pool: Pool<CoinA, CoinB>,
    min_sqrt_price: u128,
    max_sqrt_price: u128,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    assert!(
        min_sqrt_price > 0 && min_sqrt_price <= max_sqrt_price,
        blast_migrators::errors::invalid_auto_lp_price!(),
    );
    let meme_is_a = is_meme_coin_a<Meme, Quote, CoinA, CoinB>();
    assert!(self.pool_id() == object::id(&pool), blast_migrators::errors::position_pool_mismatch!());

    let sqrt_price = pool.current_sqrt_price();
    assert!(
        min_sqrt_price <= sqrt_price && sqrt_price <= max_sqrt_price,
        blast_migrators::errors::invalid_auto_lp_price!(),
    );

    self.compound(vault_version, cetus_config, &mut pool, meme_is_a, clock, ctx);
    transfer::public_share_object(pool);
}

/// The spacing `prepare` recorded for the coin; aborts when this venue never prepared it.
fun prepared_tick_spacing<Meme>(venue_config: &VenueConfig): u32 {
    assert!(
        venue_config.has_value(PoolTierKey<Meme>()),
        blast_migrators::errors::venue_not_prepared!(),
    );

    *venue_config.value(PoolTierKey<Meme>())
}

/// Aborts when Cetus denies either coin, which would make it refuse the pair's pool.
fun assert_coins_allowed(is_meme_allowed: bool, is_quote_allowed: bool) {
    assert!(is_meme_allowed && is_quote_allowed, blast_migrators::errors::coin_denied!());
}

/// Borrows the Meme type's reserved Cetus `PoolCreationCap` from the venue config.
fun pool_creation_cap<Meme>(venue_config: &VenueConfig): &PoolCreationCap {
    venue_config.object(CreationCapKey<Meme>())
}

/// Whether coin A is the side the migration seed fixes, preferring the side with more atoms, Meme
/// on a tie: a full-range position needs slightly more of the other side than the seed ratio, so
/// that partner balance covers it. When both sides are nearly equal, rounding can still overdraw by
/// one atom, so Cetus's own math decides and the other side is fixed instead. Any tick inside the
/// full range selects Cetus's in-range branch; pool creation aborts anyway if the seed price lies
/// outside it.
fun is_coin_a_seed_side(
    tick_lower: u32,
    tick_upper: u32,
    sqrt_price: u128,
    meme_amount: u64,
    quote_amount: u64,
    meme_is_a: bool,
): bool {
    let (amount_a, amount_b) = if (meme_is_a) (meme_amount, quote_amount)
    else (quote_amount, meme_amount);
    let prefer_a = (meme_amount >= quote_amount) == meme_is_a;
    let (_, needed_a, needed_b) = clmm_math::get_liquidity_by_amount(
        i32::from_u32(tick_lower),
        i32::from_u32(tick_upper),
        i32::zero(),
        sqrt_price,
        if (prefer_a) amount_a else amount_b,
        prefer_a,
    );

    seed_fixed_side(prefer_a, amount_a, amount_b, needed_a, needed_b)
}

/// Keeps the preferred seed side if the venue's rounded requirements fit both balances, and fixes
/// the other side otherwise.
fun seed_fixed_side(
    preferred: bool,
    available_a: u64,
    available_b: u64,
    needed_a: u64,
    needed_b: u64,
): bool {
    if (needed_a <= available_a && needed_b <= available_b) preferred else !preferred
}

/// Collects the position's fees and splits them through the vault; the auto-LP share waits for
/// `compound_auto_lp`.
fun settle_fees<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    treasury: &Treasury,
    currency: &mut Currency<Meme>,
    cetus_config: &GlobalConfig,
    burn_manager: &BurnManager,
    pool: &mut Pool<CoinA, CoinB>,
    meme_is_a: bool,
    ctx: &mut TxContext,
) {
    let (meme_fee, quote_fee) = self.collect_position_fees(
        vault_version,
        cetus_config,
        burn_manager,
        pool,
        meme_is_a,
        ctx,
    );
    self.split_fees(&Venue(), vault_version, treasury, currency, meme_fee, quote_fee, ctx);
}

/// Collects the burned migration position's fees and, once it exists, the auto-LP position's fees
/// from `pool`, which must be the vault's own pool, and returns them as Meme and Quote.
fun collect_position_fees<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    cetus_config: &GlobalConfig,
    burn_manager: &BurnManager,
    pool: &mut Pool<CoinA, CoinB>,
    meme_is_a: bool,
    ctx: &mut TxContext,
): (Balance<Meme>, Balance<Quote>) {
    assert!(self.pool_id() == object::id(pool), blast_migrators::errors::position_pool_mismatch!());

    let (fee_a, fee_b) = lp_burn::collect_fee(
        burn_manager,
        cetus_config,
        pool,
        self.position_mut<_, _, _, CetusLPBurnProof>(&Venue(), vault_version),
        ctx,
    );
    let mut fee_a = fee_a.into_balance();
    let mut fee_b = fee_b.into_balance();

    if (self.has_auto_lp_position(&Venue())) {
        let position = self.auto_lp_position<_, _, _, Position>(&Venue());
        let (auto_lp_a, auto_lp_b) = pool::collect_fee(cetus_config, pool, position, true);
        fee_a.join(auto_lp_a);
        fee_b.join(auto_lp_b);
    };

    reorder(fee_a, fee_b, meme_is_a, ctx)
}

/// Adds the waiting auto-LP balances to the auto-LP position in `pool`, already matched to the
/// vault.
fun compound<Meme, Quote, CoinA, CoinB>(
    self: &mut Vault<Meme, Quote>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    cetus_config: &GlobalConfig,
    pool: &mut Pool<CoinA, CoinB>,
    meme_is_a: bool,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    let (meme, quote, receipt) = self.take_auto_lp(&Venue(), vault_version);
    let (a, b) = reorder(meme, quote, meme_is_a, ctx);
    let (a, b) = self.add_liquidity(
        vault_version,
        cetus_config,
        pool,
        &receipt,
        a,
        b,
        clock,
        ctx,
    );

    let (meme, quote) = reorder(a, b, meme_is_a, ctx);
    self.keep_auto_lp(&Venue(), vault_version, receipt, meme, quote);
}

/// Adds the permitted liquidity and returns both remainders.
/// The burned migration position cannot receive liquidity, so the first add
/// opens a full-range auto-LP position the vault keeps with no removal path. Nothing is opened or
/// added while either side would give zero liquidity or the price is at or outside the full range.
fun add_liquidity<A, B, Meme, Quote>(
    self: &mut Vault<Meme, Quote>,
    vault_version: &PackageVersion<BLAST_VAULT_PACKAGE>,
    cetus_config: &GlobalConfig,
    pool: &mut Pool<A, B>,
    receipt: &AutoLpReceipt,
    mut a: Balance<A>,
    mut b: Balance<B>,
    clock: &Clock,
    ctx: &mut TxContext,
): (Balance<A>, Balance<B>) {
    let (tick_lower, tick_upper) = pool_creator::full_range_tick_range(pool.tick_spacing());
    let requested = auto_lp_liquidity(
        tick_math::get_sqrt_price_at_tick(i32::from_u32(tick_lower)),
        pool.current_sqrt_price(),
        tick_math::get_sqrt_price_at_tick(i32::from_u32(tick_upper)),
        a.value(),
        b.value(),
    );
    if (requested == 0) return (a, b);

    if (!self.has_auto_lp_position(&Venue())) {
        let position = pool::open_position(cetus_config, pool, tick_lower, tick_upper, ctx);
        self.attach_auto_lp_position(&Venue(), vault_version, position);
    };

    // A first-release vault has no stored seed. Read it from the vault's own burn proof.
    if (!self.has_auto_lp_limits()) {
        let proof = self.position_mut<_, _, _, CetusLPBurnProof>(&Venue(), vault_version);
        let seed_liquidity = burned_liquidity(bcs::to_bytes(proof));
        self.record_auto_lp_seed(&Venue(), vault_version, seed_liquidity);
    };

    let liquidity = self.reserve_auto_lp_liquidity(
        &Venue(),
        vault_version,
        receipt,
        pool.fee_rate(),
        requested,
        clock,
    );
    if (liquidity == 0) return (a, b);

    let position = self.auto_lp_position_mut<_, _, _, Position>(&Venue(), vault_version);
    let debt = pool::add_liquidity(cetus_config, pool, position, liquidity, clock);
    let (paid_a, paid_b) = debt.add_liquidity_pay_amount();
    pool::repay_add_liquidity(cetus_config, pool, a.split(paid_a), b.split(paid_b), debt);

    (a, b)
}

/// Reads the burned position's liquidity from a serialized `CetusLPBurnProof`. LP Burn exposes no
/// getter for it. Sui upgrades cannot change either struct's published layout.
fun burned_liquidity(proof: vector<u8>): u128 {
    let mut bytes = bcs::new(proof);
    // The proof's `id`, `name`, `description` and `image_url`.
    bytes.peel_address();
    3u8.do!(|_| { bytes.peel_vec_u8(); });
    // The position's `id`, `pool` and `index`.
    bytes.peel_address();
    bytes.peel_address();
    bytes.peel_u64();
    // Its `coin_type_a`, `coin_type_b`, `name`, `description` and `url`.
    5u8.do!(|_| { bytes.peel_vec_u8(); });
    // Its `tick_lower_index` and `tick_upper_index`.
    bytes.peel_u32();
    bytes.peel_u32();

    bytes.peel_u128()
}

/// The smaller of the liquidity each balance funds between Q64.64 sqrt prices:
/// `a * P * U / (U - P)` and `b / (P - L)`, both rounded down as Cetus rounds them, so what Cetus
/// takes fits. Computed here because Cetus's own quote also returns the other coin's need as a
/// `u64`, which aborts near a range edge. Zero means nothing can be added now: a price at or outside
/// the range, or a balance too small for positive liquidity.
fun auto_lp_liquidity(
    sqrt_lower: u128,
    sqrt_price: u128,
    sqrt_upper: u128,
    amount_a: u64,
    amount_b: u64,
): u128 {
    if (sqrt_price <= sqrt_lower || sqrt_price >= sqrt_upper) return 0;

    let (lower, price, upper) = (sqrt_lower as u256, sqrt_price as u256, sqrt_upper as u256);
    let liquidity_a =
        (amount_a as u256) * ((price * upper) >> constants::q64_shift!()) / (upper - price);
    let liquidity_b = ((amount_b as u256) << constants::q64_shift!()) / (price - lower);

    liquidity_a.min(liquidity_b).min(std::u128::max_value!() as u256) as u128
}

/// Swaps all of `quote` for Meme through `pool` in the pool's coin order, returning the Meme bought
/// and the Quote the pool did not take.
fun swap_quote_for_meme<Meme, Quote, CoinA, CoinB>(
    pool: &mut Pool<CoinA, CoinB>,
    cetus_config: &GlobalConfig,
    quote: Balance<Quote>,
    meme_is_a: bool,
    clock: &Clock,
    ctx: &mut TxContext,
): (Balance<Meme>, Balance<Quote>) {
    let (a, b) = reorder(balance::zero<Meme>(), quote, meme_is_a, ctx);
    let (a, b) = pool.swap(cetus_config, a, b, !meme_is_a, clock);

    reorder(a, b, meme_is_a, ctx)
}

/// Swaps all of the input side (`a` when `a2b`) through `pool` up to the widest price limit, pays
/// what Cetus asks, and returns both sides: the unspent input and the output.
fun swap<A, B>(
    pool: &mut Pool<A, B>,
    cetus_config: &GlobalConfig,
    mut a: Balance<A>,
    mut b: Balance<B>,
    a2b: bool,
    clock: &Clock,
): (Balance<A>, Balance<B>) {
    let (amount_in, sqrt_price_limit) = if (a2b) (a.value(), constants::min_swap_sqrt_price!())
    else (b.value(), constants::max_swap_sqrt_price!());

    let (out_a, out_b, receipt) = pool::flash_swap(
        cetus_config,
        pool,
        a2b,
        true,
        amount_in,
        sqrt_price_limit,
        clock,
    );
    let paid = receipt.swap_pay_amount();
    let (pay_a, pay_b) = if (a2b) (a.split(paid), balance::zero())
    else (balance::zero(), b.split(paid));

    pool::repay_flash_swap(cetus_config, pool, pay_a, pay_b, receipt);
    a.join(out_a);
    b.join(out_b);

    (a, b)
}

/// Whether Meme is `CoinA`, after proving `(CoinA, CoinB)` is exactly the sale's Meme and Quote.
fun is_meme_coin_a<Meme, Quote, CoinA, CoinB>(): bool {
    let (meme, quote) = (type_name::with_original_ids<Meme>(), type_name::with_original_ids<Quote>());
    let (a, b) = (type_name::with_original_ids<CoinA>(), type_name::with_original_ids<CoinB>());
    assert!(
        (meme == a && quote == b) || (meme == b && quote == a),
        blast_migrators::errors::wrong_coin_pair!(),
    );

    meme == a
}

/// Retypes a pair between Meme-and-Quote order and the pool's coin order: it keeps `(x, y)` in
/// place when Meme is coin A and swaps them otherwise, which maps either order onto the other.
/// Each value moves through `cast`, so the framework aborts unless its type is unchanged.
fun reorder<X: store, Y: store, First: store, Second: store>(
    x: X,
    y: Y,
    meme_is_a: bool,
    ctx: &mut TxContext,
): (First, Second) {
    let mut scratch = object::new(ctx);
    let (first, second) = if (meme_is_a) {
        (scratch.cast(x), scratch.cast(y))
    } else {
        (scratch.cast(y), scratch.cast(x))
    };
    scratch.delete();

    (first, second)
}

/// Retypes `value` as `To` through a dynamic field on `scratch`. Removal succeeds only under the
/// stored type, so this aborts with the framework's `EFieldTypeMismatch` unless `From` and `To` are
/// the same type; `is_meme_coin_a` has already proven that for every call.
fun cast<From: store, To: store>(scratch: &mut UID, value: From): To {
    dynamic_field::add(scratch, CastKey(), value);
    dynamic_field::remove(scratch, CastKey())
}

// === Test-Only Functions ===

#[test_only]
/// Reads the seed from serialized `CetusLPBurnProof` bytes.
public fun burned_liquidity_for_testing(proof: vector<u8>): u128 {
    burned_liquidity(proof)
}

#[test_only]
/// Runs the preparation check `readiness` and `migrate` share.
public fun prepared_tick_spacing_for_testing<Meme>(venue_config: &VenueConfig): u32 {
    venue_config.prepared_tick_spacing<Meme>()
}

#[test_only]
/// Runs the coin check on explicit answers from Cetus.
public fun assert_coins_allowed_for_testing(is_meme_allowed: bool, is_quote_allowed: bool) {
    assert_coins_allowed(is_meme_allowed, is_quote_allowed);
}

#[test_only]
/// Runs the seed-side rule on explicit balances and venue requirements.
public fun seed_fixed_side_for_testing(
    preferred: bool,
    available_a: u64,
    available_b: u64,
    needed_a: u64,
    needed_b: u64,
): bool {
    seed_fixed_side(preferred, available_a, available_b, needed_a, needed_b)
}

#[test_only]
/// Runs the pair proof: whether Meme is `CoinA`, aborting unless the pair is the sale's.
public fun is_meme_coin_a_for_testing<Meme, Quote, CoinA, CoinB>(): bool {
    is_meme_coin_a<Meme, Quote, CoinA, CoinB>()
}

#[test_only]
/// Runs the checked retype between Meme-and-Quote order and the pool's coin order.
public fun reorder_for_testing<X: store, Y: store, First: store, Second: store>(
    x: X,
    y: Y,
    meme_is_a: bool,
    ctx: &mut TxContext,
): (First, Second) {
    reorder(x, y, meme_is_a, ctx)
}

#[test_only]
/// Runs the auto-LP sizing on explicit sqrt prices and balances.
public fun auto_lp_liquidity_for_testing(
    sqrt_lower: u128,
    sqrt_price: u128,
    sqrt_upper: u128,
    amount_a: u64,
    amount_b: u64,
): u128 {
    auto_lp_liquidity(sqrt_lower, sqrt_price, sqrt_upper, amount_a, amount_b)
}

// === Imports ===

use blast_admin::{
    blast_acl::{ACL, AdminCap, AdminWitness, RestrictedAdminCap},
    package_version::PackageVersion
};

use blast_core::{
    blast_domain::{AutoLpAdmin, BuybackAdmin},
    blast_treasury::Treasury,
    migration::{Self, Migration, VenueReadiness, VenueTicket},
    sealed_treasury_cap::{SealedTreasuryCap, VenueAdmission}
};

use blast_migrators::{
    blast_migrators::BLAST_MIGRATORS,
    constants,
    events,
    venue_config::VenueConfig
};

use blast_vault::{
    blast_vault_package::{BLAST_VAULT_PACKAGE, VaultRegistry},
    vault::{Self, AutoLpReceipt, Vault}
};

use cetus_clmm::{
    clmm_math,
    config::{Self, GlobalConfig},
    factory::{Self, PoolCreationCap, Pools},
    pool::{Self, Pool},
    pool_creator,
    position::Position,
    rewarder::RewarderGlobalVault,
    tick_math
};

use integer_mate::i32;

use lp_burn::lp_burn::{Self, BurnManager, CetusLPBurnProof};

use std::type_name;

use sui::{
    balance::{Self, Balance},
    bcs,
    clock::Clock,
    coin::Coin,
    coin_registry::Currency,
    transfer,
    dynamic_field
};

use fun add_liquidity as Vault.add_liquidity;
use fun collect_position_fees as Vault.collect_position_fees;
use fun compound as Vault.compound;
use fun compound_within_bounds as Vault.compound_within_bounds;
use fun settle_fees as Vault.settle_fees;

use fun pool_creation_cap as VenueConfig.pool_creation_cap;

use fun prepared_tick_spacing as VenueConfig.prepared_tick_spacing;

use fun cast as UID.cast;

use fun swap as Pool.swap;

use fun swap_quote_for_meme as Pool.swap_quote_for_meme;
