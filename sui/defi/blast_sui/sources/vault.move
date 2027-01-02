// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `blast_sui::errors` centralizes package abort codes through zero-cost macros. This narrow
// suppression preserves caller-local abort locations and stable package error codes.
#[allow(lint(abort_without_constant))]
/// Custody of the 1:1 funSUI ledger and the blastSUI share ledger across user-picked validators.
module blast_sui::vault;

// === Public Types ===

/// Shared owner of the treasury-cap, metadata-cap and display-cap child objects and the two
/// native custody ledgers.
///
/// `fun_custody` backs only funSUI plus the protocol-funded rounding reserve, and
/// `blast_custody` backs only blastSUI, including the seed shares locked at `@0x0` by `create`;
/// blastSUI supply is therefore never zero after creation. Both reserves hold unpriced
/// SUI for fun backing and blast conversion shortfalls. `validators` lists the staking pools
/// users may pick: admission waits its delay and removal is immediate. `pool_rates` caches each
/// admitted pool's last usable exchange-rate entry; its keys always equal the admitted members,
/// and refresh can backfill a missing rate without treating it as current.
/// `fun_standby_owed` is what buffer refills drew from `fun_standby` and later surplus still owes it.
/// `redeem_fee` is the blastSUI redemption fee; every change waits its applied delay.
/// `instant_terms` price and limit the instant route; every change waits a fixed delay.
/// `instant_epoch_sui` totals the instant deposits made in `instant_epoch`, against the
/// per-epoch limit. `reward_history` holds the reward growth recorded for recent epochs.
public struct Vault has key {
    id: UID,
    validators: DelayedSet<ValidatorKey, ID>,
    pool_rates: VecMap<ID, PoolRate>,
    fun_custody: Custody,
    blast_custody: Custody,
    fun_standby: Balance<SUI>,
    fun_standby_owed: u64,
    blast_reserve: Balance<SUI>,
    instant_terms: Delayed<BlastSuiInstantTermsKey, BlastSuiInstantTerms>,
    instant_epoch: u64,
    instant_epoch_sui: u64,
    reward_history: RewardHistory,
    redeem_fee: Delayed<RedeemFeeKey, u64>,
}

/// Every adjustable parameter of the instant route.
///
/// `fee_bps` is the flat fee on a deposit. `epoch_limit_bps` caps all instant deposits of one
/// epoch, as a share of the blast backing without them. `reward_multiplier_bps` scales the
/// largest reward growth of the last `reward_lookback_epochs` epochs into the estimate of the
/// next posting. The route stays shut until that many epochs are recorded.
public struct BlastSuiInstantTerms has copy, drop, store {
    fee_bps: u64,
    epoch_limit_bps: u64,
    reward_multiplier_bps: u64,
    reward_lookback_epochs: u64,
}

/// Recorded reward growth and at most one verified rate gap per listed pool.
///
/// Every epoch from `from_epoch` through `checked_through_epoch` is recorded. `rates` holds each
/// pool's latest usable rate up to the last one, which the next posting is measured against.
/// `postings` spans the longest lookback allowed, so that a longer one can often apply at once.
/// It keeps only postings larger than every later one, which hold the largest of any lookback.
public struct RewardHistory has store {
    from_epoch: u64,
    checked_through_epoch: u64,
    rates: VecMap<ID, PoolRate>,
    gaps: VecMap<ID, RateGap>,
    postings: vector<RewardPosting>,
    retired_peaks: VecMap<u64, u64>,
    unverified_epoch: u64,
}

/// A verified half-open interval of epochs with no usable rate for one listed pool.
/// Each search can skip this interval, even if a different caller changes the batch size.
public struct RateGap has copy, drop, store {
    start: u64,
    end: u64,
}

/// Largest growth of any listed pool's rate that landed at the start of `epoch`.
public struct RewardPosting has copy, drop, store {
    epoch: u64,
    growth: u64,
}

/// Keys the validator admissions' delayed lifecycle.
public struct ValidatorKey() has copy, drop, store;

/// Keys the redemption fee's delayed lifecycle.
public struct RedeemFeeKey() has copy, drop, store;

/// Identifies changes of the instant terms in the shared delayed-value events.
public struct BlastSuiInstantTermsKey() has copy, drop, store;

/// Type-derived key for a treasury cap owned as a discoverable child object.
public struct TreasuryKey<phantom CoinType>() has copy, drop, store;

/// Type-derived key for a metadata or display capability sealed as a discoverable child object.
public struct CapabilityKey<phantom Capability>() has copy, drop, store;

// === Public Functions ===

/// Creates and shares the vault from the owner seed, locking every seed share.
///
/// Both treasury caps must be empty. The first validator is admitted here, at the zero
/// notice: its pool's validator must be active and the pool must have a usable exchange-rate
/// entry for the current epoch.
/// The seed funds both rounding reserves without minting shares. The fun reserve
/// enters fun custody. The blast reserve stays separate from share pricing until
/// drawn. The remainder must cover the native minimum stake and enters blast
/// custody, mints one blastSUI share per MIST and is delegated here.
/// The complete minted `Coin<BLAST_SUI>` is transferred to `@0x0` here, so
/// blastSUI supply stays permanently positive and the bootstrap backing can
/// never be redeemed. Nothing is returned; the treasury total supply and the
/// `VaultCreated` fact record the locked amount.
///
/// Both metadata caps and the deposit-receipt display cap are sealed as children of
/// the vault. Only MetadataAdmin may correct wallet fields. The default redemption fee
/// applies immediately. Changes to the fee or its delay initially wait 48 hours. The
/// validator delay starts at zero so the bootstrap can list validators. Deposits stay
/// paused until `unpause`, which refuses while the delay is zero.
public fun create(
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    display_registry: &mut DisplayRegistry,
    fun_cap: TreasuryCap<FUN_SUI>,
    blast_cap: TreasuryCap<BLAST_SUI>,
    fun_metadata_cap: MetadataCap<FUN_SUI>,
    blast_metadata_cap: MetadataCap<BLAST_SUI>,
    owner_seed: Coin<SUI>,
    pool_id: ID,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    assert!(
        fun_cap.total_supply() == 0 && blast_cap.total_supply() == 0,
        blast_sui::errors::nonzero_initial_supply!(),
    );

    let fun_reserve_sui = constants::fun_rounding_reserve_mist!();
    let blast_reserve_sui = constants::blast_rounding_reserve_mist!();
    assert!(
        owner_seed.value() >= constants::native_min_stake_mist!() + fun_reserve_sui + blast_reserve_sui,
        blast_sui::errors::bootstrap_below_native_minimum!(),
    );

    let mut seed = owner_seed.into_balance();
    let fun_reserve = seed.split(fun_reserve_sui);
    let blast_reserve = seed.split(blast_reserve_sui);
    let bootstrap_sui = seed.value();
    let id = object::new(ctx);
    let instant_terms = delayed::new(
        BlastSuiInstantTermsKey(),
        &id,
        BlastSuiInstantTerms {
            fee_bps: constants::default_instant_fee_bps!(),
            epoch_limit_bps: constants::default_instant_epoch_limit_bps!(),
            reward_multiplier_bps: constants::default_reward_multiplier_bps!(),
            reward_lookback_epochs: constants::default_reward_lookback_epochs!(),
        },
        constants::instant_terms_delay_ms!(),
    );
    let redeem_fee = delayed::new(
        RedeemFeeKey(),
        &id,
        constants::default_redeem_fee_bps!(),
        constants::min_delay_ms!(),
    );
    let validators = delayed_set::new(ValidatorKey(), &id, 0);
    let mut self = Vault {
        id,
        validators,
        pool_rates: vec_map::empty(),
        fun_custody: custody::new(),
        blast_custody: custody::new(),
        fun_standby: balance::zero(),
        fun_standby_owed: 0,
        blast_reserve,
        instant_terms,
        instant_epoch: 0,
        instant_epoch_sui: 0,
        reward_history: RewardHistory {
            from_epoch: 0,
            checked_through_epoch: 0,
            rates: vec_map::empty(),
            gaps: vec_map::empty(),
            postings: vector[],
            retired_peaks: vec_map::empty(),
            unverified_epoch: 0,
        },
        redeem_fee,
    };

    self.validators.schedule_add(pool_id, clock);
    self.admit_pool(system_state, pool_id, clock, ctx);
    self.add_treasury_cap(fun_cap);
    self.add_treasury_cap(blast_cap);
    self.add_capability(fun_metadata_cap);
    self.add_capability(blast_metadata_cap);
    self.add_capability(deposit_receipt::create_display(display_registry, ctx));
    self.fun_custody.deposit(fun_reserve);
    self.blast_custody.deposit(seed);
    self.stake_idle(system_state, ctx);
    let locked_coin = self.treasury_cap_mut<BLAST_SUI>().mint(bootstrap_sui, ctx);

    events::vault_created(
        self.id.to_inner(),
        system_state.validator_address_by_pool_id(&pool_id),
        pool_id,
        fun_reserve_sui,
        bootstrap_sui,
        locked_coin.value(),
        self.redeem_fee.value(),
        self.custody(),
    );

    transfer::public_transfer(locked_coin, @0x0);
    transfer::share_object(self);
}

/// Corrects the name, description and icon of funSUI or blastSUI. Only these
/// two currencies have a matching sealed cap. Symbols remain fixed. Both texts
/// must be non-empty and the icon a web URL or a Base64 image data URL.
public fun update_coin_metadata<CoinType>(
    self: &Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<MetadataAdmin>,
    currency: &mut Currency<CoinType>,
    name: String,
    description: String,
    icon_url: String,
) {
    package_version.assert_current(constants::version!());

    metadata::assert_text(&name);
    metadata::assert_text(&description);
    metadata::assert_image_url(&icon_url);

    let cap = self.id.dynamic_object_field(CapabilityKey<MetadataCap<CoinType>>());
    currency.set_name(cap, name);
    currency.set_description(cap, description);
    currency.set_icon_url(cap, icon_url);

    events::coin_metadata_updated<CoinType>(
        self.id.to_inner(),
        object::id(currency),
        name,
        description,
        icon_url,
    );
}

/// Corrects the shared receipt Display without changing any outstanding receipt.
/// Both texts must be non-empty. The link must use HTTP(S). The image may also be a Base64 data URL.
public fun update_receipt_display(
    self: &Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<MetadataAdmin>,
    display: &mut Display<BlastSuiDepositReceipt>,
    name: String,
    description: String,
    image_url: String,
    link: String,
) {
    package_version.assert_current(constants::version!());

    let cap = self.id.dynamic_object_field(CapabilityKey<DisplayCap<BlastSuiDepositReceipt>>());
    deposit_receipt::configure_display(display, cap, vector[name, description, image_url, link]);

    events::receipt_display_updated(
        self.id.to_inner(),
        object::id(display),
        name,
        description,
        image_url,
        link,
    );
}

/// Mints funSUI one-to-one for SUI held in fun custody, delegating it to the picked pool.
///
/// The pick directs only this deposit: up to `sui_in`, keeping the reserve liquid, is staked
/// to `pool_id` when it reaches the native minimum and the pool has a free pending slot and a
/// current rate that limits the conversion loss. Otherwise it stays liquid for the idle rule. Exits follow the vault's order.
public fun mint_fun_sui(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    sui_in: Coin<SUI>,
    ctx: &mut TxContext,
): Coin<FUN_SUI> {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::fun_mint_pause_bit!());

    let amount = sui_in.value();
    assert!(amount > 0, blast_sui::errors::zero_amount!());
    self.refresh(system_state, ctx);
    self.assert_fun_rates(ctx.epoch());
    self.assert_fun_backed();
    self.assert_deposit_pool(&pool_id);

    self.fun_custody.deposit(sui_in.into_balance());
    let fun_coin = self.treasury_cap_mut<FUN_SUI>().mint(amount, ctx);
    let delegated_sui = self
        .fun_custody
        .stake_pick(
            system_state,
            &pool_id,
            self.pool_rates[&pool_id],
            amount,
            constants::fun_rounding_reserve_mist!(),
            ctx,
        );
    self.stake_idle(system_state, ctx);

    events::fun_sui_minted(pool_id, amount, delegated_sui, self.custody());

    fun_coin
}

/// Burns funSUI and returns exactly one MIST per unit from fun custody. Waits for `sync` to finish
/// the rate search of every pool that holds active fun stake.
public fun redeem_fun_sui(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    fun_in: Coin<FUN_SUI>,
    ctx: &mut TxContext,
): Coin<SUI> {
    package_version.assert_current(constants::version!());

    let amount = fun_in.value();
    assert!(amount > 0, blast_sui::errors::zero_amount!());
    self.refresh(system_state, ctx);
    self.assert_fun_rates(ctx.epoch());
    self.assert_fun_backed();

    let sui_out = self
        .fun_custody
        .withdraw_exact(system_state, amount, &self.pool_rates, ctx);
    self.treasury_cap_mut<FUN_SUI>().burn(fun_in);
    self.protect_fun_exit_liquidity(system_state, ctx);
    self.stake_idle(system_state, ctx);
    self.assert_fun_backed();

    events::fun_sui_redeemed(amount, self.custody());

    sui_out.into_coin(ctx)
}

/// Delegates SUI to the picked pool in a key-only receipt that remains outside vault custody.
///
/// The receipt is returned for transaction composition. It can be claimed for
/// blastSUI from its activation epoch, cancelled for native SUI at any time, or
/// placed in the caller's account through `deposit_receipt::keep`.
public fun request_blast_sui(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    sui_in: Coin<SUI>,
    ctx: &mut TxContext,
): BlastSuiDepositReceipt {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::blast_request_pause_bit!());

    let amount = sui_in.value();
    assert!(
        amount >= constants::native_min_stake_mist!(),
        blast_sui::errors::blast_deposit_below_native_minimum!(),
    );
    self.refresh(system_state, ctx);
    self.assert_deposit_pool(&pool_id);

    let validator = system_state.validator_address_by_pool_id(&pool_id);
    let staked_sui = system_state.request_add_stake_non_entry(sui_in, validator, ctx);
    assert!(staked_sui.pool_id() == pool_id, blast_sui::errors::wrong_delegation_pool!());

    let receipt = deposit_receipt::new(self.id.to_inner(), staked_sui, ctx);
    self.stake_idle(system_state, ctx);

    events::blast_sui_deposit_requested(
        receipt.id(),
        self.id.to_inner(),
        receipt.pool_id(),
        receipt.principal_sui(),
        receipt.activation_epoch(),
        self.custody(),
    );

    receipt
}

/// Consumes an activated receipt and mints blastSUI at the current fair rate.
///
/// The receipt's native stake is external to blast custody until this call.
/// Live pools need current rates. A departed pool can contribute its final valuation
/// once all rewards are accounted for. A receipt from a departed or removed pool
/// can still be cancelled through `deposit_receipt::cancel`.
public fun claim_blast_sui(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    receipt: BlastSuiDepositReceipt,
    min_blast_out: u64,
    ctx: &mut TxContext,
): Coin<BLAST_SUI> {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::blast_claim_pause_bit!());

    receipt.assert_vault(self.id.to_inner());
    assert!(
        receipt.activation_epoch() <= ctx.epoch(),
        blast_sui::errors::blast_deposit_not_active!(),
    );

    self.refresh(system_state, ctx);
    let pool_id = receipt.pool_id();
    self.assert_deposit_pool(&pool_id);
    assert!(self.has_claim_rates(ctx.epoch()), blast_sui::errors::stale_exchange_rate!());

    let (receipt_id, principal_sui) = (receipt.id(), receipt.principal_sui());
    let active_stake = system_state.convert_to_fungible_staked_sui(
        receipt.destroy(),
        ctx,
    );

    let rate = self.pool_rates[&pool_id];
    let pool_tokens = active_stake.value();
    let contributed_sui = math::sui_at_rate_down(pool_tokens, rate.sui(), rate.pool_tokens());
    let blast_out = math::blast_shares_out_down(
        contributed_sui,
        self.share_assets(),
        self.treasury_cap<BLAST_SUI>().total_supply(),
    );
    assert!(blast_out >= min_blast_out, blast_sui::errors::slippage_exceeded!());

    self.blast_custody.join_active_at_rate(&pool_id, active_stake, rate);
    let blast_coin = self.treasury_cap_mut<BLAST_SUI>().mint(blast_out, ctx);
    self.stake_idle(system_state, ctx);

    events::blast_sui_deposit_claimed(
        receipt_id,
        self.id.to_inner(),
        principal_sui,
        contributed_sui,
        pool_tokens,
        blast_out,
        self.custody(),
    );

    blast_coin
}

/// Mints immediately for charges retained by pre-existing shares, including locked seed.
///
/// New shares take part in the next reward posting, which their stake did not earn. The vault
/// therefore prices them as if that posting had already landed, estimated from the largest recent
/// reward growth and all stake now earning for blastSUI, funSUI backing included. A deposit
/// records up to ten epochs that `record_reward_growth` has not covered yet, and aborts if more
/// are missing. It also aborts while the largest growth is the maximum, because a growth past it is
/// recorded as that maximum and could price the deposit too low.
/// The applied instant fee comes on top, as the margin for a posting that beats the estimate.
/// Beyond that margin a larger posting still dilutes earlier shares, which the per-epoch
/// deposit limit bounds.
///
/// The caller sets `min_blast_out` on shares after both charges and rounding.
/// The request, claim and instant pause bits must all be clear.
public fun mint_blast_sui_instant(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    sui_in: Coin<SUI>,
    min_blast_out: u64,
    ctx: &mut TxContext,
): Coin<BLAST_SUI> {
    package_version.assert_current(constants::version!());
    package_version.assert_not_paused(constants::instant_mint_pause_mask!());

    let amount = sui_in.value();
    assert!(
        amount >= constants::native_min_stake_mist!(),
        blast_sui::errors::blast_deposit_below_native_minimum!(),
    );
    let terms = self.instant_terms.value();
    let fee_bps = terms.fee_bps;
    self.refresh(system_state, ctx);
    self.assert_deposit_pool(&pool_id);
    assert!(self.has_claim_rates(ctx.epoch()), blast_sui::errors::stale_exchange_rate!());
    self.record_postings(system_state, constants::instant_catch_up_epochs!(), ctx.epoch());
    let growth = self.recorded_reward_growth(ctx.epoch());
    assert!(growth < std::u64::max_value!(), blast_sui::errors::reward_growth_capped!());
    self.count_instant_deposit(amount, terms.epoch_limit_bps, ctx.epoch());

    let (fee, posting_charge, blast_out) = math::instant_mint_quote(
        amount,
        self.share_assets(),
        self.treasury_cap<BLAST_SUI>().total_supply(),
        fee_bps,
        self.expected_posting(growth, terms.reward_multiplier_bps, ctx.epoch()),
    );
    assert!(blast_out >= min_blast_out, blast_sui::errors::slippage_exceeded!());

    // The price already includes both charges. Book the gross input exactly once.
    self.blast_custody.deposit(sui_in.into_balance());
    let coin = self.treasury_cap_mut<BLAST_SUI>().mint(blast_out, ctx);
    let delegated = self.blast_custody.stake_pick(
        system_state,
        &pool_id,
        self.pool_rates[&pool_id],
        amount,
        0,
        ctx,
    );
    self.stake_idle(system_state, ctx);

    events::blast_sui_instant_minted(
        pool_id, amount, fee_bps, fee, posting_charge, blast_out, delegated, self.custody(),
    );
    coin
}

/// Anyone may permanently fund the funSUI standby reserve, even during a deposit pause.
/// This requires no refresh. Settlement draws only the gap to fun supply plus its rounding
/// buffer. Unused SUI stays outside both ledgers, earns no yield and cannot be withdrawn.
public fun top_up_fun_reserve(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    sui_in: Coin<SUI>,
) {
    package_version.assert_current(constants::version!());

    let amount = sui_in.value();
    assert!(amount > 0, blast_sui::errors::zero_amount!());

    self.fun_standby.join(sui_in.into_balance());

    events::fun_reserve_topped_up(amount, self.custody());
}

/// Anyone may permanently add SUI to the blast conversion reserve, even while deposits are paused.
/// The balance stays outside both ledgers until a conversion needs it, or an admin removal leaves
/// funSUI short. No shares or claim accrue.
public fun top_up_blast_reserve(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    sui_in: Coin<SUI>,
) {
    package_version.assert_current(constants::version!());

    let amount = sui_in.value();
    assert!(amount > 0, blast_sui::errors::zero_amount!());

    self.blast_reserve.join(sui_in.into_balance());

    events::blast_reserve_topped_up(amount, self.custody());
}

/// Burns blastSUI for its pro-rata share of blast custody less the retained fee.
///
/// Every redemption is partial against the total supply because the locked
/// seed shares can never be presented, so every redemption pays the applied
/// redemption fee, which stays in blast custody. The deposit pause does not
/// affect redemption. Pricing waits for the rates of every pool with active stake to be checked
/// and for pending rewards on both ledgers to settle. Use `min_sui_out` to bound the payout.
///
/// When active stake pays, native rounding costs a few MIST per position. The redeemer bears that
/// loss: the fee covers it, and rises to it when the quoted fee is smaller. What is left of the
/// fee stays with the remaining holders.
///
/// Pending receipts of departed pools on both ledgers settle first, so the price includes their
/// rewards. A receipt always pays at least its principal, so this cannot block an exit. A departed
/// pool's active stake pays only when liquid SUI and live stake fall short. The search for its final
/// rate must be complete, because a later rate could be lower and remaining holders would bear the
/// difference. Every successful `sync` keeps up to 32 epochs of progress, so a few calls complete it.
public fun redeem_blast_sui(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    blast_in: Coin<BLAST_SUI>,
    min_sui_out: u64,
    ctx: &mut TxContext,
): Coin<SUI> {
    package_version.assert_current(constants::version!());

    let shares = blast_in.value();
    assert!(shares > 0, blast_sui::errors::zero_amount!());
    self.refresh_pools(system_state, ctx);
    self.settle_departed_receipts(system_state, ctx);
    self.settle_ledgers(system_state, ctx);

    assert!(self.has_redemption_rates(ctx.epoch()), blast_sui::errors::stale_exchange_rate!());

    let (gross_sui, quoted_fee, quoted_net) = math::blast_redemption_quote(
        shares,
        self.blast_custody.assets(),
        self.treasury_cap<BLAST_SUI>().total_supply(),
        self.redeem_fee.value(),
    );
    assert!(quoted_net > 0, blast_sui::errors::zero_sui_after_fee!());
    assert!(quoted_net >= min_sui_out, blast_sui::errors::slippage_exceeded!());

    let sui_out = self
        .blast_custody
        .withdraw_after_loss(system_state, gross_sui, quoted_fee, &self.pool_rates, ctx);
    let net_sui = sui_out.value();
    assert!(net_sui > 0, blast_sui::errors::zero_sui_after_fee!());
    assert!(net_sui >= min_sui_out, blast_sui::errors::slippage_exceeded!());

    self.treasury_cap_mut<BLAST_SUI>().burn(blast_in);
    self.stake_idle(system_state, ctx);

    events::blast_sui_redeemed(shares, gross_sui, gross_sui - net_sui, net_sui, self.custody());

    sui_out.into_coin(ctx)
}

/// Schedules the four instant terms together. Replacement restarts the fixed wait.
///
/// The fee is at most 100 basis points, the per-epoch limit 1 to 2,500 and the reward multiplier
/// 10,000 to 20,000, which is one to two times. A zero fee leaves only the posting charge, with
/// the multiplier as its margin. The reward lookback is 7 to 90 epochs. One that reaches back
/// before the recorded history shuts the route until `record_reward_growth` has extended the
/// history to it. To close the route, pause it instead.
public fun schedule_instant_terms(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<FeeAdmin>,
    fee_bps: u64,
    epoch_limit_bps: u64,
    reward_multiplier_bps: u64,
    reward_lookback_epochs: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    assert!(
        fee_bps <= constants::max_instant_fee_bps!()
            && epoch_limit_bps > 0
            && epoch_limit_bps <= constants::max_instant_epoch_limit_bps!()
            && reward_multiplier_bps >= constants::basis_points_denominator!()
            && reward_multiplier_bps <= constants::max_reward_multiplier_bps!()
            && reward_lookback_epochs >= constants::min_reward_lookback_epochs!()
            && reward_lookback_epochs <= constants::max_reward_lookback_epochs!(),
        blast_sui::errors::invalid_instant_terms!(),
    );
    let terms = BlastSuiInstantTerms {
        fee_bps,
        epoch_limit_bps,
        reward_multiplier_bps,
        reward_lookback_epochs,
    };
    self.instant_terms.schedule_value(terms, clock);
}

/// Anyone may apply ready instant terms. This leaves every pause bit unchanged.
public fun apply_instant_terms(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.instant_terms.apply(clock);
}

/// Cancels proposed instant terms at any time before application.
public fun cancel_instant_terms(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<CancelAdmin>,
) {
    package_version.assert_current(constants::version!());

    self.instant_terms.cancel();
}

/// Schedules a redemption fee of at most `max_redeem_fee_bps` and the delay in force once it
/// applies, ready after the applied delay. The next delay is at least `min_delay_ms`,
/// so holders always have notice. A pending change is replaced and its wait restarts.
public fun schedule_redeem_fee(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<FeeAdmin>,
    redeem_fee_bps: u64,
    delay_ms: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    assert!(
        redeem_fee_bps <= constants::max_redeem_fee_bps!(),
        blast_sui::errors::redeem_fee_above_maximum!(),
    );
    assert!(delay_ms >= constants::min_delay_ms!(), blast_sui::errors::delay_below_minimum!());

    self.redeem_fee.schedule(redeem_fee_bps, delay_ms, clock);
}

/// Applies the scheduled redemption fee permissionlessly once ready.
public fun apply_redeem_fee(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.redeem_fee.apply(clock);
}

/// Cancels a pending redemption-fee change, including after its delay has elapsed.
public fun cancel_redeem_fee(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<CancelAdmin>,
) {
    package_version.assert_current(constants::version!());

    self.redeem_fee.cancel();
}

/// Schedules a validator's admission after the applied delay. Rescheduling a pending
/// admission restarts its delay and takes no new slot.
public fun schedule_validator(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<ValidatorAdmin>,
    pool_id: ID,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    assert!(
        self.validators.is_pending(&pool_id)
            || self.validators.contains(&pool_id)
            || self.validators.length() + self.validators.pending_count()
                < constants::max_validators!(),
        blast_sui::errors::max_validators_reached!(),
    );

    self.validators.schedule_add(pool_id, clock);
}

/// Admits a scheduled validator permissionlessly once ready, while its pool is active with a
/// usable rate for this epoch.
public fun apply_validator(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    clock: &Clock,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    self.admit_pool(system_state, pool_id, clock, ctx);

    events::vault_synced(self.custody());
}

/// Cancels a pending validator admission, including after its delay has elapsed.
public fun cancel_validator(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<CancelAdmin>,
    pool_id: ID,
) {
    package_version.assert_current(constants::version!());

    self.validators.cancel_add(pool_id);
}

/// Removes a validator immediately, because reducing risk is never delayed.
///
/// Discards a pending admission or unwinds only this member into liquid SUI.
/// Other pools keep their cached rates. A later sync can delegate the proceeds.
///
/// The unwind gives up the reward this pool's stake is earning in the current epoch, on every
/// pending receipt and active token of both ledgers: native stake withdrawn in an epoch is paid
/// at that epoch's rate. blastSUI holders bear at most one epoch of yield on one pool's stake.
/// Principal comes back, less native rounding and a write-off of at most 30 MIST per ledger.
/// With an exhausted fun buffer that can leave funSUI a few MIST short, which
/// `top_up_fun_reserve` closes.
///
/// A pool with no rate for the current epoch is rejected unless it has departed, because safe mode
/// defers rewards that only stake still in the pool will receive. Wait for a normal epoch or use
/// `remove_validator_and_forfeit_rewards`.
public fun remove_validator(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<ValidatorAdmin>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    if (self.validators.is_pending(&pool_id)) {
        self.validators.remove(pool_id);
    } else {
        self.assert_accepted(&pool_id);
        let epoch = ctx.epoch();
        assert!(
            system_state.exchange_rate_at(&pool_id, epoch).is_some()
                || self.has_departed(system_state, &pool_id, epoch),
            blast_sui::errors::stale_exchange_rate!(),
        );
        self.retire_pool(system_state, pool_id, ctx);
        self.cover_fun_shortfall();
        events::pool_unwound(pool_id, self.custody());
    };

    events::vault_synced(self.custody());
}

/// Removes an admitted validator at once in any epoch, safe mode included, for urgent cases.
///
/// Gives up every reward the pool has not posted yet. Beyond the current epoch's reward, that is
/// everything safe mode has deferred on this pool's stake. Principal comes back as it does from
/// `remove_validator`. It has its own role, so the signer of routine changes need not hold it.
public fun remove_validator_and_forfeit_rewards(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<EmergencyRemovalAdmin>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    self.assert_accepted(&pool_id);
    self.retire_pool(system_state, pool_id, ctx);
    self.cover_fun_shortfall();

    events::pool_unwound(pool_id, self.custody());
    events::vault_synced(self.custody());
}

/// Schedules the delay for later validator admissions, ready after the applied one. It is at
/// least `min_delay_ms`, so the zero delay of the setup cannot come back once raised.
public fun schedule_validator_delay(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<ValidatorAdmin>,
    delay_ms: u64,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    assert!(delay_ms >= constants::min_delay_ms!(), blast_sui::errors::delay_below_minimum!());

    self.validators.schedule_delay(delay_ms, clock);
}

/// Applies the scheduled validator delay permissionlessly once ready.
public fun apply_validator_delay(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    clock: &Clock,
) {
    package_version.assert_current(constants::version!());

    self.validators.apply_delay(clock);
}

/// Cancels a pending validator-delay change, including after its delay has elapsed.
public fun cancel_validator_delay(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    _: &AdminWitness<CancelAdmin>,
) {
    package_version.assert_current(constants::version!());

    self.validators.cancel_delay();
}

/// Releases selected deposit paths once the validator delay is guarded. The fee delay always is,
/// because `schedule_redeem_fee` enforces its minimum. Exits have no pause bit.
public fun unpause(
    self: &Vault,
    package_version: &mut PackageVersion<BLAST_SUI_PACKAGE>,
    unpause_admin: &AdminWitness<UnpauseAdmin<BLAST_SUI_PACKAGE>>,
    package_admin: &PackageAdmin<BLAST_SUI_PACKAGE>,
    bits: u8,
) {
    package_version.assert_current(constants::version!());

    assert!(self.validators.is_guarded(), blast_sui::errors::unguarded_delay!());

    let policy = package_admin.upgrade_policy();
    assert!(
        policy.is_none() || *policy.borrow() == sui::package::compatible_policy(),
        blast_sui::errors::incompatible_upgrade_policy!(),
    );

    package_admin.clear_pause_bits(unpause_admin, package_witness(), package_version, bits);
}

/// Anyone may recover one departed pool and redelegate idle SUI to eligible validators.
/// Takes all pending receipts and up to `max_pool_tokens` active tokens per ledger. Start with
/// u64::MAX and retry a native reward shortfall in a new transaction with a smaller bound. Aborts
/// when a partial bound takes less than half of a position worth more than 0.001 SUI, because every
/// step can lose a few MIST.
/// Both ledgers must reach the rounding margin before retirement writes off their remainders.
/// A partial recovery keeps the pool listed. Every successful step refreshes backing and emits
/// VaultSynced after delegation. Without an eligible destination the SUI stays liquid.
public fun recover_departed_validator(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    max_pool_tokens: u64,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    assert!(max_pool_tokens > 0, blast_sui::errors::zero_amount!());
    self.assert_departed(system_state, &pool_id, ctx);

    // Check the final valuation before deciding whether a remainder is dust.
    self.refresh_pools(system_state, ctx);
    let rate = self.pool_rates[&pool_id];
    assert!(rate.checked_through_epoch() == ctx.epoch(), blast_sui::errors::stale_exchange_rate!());
    let shortfall = self.fun_shortfall();

    let fun_done = self.fun_custody.recover_departed(
        system_state, &pool_id, max_pool_tokens, rate, ctx,
    );
    let blast_done = self.blast_custody.recover_departed(
        system_state, &pool_id, max_pool_tokens, rate, ctx,
    );
    if (fun_done && blast_done) {
        self.retire_pool(system_state, pool_id, ctx);
        events::pool_unwound(pool_id, self.custody());
    };

    self.settle_ledgers(system_state, ctx);
    self.assert_fun_shortfall_within(shortfall);
    self.stake_idle(system_state, ctx);

    events::vault_synced(self.custody());
}

/// Anyone may retire one departed pool in isolation, moving its stake to liquid SUI.
///
/// The framework aborts when the pool's rewards fall a few MIST short of the whole claim, which
/// keeps membership and both ledgers intact. Then drain the pool with `withdraw_departed_stake`
/// and retry. Write off at most the native rounding margin per ledger once the rate is verified.
/// Until then the vault attempts native redemption for the whole position.
public fun retire_departed_validator(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    self.assert_departed(system_state, &pool_id, ctx);
    let shortfall = self.fun_shortfall();
    self.retire_pool(system_state, pool_id, ctx);
    self.restore_fun_shortfall(shortfall);

    events::pool_unwound(pool_id, self.custody());
}

/// Anyone may move part of a departed pool's stake to liquid SUI while it stays listed.
///
/// Withdraws every pending receipt and up to `pool_tokens` active tokens from each ledger, which
/// books rewards that pending principal was hiding. A zero bound settles receipts and advances
/// the rate search for this pool without redeeming active tokens. When
/// the pool is too short of rewards to redeem an amount, try a smaller one. A position worth more
/// than 0.001 SUI must give up at least half of its tokens. Aborts if native
/// rounding would leave funSUI short of backing, or shorter than it was.
public fun withdraw_departed_stake(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    pool_tokens: u64,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    self.assert_departed(system_state, &pool_id, ctx);
    // Remember the departure and advance this pool's rate search even if another pool cannot sync.
    let epoch = ctx.epoch();
    let entry = system_state.exchange_rate_at(&pool_id, epoch);
    self.refresh_pool(system_state, pool_id, entry, true, epoch);
    let rate = self.pool_rates[&pool_id];
    let shortfall = self.fun_shortfall();
    self.fun_custody.withdraw_departed(system_state, &pool_id, pool_tokens, rate, ctx);
    self.blast_custody.withdraw_departed(system_state, &pool_id, pool_tokens, rate, ctx);
    self.restore_fun_shortfall(shortfall);

    events::vault_synced(self.custody());
}

/// Anyone may record a departure that refresh cannot see, because the validator rejoined at the
/// same address and no other listed pool has an entry this epoch.
///
/// `witness_pool_id` is any staking pool, listed or not, with an entry for the current epoch. It
/// proves that the epoch change wrote rates. Every active pool gets one then, except in its first
/// epoch, when it cannot be listed yet. So a listed pool without an entry has departed. Safe mode
/// writes no entry for any pool. The mark lasts until retirement and moves no stake.
public fun record_departure(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    witness_pool_id: ID,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());
    self.assert_accepted(&pool_id);

    let epoch = ctx.epoch();
    let entry = system_state.exchange_rate_at(&pool_id, epoch);
    assert!(
        entry.is_none() && system_state.exchange_rate_at(&witness_pool_id, epoch).is_some(),
        blast_sui::errors::validator_still_active!(),
    );
    self.refresh_pool(system_state, pool_id, entry, true, epoch);

    events::vault_synced(self.custody());
}

/// Marks departures without redeeming those positions, refreshes both ledgers, sweeps fun yield
/// and delegates idle SUI to eligible pools. Anyone can call this function.
public fun sync(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    self.refresh(system_state, ctx);
    self.stake_idle(system_state, ctx);

    events::vault_synced(self.custody());
}

/// Anyone may record the reward growth of up to `max_epochs` more epochs for the instant route.
///
/// The first recording covers the whole lookback, initially 30 epochs. Split it over several
/// calls, for example three of ten. A long rate gap may need extra calls to find the prior rate.
/// A search checks up to 32 earlier epochs per pool per batch and saves its progress. After
/// that a keeper calls it once per epoch, which reads one rate per listed pool. After a longer
/// lookback applies, calls also add the older epochs that it needs, latest first. Calls with
/// nothing left to record do nothing. It neither syncs the vault nor needs current rates, so it
/// also works in safe mode.
public fun record_reward_growth(
    self: &mut Vault,
    package_version: &PackageVersion<BLAST_SUI_PACKAGE>,
    system_state: &mut SuiSystemState,
    max_epochs: u64,
    ctx: &mut TxContext,
) {
    package_version.assert_current(constants::version!());

    self.record_postings(system_state, max_epochs, ctx.epoch());
}

// === Private Functions ===

fun add_treasury_cap<CoinType>(
    self: &mut Vault,
    treasury_cap: TreasuryCap<CoinType>,
) {
    self.id.add_dynamic_object_field(TreasuryKey<CoinType>(), treasury_cap);
}

/// Keeps the capability in the vault for read-only borrowing during corrections.
fun add_capability<Capability: key + store>(self: &mut Vault, capability: Capability) {
    self.id.add_dynamic_object_field(CapabilityKey<Capability>(), capability);
}

fun treasury_cap<CoinType>(self: &Vault): &TreasuryCap<CoinType> {
    self.id.dynamic_object_field(TreasuryKey<CoinType>())
}

fun treasury_cap_mut<CoinType>(self: &mut Vault): &mut TreasuryCap<CoinType> {
    self.id.dynamic_object_field_mut(TreasuryKey<CoinType>())
}

/// Proves a scheduled pool active and current, then admits it with an empty position per
/// ledger. The only place, with `retire_pool`, that changes the set of tracked pools.
fun admit_pool(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    clock: &Clock,
    ctx: &TxContext,
) {
    self.validators.apply_add(pool_id, clock);

    let validator = system_state.validator_address_by_pool_id(&pool_id);
    assert!(
        system_state.active_validator_addresses_ref().contains(&validator),
        blast_sui::errors::validator_not_active!(),
    );

    let entry = system_state.exchange_rate_at(&pool_id, ctx.epoch());
    assert!(is_usable_entry(&entry), blast_sui::errors::stale_exchange_rate!());

    self.pool_rates.insert(pool_id, entry.destroy_some());
    self.fun_custody.add_position(pool_id);
    self.blast_custody.add_position(pool_id);
}

/// Unwinds a pool's positions into ledger liquid and stops tracking it, in one step: a pool
/// is either a member with positions or gone. The next settlement refills the fun buffer.
///
/// Brings this pool's rate up to date first, also in safe mode, because the write-off is sized
/// from it.
fun retire_pool(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    ctx: &mut TxContext,
) {
    let epoch = ctx.epoch();
    let entry = system_state.exchange_rate_at(&pool_id, epoch);
    let departed = self.has_departed(system_state, &pool_id, epoch);
    self.refresh_pool(system_state, pool_id, entry, departed, epoch);
    self.reward_history.capture_retiring_pool(
        system_state.pool_exchange_rates(&pool_id), pool_id, epoch,
    );
    let rate = &self.pool_rates[&pool_id];
    self.fun_custody.retire_position(system_state, &pool_id, rate, ctx);
    self.blast_custody.retire_position(system_state, &pool_id, rate, ctx);
    self.validators.remove(pool_id);
    self.pool_rates.remove(&pool_id);
    let history = &mut self.reward_history;
    if (history.rates.contains(&pool_id)) {
        history.rates.remove(&pool_id);
    };
    if (history.gaps.contains(&pool_id)) {
        history.gaps.remove(&pool_id);
    };
}

/// Brings both ledgers to the current epoch, then settles fun yield and exit liquidity.
fun refresh(self: &mut Vault, system_state: &mut SuiSystemState, ctx: &mut TxContext) {
    self.refresh_pools(system_state, ctx);
    self.settle_ledgers(system_state, ctx);
}

/// Settle against the revalued positions and any proceeds recovered from a departed pool.
///
/// The standby funds the buffer first, because conversions need it. Later surplus repays every such
/// draw before anything is swept, in this settlement or a later one: the rewards that replace it can
/// stay hidden while a pool has no current rate or a departed pool's receipt is unsettled.
///
/// A funSUI shortfall does not abort here. Only assets above the funSUI supply and its reserve ever
/// reach blast custody, and blastSUI exits and validator removal must not depend on that ledger.
fun settle_ledgers(self: &mut Vault, system_state: &mut SuiSystemState, ctx: &mut TxContext) {
    self.refill_fun_buffer();
    self.resolve_receipts(system_state, ctx);
    self.repay_fun_standby();
    self.sweep_fun_yield(ctx);
    self.protect_fun_exit_liquidity(system_state, ctx);
}

/// Record departures without attempting a native withdrawal. A validator can rejoin
/// at the same address with a new pool. A missing entry for the old pool identifies
/// that case when another pool has an entry. Safe mode alone proves no departure.
/// A zero entry counts as present for this check, even though it cannot price stake.
fun refresh_pools(self: &mut Vault, system_state: &mut SuiSystemState, ctx: &TxContext) {
    let epoch = ctx.epoch();
    let active = system_state.active_validator_addresses_ref();
    let pools = self.pool_rates.keys();
    let mut entries = pools.map_ref!(|pool_id| system_state.exchange_rate_at(pool_id, epoch));
    let has_some_entry = entries.any!(|entry| entry.is_some());

    pools.do!(|pool_id| {
        let entry = entries.remove(0);
        let validator = system_state.validator_address_by_pool_id(&pool_id);
        let departed = self.pool_rates[&pool_id].is_departed()
            || !active.contains(&validator)
            || (entry.is_none() && has_some_entry);
        self.refresh_pool(system_state, pool_id, entry, departed, epoch);
    });
}

/// Use a departed pool's final rate for accounting only. Sui can record that rate
/// in the same epoch that it deactivates the pool.
fun refresh_pool(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    entry: Option<PoolRate>,
    departed: bool,
    now: u64,
) {
    let mut rate = self.pool_rates[&pool_id];
    let through = if (is_usable_entry(&entry)) {
        rate = entry.destroy_some();
        now
    } else {
        let start = rate.checked_through_epoch();
        let end = start + now.saturating_sub(start).min(constants::rate_lookback_epochs!());
        let mut cursor = end;
        // Finds the validator once: each native lookup scans the whole active set.
        let rates = system_state.pool_exchange_rates(&pool_id);
        while (cursor > start) {
            if (cursor < now) {
                let previous = rates.rate_entry(cursor);
                if (is_usable_entry(&previous)) {
                    rate = previous.destroy_some();
                    break
                };
            };
            cursor = cursor - 1;
        };
        end
    };
    rate.record_refresh(through, departed);
    *&mut self.pool_rates[&pool_id] = rate;
    self.fun_custody.revalue(&pool_id, rate);
    self.blast_custody.revalue(&pool_id, rate);
}

/// Books the rewards that departed pools' pending principal hides. Runs before the sweep, so fun
/// rewards beyond the buffer reach blastSUI in the same settlement.
fun settle_departed_receipts(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    ctx: &mut TxContext,
) {
    self.pool_rates.keys().do!(|pool_id| {
        if (self.pool_rates[&pool_id].is_departed()) {
            self.fun_custody.realize_every_pending(system_state, &pool_id, ctx);
            self.blast_custody.realize_every_pending(system_state, &pool_id, ctx);
        };
    });
}

/// Budget conversions only after all existing positions have been revalued.
fun resolve_receipts(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    ctx: &mut TxContext,
) {
    let blast_supply = self.treasury_cap<BLAST_SUI>().total_supply();
    self.pool_rates.keys().do!(|pool_id| {
        let rate = self.pool_rates[&pool_id];
        if (rate.is_live_at(ctx.epoch())) {
            self.blast_custody.activate_pending(
                system_state,
                &pool_id,
                rate,
                blast_supply,
                &mut self.blast_reserve,
                ctx,
            );
            self.resolve_fun_receipts(system_state, pool_id, ctx);
        };
    });
}

/// Resolves a pool's arrived fun receipts oldest-first while preserving the exit buffer.
///
/// The pending-position cap bounds the loop. It stops at the first retained
/// receipt because later receipts activate no earlier.
fun resolve_fun_receipts(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    pool_id: ID,
    ctx: &mut TxContext,
) {
    let epoch = ctx.epoch();
    let rate = self.pool_rates[&pool_id];
    let loss_bound = math::conversion_loss_bound_up(rate.sui(), rate.pool_tokens());

    loop {
        let fun_activation_epoch = self.fun_custody.oldest_pending_activation_epoch(&pool_id);
        if (fun_activation_epoch.is_none() || *fun_activation_epoch.borrow() > epoch) {
            break
        };
        let activation_epoch = *fun_activation_epoch.borrow();
        let buffer = self.fun_backing_buffer();
        if (
            rate.limits_conversion_loss()
                && buffer >= loss_bound
                && buffer - loss_bound > constants::fun_exit_low_water_mist!()
        ) {
            self.fun_custody.activate_oldest_pending(system_state, &pool_id, rate, ctx);
        } else if (activation_epoch < epoch) {
            // Withdrawing during the activation epoch forfeits that epoch's
            // reward. Withdrawing during safe mode can also forfeit deferred
            // rewards. Recover only after a full epoch with a current rate.
            self.fun_custody.realize_oldest_pending(system_state, &pool_id, ctx);
        } else break;
    };
}

/// Adds an instant deposit to this epoch's total and enforces the limit on it.
///
/// The limit is a share of the backing without this epoch's instant deposits, so they cannot
/// raise their own limit.
fun count_instant_deposit(self: &mut Vault, amount: u64, limit_bps: u64, epoch: u64) {
    if (self.instant_epoch != epoch) {
        self.instant_epoch = epoch;
        self.instant_epoch_sui = 0;
    };
    let limit = self
        .blast_custody
        .assets()
        .saturating_sub(self.instant_epoch_sui)
        .mul_div(limit_bps, constants::basis_points_denominator!());
    let total = self.instant_epoch_sui + amount;
    assert!(total <= limit, blast_sui::errors::instant_deposit_limit_exceeded!());

    self.instant_epoch_sui = total;
}

/// Estimates the credit blastSUI receives at the next epoch change from stake already earning.
///
/// Applies the recorded growth and the multiplier to all earning stake of both ledgers, because
/// funSUI yield reaches blast custody too. The funSUI rounding reserve may keep part of the
/// yield, which only makes the estimate higher.
fun expected_posting(self: &Vault, growth: u64, multiplier_bps: u64, epoch: u64): u64 {
    let earning_sui = self.fun_custody.earning_sui(&self.pool_rates, epoch)
        + self.blast_custody.earning_sui(&self.pool_rates, epoch);

    math::expected_posting_up(earning_sui, growth, multiplier_bps)
}

/// Records the largest posting of up to `max_epochs` unrecorded epochs: first those after the
/// record, then those the lookback needs before it.
///
/// Native rate tables keep this history for every pool, so it predates the vault and a missed
/// call loses nothing. An epoch's entries are final once it starts, so neither the caller, the
/// batch size nor changes in deposits or supply can move the values. A newly listed pool counts
/// in every epoch recorded from then on. Recorded epochs are never read again, so a removed pool
/// keeps its postings when the lookback grows. Recording starts over at the oldest epoch of the
/// lookback only when it stopped before it.
fun record_postings(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    max_epochs: u64,
    epoch: u64,
) {
    if (max_epochs == 0) return;

    let oldest = self.oldest_lookback_epoch(epoch);
    let history = &mut self.reward_history;
    if (history.checked_through_epoch + 1 < oldest) {
        // Measuring across skipped epochs would add their postings together.
        history.rates = vec_map::empty();
        history.postings = vector[];
        history.from_epoch = oldest;
        history.checked_through_epoch = oldest - 1;
    };
    let next = history.checked_through_epoch + 1;
    let newer = max_epochs.min((epoch + 1).saturating_sub(next));
    let older = (max_epochs - newer).min(history.from_epoch.saturating_sub(oldest));
    if (newer + older == 0) return;

    if (newer > 0) self.record_newer(system_state, next, newer, epoch);
    if (older > 0 && self.reward_history.checked_through_epoch == epoch) {
        self.record_older(system_state, older);
    };

    let history = &self.reward_history;
    events::reward_growth_recorded(
        history.from_epoch,
        history.checked_through_epoch,
        history.largest_growth(oldest).destroy_or!(0),
    );
}

/// Extends the record by the `count` epochs from `next` and drops what no lookback can need.
fun record_newer(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    next: u64,
    count: u64,
    epoch: u64,
) {
    let known = self.reward_history.rates;
    let (growths, latest) = self.read_growths(system_state, next, count, known);
    if (growths.is_empty()) return;

    let history = &mut self.reward_history;
    history.checked_through_epoch = next + count - 1;
    history.rates = latest;
    let kept = epoch.saturating_sub(constants::max_reward_lookback_epochs!() - 1);
    history.postings = history.postings.filter!(|posting| posting.epoch >= kept);
    history.from_epoch = history.from_epoch.max(kept);
    growths.length().do!(|i| growths[i].do!(|growth| history.add_posting(next + i, growth)));
}

/// Extends the record by the `count` epochs before it, for a longer lookback.
fun record_older(self: &mut Vault, system_state: &mut SuiSystemState, count: u64) {
    let first = self.reward_history.from_epoch - count;
    let (mut growths, _) = self.read_growths(system_state, first, count, vec_map::empty());
    if (growths.is_empty()) return;

    let history = &mut self.reward_history;
    history.from_epoch = first;
    // Latest first, so that each posting only meets the ones after it.
    while (!growths.is_empty()) {
        growths.pop_back().do!(|growth| {
            history.add_older_posting(first + growths.length(), growth)
        });
    };
}

/// Reads the largest growth any listed pool posted at each of the `count` epochs from `first`,
/// and each pool's latest usable rate through the last one.
///
/// A pool's first posting is measured against its rate in `known`, or else its last usable rate
/// before `first`. Rewards held back by safe mode post together, so a gap between two entries
/// counts as one posting, also when `first` falls inside the gap.
///
/// An empty vector signals a search still in progress. Keep the gap evidence but commit
/// no part of this batch until every posting has a known base or the search reached genesis.
fun read_growths(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    first: u64,
    count: u64,
    known: VecMap<ID, PoolRate>,
): (vector<Option<u64>>, VecMap<ID, PoolRate>) {
    let mut growths = vector::tabulate!(count, |i| self.reward_history.retired_peaks.try_get(&(first + i)));
    let mut latest = vec_map::empty();
    let mut complete = true;
    self.pool_rates.keys().do!(|pool_id| {
        let rates = system_state.pool_exchange_rates(&pool_id);
        let mut earlier = known.try_get(&pool_id);
        count.do!(|i| {
            rates.usable_rate_entry(first + i).do!(|later| {
                if (earlier.is_none()) {
                    let (base, resolved) = self.reward_history.find_base(rates, pool_id, first);
                    earlier = base;
                    if (!resolved) complete = false;
                };
                earlier.do_ref!(|rate| {
                    let growth = math::reward_growth_up(
                        rate.sui(),
                        rate.pool_tokens(),
                        later.sui(),
                        later.pool_tokens(),
                    );
                    let slot = &mut growths[i];
                    *slot = option::some(growth.max((*slot).destroy_or!(0)));
                });
                earlier = option::some(later);
            });
        });
        earlier.do!(|rate| latest.insert(pool_id, rate));
    });

    if (!complete) return (vector[], vec_map::empty());

    (growths, latest)
}

/// Capture missing postings before deleting a pool. Keep only the maximum for each epoch, with
/// no validator ID or stake. At most 90 epochs and 32 more for a baseline are read from one pool.
/// Never block an exit on a missing baseline. If earlier entries exist outside the scan and the
/// keeper has no baseline, instant issuance waits until that posting leaves the selected window.
fun capture_retiring_pool(
    self: &mut RewardHistory,
    rates: &Table<u64, PoolTokenExchangeRate>,
    pool_id: ID,
    now: u64,
) {
    let first = now.saturating_sub(constants::max_reward_lookback_epochs!() - 1).max(1);
    self.retired_peaks.keys().do!(|epoch| {
        if (epoch < first) { self.retired_peaks.remove(&epoch); };
    });
    // A restart after a missed short window can be followed by a longer lookback.
    // Keep the already recorded peaks too, since the pool cannot be read again.
    self.postings.do!(|posting| {
        if (posting.epoch >= first) self.save_retired_peak(posting.epoch, posting.growth);
    });
    if (self.from_epoch <= first && self.checked_through_epoch == now) return;

    let start = first.saturating_sub(constants::rate_lookback_epochs!());
    let mut earlier = option::none<PoolRate>();
    let mut seen = 0;
    let mut missing = 0;
    start.range_do!(now + 1, |epoch| {
        let entry = rates.rate_entry(epoch);
        if (entry.is_some()) seen = seen + 1;
        if (is_usable_entry(&entry)) {
            let later = entry.destroy_some();
            if (epoch >= first && (epoch < self.from_epoch || epoch > self.checked_through_epoch)) {
                if (
                    earlier.is_none() && epoch > self.checked_through_epoch
                        && self.checked_through_epoch + 1 >= start
                ) {
                    earlier = self.rates.try_get(&pool_id);
                };
                if (earlier.is_some()) {
                    let rate = earlier.destroy_some();
                    let growth = math::reward_growth_up(
                        rate.sui(), rate.pool_tokens(), later.sui(), later.pool_tokens(),
                    );
                    self.save_retired_peak(epoch, growth);
                } else missing = epoch;
            };
            earlier = option::some(later);
        };
    });
    // If every table entry was seen, the first usable rate is a baseline, not a posting.
    if (seen < rates.length()) self.unverified_epoch = self.unverified_epoch.max(missing);
}

/// One value per epoch, independent of how many pools leave.
fun save_retired_peak(self: &mut RewardHistory, epoch: u64, growth: u64) {
    if (self.retired_peaks.contains(&epoch)) {
        let peak = &mut self.retired_peaks[&epoch];
        *peak = growth.max(*peak);
    } else self.retired_peaks.insert(epoch, growth);
}

/// Returns the largest recorded growth, once every epoch of the lookback is recorded.
fun recorded_reward_growth(self: &Vault, epoch: u64): u64 {
    let history = &self.reward_history;
    let oldest = self.oldest_lookback_epoch(epoch);
    let largest = history.largest_growth(oldest);
    assert!(
        history.from_epoch <= oldest
            && history.unverified_epoch < oldest
            && history.checked_through_epoch == epoch
            && largest.is_some(),
        blast_sui::errors::missing_reward_history!(),
    );

    largest.destroy_some()
}

/// The first epoch of the applied lookback. Epoch zero has no earlier entry to measure against.
fun oldest_lookback_epoch(self: &Vault, epoch: u64): u64 {
    epoch.saturating_sub(self.instant_terms.value().reward_lookback_epochs - 1).max(1)
}

/// Appends the next posting and drops the earlier ones it reaches, which no lookback ending at
/// or after `epoch` can need again. Growth therefore always falls from one posting to the next.
fun add_posting(self: &mut RewardHistory, epoch: u64, growth: u64) {
    while (!self.postings.is_empty() && self.postings[self.postings.length() - 1].growth <= growth) {
        self.postings.pop_back();
    };
    self.postings.push_back(RewardPosting { epoch, growth });
}

/// Puts a posting from before the record in front, unless a later one already reaches it.
fun add_older_posting(self: &mut RewardHistory, epoch: u64, growth: u64) {
    if (self.postings.is_empty() || self.postings[0].growth < growth) {
        self.postings.insert(RewardPosting { epoch, growth }, 0);
    };
}

/// The largest growth posted since `oldest`, or none if no posting was seen. Growth falls along
/// `postings`, so it is the first one in range. Taking the largest over pools and epochs stops
/// one validator from hiding its rewards with a temporary commission.
fun largest_growth(self: &RewardHistory, oldest: u64): Option<u64> {
    self.postings.find_index!(|posting| posting.epoch >= oldest).map!(|i| self.postings[i].growth)
}

/// Returns the pool's raw exchange-rate entry for `epoch`, if the table has one.
fun exchange_rate_at(
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    epoch: u64,
): Option<PoolRate> {
    system_state.pool_exchange_rates(pool_id).rate_entry(epoch)
}

/// Reads one raw entry of a pool's exchange-rate table, if present.
fun rate_entry(rates: &Table<u64, PoolTokenExchangeRate>, epoch: u64): Option<PoolRate> {
    if (!rates.contains(epoch)) return option::none();

    let rate = &rates[epoch];

    option::some(custody::new_rate(epoch, rate.sui_amount(), rate.pool_token_amount()))
}

/// Reads one raw entry that can value stake.
fun usable_rate_entry(
    rates: &Table<u64, PoolTokenExchangeRate>,
    epoch: u64,
): Option<PoolRate> {
    rates.rate_entry(epoch).filter!(|rate| math::is_usable_rate(rate.sui(), rate.pool_tokens()))
}

/// Search at most 32 new epochs per call. Native entries are final, so it is safe to
/// skip a range already checked for this pool. A new pool can have no earlier rate at all.
fun find_base(
    self: &mut RewardHistory,
    rates: &Table<u64, PoolTokenExchangeRate>,
    pool_id: ID,
    first: u64,
): (Option<PoolRate>, bool) {
    let gap = self.gaps.try_get(&pool_id);
    let mut cursor = first;
    let mut remaining = constants::rate_lookback_epochs!();
    while (cursor > 0 && remaining > 0) {
        gap.do_ref!(|range| {
            if (cursor > range.start && cursor <= range.end) cursor = range.start;
        });
        // Only unfinished searches are saved, so a saved start is always positive.
        cursor = cursor - 1;
        let rate = rates.usable_rate_entry(cursor);
        if (rate.is_some()) return (rate, true);
        remaining = remaining - 1;
    };

    if (cursor > 0) {
        if (gap.is_some()) { self.gaps.remove(&pool_id); };
        self.gaps.insert(pool_id, RateGap { start: cursor, end: first });
    };
    (option::none(), cursor == 0)
}

/// Whether an entry can value stake. An entry with a zero component counts as missing for
/// pricing, exactly like a safe-mode epoch: the vault keeps its cached rate rather than
/// valuing stake at one MIST per pool token.
fun is_usable_entry(entry: &Option<PoolRate>): bool {
    entry.is_some_and!(|rate| math::is_usable_rate(rate.sui(), rate.pool_tokens()))
}

/// Moves fun assets above the funSUI supply, the rounding reserve and what the standby is still owed
/// into blast custody.
///
/// Liquid SUI above the reserve moves first, so the reserve stays liquid. The remainder moves
/// as active pool tokens, position by position in list order, each worth at most the surplus
/// at that pool's cached rate. The surplus is recomputed after every move: flooring can only
/// leave fun custody at or above the supply plus reserve, whereas decrementing by the moved
/// value could over-sweep. Retained yield is what replenishes the reserve; fun principal never
/// moves.
///
/// Moves nothing while the rate search of a pool with active fun stake is unfinished, because the
/// surplus could be overstated. It does not abort, so `sync` can keep advancing the search.
fun sweep_fun_yield(self: &mut Vault, ctx: &mut TxContext) {
    if (!self.has_fun_rates(ctx.epoch())) return;

    let reserve = constants::fun_rounding_reserve_mist!();
    let retained = self.fun_retained();
    let assets = self.fun_custody.assets();
    if (assets <= retained) return;

    let liquid_sui = (assets - retained).min(
        self.fun_custody.liquid_sui().saturating_sub(reserve),
    );
    if (liquid_sui > 0) {
        self.fun_custody.transfer_liquid(&mut self.blast_custody, liquid_sui);
    };

    let mut active_sui = 0;
    self.pool_rates.keys().do!(|pool_id| {
        active_sui = active_sui + self.sweep_pool_yield(pool_id, retained, ctx);
    });

    if (liquid_sui + active_sui > 0) {
        events::fun_yield_swept(liquid_sui, active_sui, self.custody());
    };
}

/// Moves one pool's active tokens worth at most the live surplus; returns their value.
fun sweep_pool_yield(self: &mut Vault, pool_id: ID, retained: u64, ctx: &mut TxContext): u64 {
    let rate = self.pool_rates[&pool_id];
    let held = self.fun_custody.active_pool_tokens(&pool_id);
    let pool_tokens = math::sweepable_tokens(
        held, self.fun_custody.assets().saturating_sub(retained), rate.sui(), rate.pool_tokens(),
    );
    if (pool_tokens == 0) return 0;

    let before = self.fun_custody.assets();
    self
        .fun_custody
        .transfer_active_tokens(&mut self.blast_custody, &pool_id, pool_tokens, rate, ctx);

    before - self.fun_custody.assets()
}

/// Delegates both ledgers' idle SUI across live pools with a current rate.
///
/// Fun custody keeps the rounding reserve liquid; blast custody stakes
/// everything. Safe mode can temporarily leave new SUI liquid; the next normal
/// sync delegates it.
fun stake_idle(self: &mut Vault, system_state: &mut SuiSystemState, ctx: &mut TxContext) {
    self
        .fun_custody
        .stake_idle(
            system_state,
            &self.pool_rates,
            constants::fun_rounding_reserve_mist!(),
            ctx,
        );
    self.blast_custody.stake_idle(system_state, &self.pool_rates, 0, ctx);
}

/// Restore only the missing backing and rounding buffer.
fun refill_fun_buffer(self: &mut Vault) {
    let gap = self.fun_buffer_target().saturating_sub(self.fun_custody.assets());
    self.draw_fun_standby(gap);
}

/// Moves up to `amount` from the standby into fun custody and records it as owed.
fun draw_fun_standby(self: &mut Vault, amount: u64) {
    let draw = amount.min(self.fun_standby.value());
    if (draw == 0) return;

    self.fun_custody.deposit(self.fun_standby.split(draw));
    self.fun_standby_owed = self.fun_standby_owed + draw;
}

/// Covers what a permissionless recovery took from funSUI backing, then requires the shortfall to be
/// no deeper than `limit`. It draws no more than that. The next settlement tops up the buffer.
fun restore_fun_shortfall(self: &mut Vault, limit: u64) {
    let loss = self.fun_shortfall().saturating_sub(limit);
    self.draw_fun_standby(loss);
    self.assert_fun_shortfall_within(limit);
}

/// Closes a funSUI shortfall left after an admin removal, from the standby and then the blast
/// conversion reserve. Never aborts, so low reserves cannot block a removal.
///
/// The target is one MIST above the low-water mark. Less would let the next refresh unwind stake and
/// reopen the gap. More could later be swept to blastSUI as yield.
fun cover_fun_shortfall(self: &mut Vault) {
    if (self.fun_shortfall() == 0) return;

    let supply = self.treasury_cap<FUN_SUI>().total_supply();
    let target = supply + constants::fun_exit_low_water_mist!() + 1;
    let missing = target - self.fun_custody.assets();
    self.draw_fun_standby(missing);

    let missing = target - self.fun_custody.assets();
    let draw = missing.min(self.blast_reserve.value());
    if (draw > 0) self.fun_custody.deposit(self.blast_reserve.split(draw));
}

/// Repays the standby from fun assets above the buffer target, so a draw never becomes sweepable
/// yield. Only liquid SUI moves, which needs no native withdrawal. The sweep leaves the rest alone.
fun repay_fun_standby(self: &mut Vault) {
    let surplus = self.fun_custody.assets().saturating_sub(self.fun_buffer_target());
    let repaid = self.fun_standby_owed.min(surplus).min(self.fun_custody.liquid_sui());
    if (repaid == 0) return;

    self.fun_standby.join(self.fun_custody.take_liquid(repaid));
    self.fun_standby_owed = self.fun_standby_owed - repaid;
}

/// Assets that price new blastSUI shares: blast custody plus the fun yield that a sweep left behind.
///
/// Rounding leaves up to about one pool token per position. A later sweep pays it to every share, so
/// new shares pay for it too. Redemptions price on blast custody alone, which never pays it early.
fun share_assets(self: &Vault): u64 {
    self.blast_custody.assets() + self.fun_custody.assets().saturating_sub(self.fun_retained())
}

/// Fun assets that no sweep takes: the buffer target and what the standby is still owed.
fun fun_retained(self: &Vault): u64 {
    self.fun_buffer_target() + self.fun_standby_owed
}

/// The funSUI supply plus the rounding reserve.
fun fun_buffer_target(self: &Vault): u64 {
    self.treasury_cap<FUN_SUI>().total_supply() + constants::fun_rounding_reserve_mist!()
}

/// Unwinds fun stake before another native rounding loss could consume its 1:1 backing.
///
/// Leaves the stake alone once backing is already below the supply. The unwind's own rounding could
/// deepen that shortfall, while the stake's rewards can close it.
fun protect_fun_exit_liquidity(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    ctx: &mut TxContext,
) {
    self.refill_fun_buffer();
    let fun_supply = self.treasury_cap<FUN_SUI>().total_supply();
    if (fun_supply == 0 || !self.fun_custody.has_active_stake()) return;
    let assets = self.fun_custody.assets();
    if (assets < fun_supply || assets - fun_supply > constants::fun_exit_low_water_mist!()) return;

    // A departed pool can require an isolated native redemption. Never
    // invoke that redemption from a global low-water refresh.
    self.fun_custody.unwind_current(system_state, &self.pool_rates, ctx);
}

fun assert_accepted(self: &Vault, pool_id: &ID) {
    assert!(self.validators.contains(pool_id), blast_sui::errors::validator_not_accepted!());
}

/// Membership persists until retirement, but deposits stop at confirmed departure.
fun assert_deposit_pool(self: &Vault, pool_id: &ID) {
    self.assert_accepted(pool_id);
    assert!(!self.pool_rates[pool_id].is_departed(), blast_sui::errors::validator_not_accepted!());
}

/// Requires a listed pool that has departed.
fun assert_departed(
    self: &Vault,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    ctx: &TxContext,
) {
    self.assert_accepted(pool_id);
    assert!(
        self.has_departed(system_state, pool_id, ctx.epoch()),
        blast_sui::errors::validator_still_active!(),
    );
}

/// Whether refresh marked a listed pool as departed, or the active set or the rate tables show its
/// departure now. A missing rate alone proves nothing, because safe mode hides all.
fun has_departed(
    self: &Vault,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    epoch: u64,
): bool {
    let validator = system_state.validator_address_by_pool_id(pool_id);

    self.pool_rates[pool_id].is_departed()
        || !system_state.active_validator_addresses_ref().contains(&validator)
        || (system_state.exchange_rate_at(pool_id, epoch).is_none()
            && self.pool_rates.keys().any!(|id| system_state.exchange_rate_at(id, epoch).is_some()))
}

/// Pending principal can hide rewards earned after activation on either ledger.
fun has_pending_before(self: &Vault, pool_id: &ID, epoch: u64): bool {
    self.blast_custody.has_pending_before(pool_id, epoch)
        || self.fun_custody.has_pending_before(pool_id, epoch)
}

/// A completed search bounds rewards by the latest usable rate, even in safe mode.
/// Until then, only pools without active stake or potentially earned rewards are safe. A departed
/// pool's receipts are already settled, so only its active stake waits for the search.
fun has_redemption_rates(self: &Vault, epoch: u64): bool {
    self.pool_rates.keys().all!(|id| {
        let rate = self.pool_rates[id];
        if (rate.checked_through_epoch() == epoch) {
            !self.has_pending_before(id, rate.epoch())
        } else {
            self.blast_custody.active_pool_tokens(id) == 0
                && self.fun_custody.active_pool_tokens(id) == 0
                && !self.has_pending_before(id, epoch)
        }
    })
}

/// A departed pool earns no more rewards. Its final rate prices active tokens once
/// the search is complete. Pending stake is booked at principal, so an earlier
/// activation could hide rewards and over-mint shares until retirement.
fun has_claim_rates(self: &Vault, epoch: u64): bool {
    self.pool_rates.keys().all!(|id| {
        let rate = self.pool_rates[id];
        if (rate.is_departed()) {
            rate.checked_through_epoch() == epoch
                && !self.has_pending_before(id, rate.epoch())
        } else {
            rate.epoch() == epoch
        }
    })
}

/// Whether the rate search of every pool that holds active fun stake has reached `epoch`. Until
/// then a later rate could be lower than the one that values this stake.
fun has_fun_rates(self: &Vault, epoch: u64): bool {
    self.pool_rates.keys().all!(|id| {
        self.pool_rates[id].checked_through_epoch() == epoch
            || self.fun_custody.active_pool_tokens(id) == 0
    })
}

/// How far fun custody's conservative assets fall short of the exact 1:1 funSUI claim.
fun fun_shortfall(self: &Vault): u64 {
    self.treasury_cap<FUN_SUI>().total_supply().saturating_sub(self.fun_custody.assets())
}

/// Guards funSUI mints and redemptions, whose backing check relies on these rates.
fun assert_fun_rates(self: &Vault, epoch: u64) {
    assert!(self.has_fun_rates(epoch), blast_sui::errors::stale_exchange_rate!());
}

/// Guards funSUI mints and redemptions, which create or pay that claim.
fun assert_fun_backed(self: &Vault) {
    self.assert_fun_shortfall_within(0);
}

/// Guards permissionless recovery with the shortfall before it. Rounding in withdrawals that a
/// caller repeats can then neither cause a shortfall nor deepen one, and recovery that loses
/// nothing stays open during one. `top_up_fun_reserve` covers a loss of a few MIST.
fun assert_fun_shortfall_within(self: &Vault, limit: u64) {
    assert!(self.fun_shortfall() <= limit, blast_sui::errors::fun_backing_below_supply!());
}

fun fun_backing_buffer(self: &Vault): u64 {
    self.fun_custody
        .assets()
        .saturating_sub(self.treasury_cap<FUN_SUI>().total_supply())
}

fun custody(self: &Vault): events::VaultCustody {
    let pools = self.pool_rates.keys().map!(|pool_id| {
        let rate = self.pool_rates[&pool_id];

        events::pool_snapshot(
            pool_id,
            events::exchange_rate(rate.epoch(), rate.sui(), rate.pool_tokens()),
            self.fun_custody.position_custody(&pool_id),
            self.blast_custody.position_custody(&pool_id),
        )
    });

    events::vault_custody(
        self.fun_custody.liquid_sui(),
        self.blast_custody.liquid_sui(),
        self.fun_standby.value(),
        self.blast_reserve.value(),
        pools,
        self.treasury_cap<FUN_SUI>().total_supply(),
        self.treasury_cap<BLAST_SUI>().total_supply(),
    )
}

// === Test-Only Functions ===

#[test_only]
public fun fun_supply_for_testing(self: &Vault): u64 {
    self.treasury_cap<FUN_SUI>().total_supply()
}

#[test_only]
public fun blast_supply_for_testing(self: &Vault): u64 {
    self.treasury_cap<BLAST_SUI>().total_supply()
}

#[test_only]
public fun custody_for_testing(self: &Vault): events::VaultCustody {
    self.custody()
}

#[test_only]
public fun fun_assets_for_testing(self: &Vault): u64 {
    self.fun_custody.assets()
}

#[test_only]
public fun blast_assets_for_testing(self: &Vault): u64 {
    self.blast_custody.assets()
}

#[test_only]
public fun fun_custody_for_testing(self: &Vault): events::LedgerTotals {
    self.custody().fun_totals()
}

#[test_only]
public fun blast_custody_for_testing(self: &Vault): events::LedgerTotals {
    self.custody().blast_totals()
}

#[test_only]
/// The first admitted pool.
public fun pool_id_for_testing(self: &Vault): ID {
    self.pool_rates.keys()[0]
}

#[test_only]
/// The first admitted pool's applied rate, or zero with no pool.
public fun exchange_rate_for_testing(self: &Vault): events::ExchangeRate {
    let (_, _, rate, _, _) = self.custody().vault_custody_fields();

    rate
}

#[test_only]
public fun pools_for_testing(self: &Vault): vector<ID> {
    self.pool_rates.keys()
}

#[test_only]
public fun validators_for_testing(self: &Vault): &DelayedSet<ValidatorKey, ID> {
    &self.validators
}

#[test_only]
public fun instant_terms_for_testing(
    fee_bps: u64,
    epoch_limit_bps: u64,
    reward_multiplier_bps: u64,
    reward_lookback_epochs: u64,
): BlastSuiInstantTerms {
    BlastSuiInstantTerms { fee_bps, epoch_limit_bps, reward_multiplier_bps, reward_lookback_epochs }
}

#[test_only]
public fun applied_instant_terms_for_testing(self: &Vault): BlastSuiInstantTerms {
    self.instant_terms.value()
}

#[test_only]
public fun recorded_reward_growth_for_testing(self: &Vault, epoch: u64): u64 {
    self.recorded_reward_growth(epoch)
}

#[test_only]
public fun reward_postings_kept_for_testing(self: &Vault): u64 {
    self.reward_history.postings.length()
}

/// Feeds one growth per epoch, from epoch one, and returns the largest one since each epoch.
#[test_only]
public fun largest_growths_for_testing(growths: vector<u64>): vector<u64> {
    let mut history = RewardHistory {
        from_epoch: 1,
        checked_through_epoch: 0,
        rates: vec_map::empty(),
        gaps: vec_map::empty(),
        postings: vector[],
        retired_peaks: vec_map::empty(),
        unverified_epoch: 0,
    };
    growths.length().do!(|i| history.add_posting(i + 1, growths[i]));
    let largest = vector::tabulate!(
        growths.length(),
        |i| history.largest_growth(i + 1).destroy_some(),
    );
    let RewardHistory { .. } = history;

    largest
}

#[test_only]
public fun redeem_fee_bps_for_testing(self: &Vault): u64 {
    self.redeem_fee.value()
}

#[test_only]
public fun redeem_fee_delay_ms_for_testing(self: &Vault): u64 {
    self.redeem_fee.delay_ms()
}

#[test_only]
public fun has_capability_for_testing<Capability: key + store>(self: &Vault): bool {
    self.id.has_dynamic_object_field_with_type<_, Capability>(CapabilityKey<Capability>())
}

#[test_only]
/// Simulates a native loss beyond every buffer to prove the vault fails closed.
public fun simulate_native_loss_for_testing(self: &mut Vault, amount: u64) {
    self.fun_custody.transfer_liquid(&mut self.blast_custody, amount);
}

#[test_only]
/// Simulates cumulative native rounding loss without thousands of test transactions.
public fun consume_fun_buffer_for_testing(self: &mut Vault, amount: u64) {
    assert!(amount <= self.fun_backing_buffer());
    self.fun_custody.transfer_liquid(&mut self.blast_custody, amount);
    self.assert_fun_backed();
}

#[test_only]
/// Simulates swept blast yield split across a new pending stake and liquid residue.
public fun add_blast_layers_for_testing(
    self: &mut Vault,
    system_state: &mut SuiSystemState,
    pending_in: Coin<SUI>,
    liquid_in: Coin<SUI>,
    ctx: &mut TxContext,
) {
    self.blast_custody.deposit(pending_in.into_balance());
    self.blast_custody.stake_idle(system_state, &self.pool_rates, 0, ctx);
    self.blast_custody.deposit(liquid_in.into_balance());
}

// === Imports ===

use blast_admin::{
    blast_acl::AdminWitness,
    delayed::{Self, Delayed},
    delayed_set::{Self, DelayedSet},
    package_admin::{PackageAdmin, UnpauseAdmin},
    package_version::PackageVersion,
};

use blast_sui::{
    blast_sui::BLAST_SUI,
    blast_sui_domain::{
        CancelAdmin,
        EmergencyRemovalAdmin,
        FeeAdmin,
        MetadataAdmin,
        ValidatorAdmin,
    },
    blast_sui_package::{BLAST_SUI_PACKAGE, package_witness},
    constants,
    custody::{Self, Custody, PoolRate},
    deposit_receipt::{Self, BlastSuiDepositReceipt},
    events,
    fun_sui::FUN_SUI,
    math,
    metadata,
};

use std::string::String;

use sui::{
    balance::{Self, Balance},
    clock::Clock,
    coin::{Coin, TreasuryCap},
    coin_registry::{Currency, MetadataCap},
    display_registry::{Display, DisplayCap, DisplayRegistry},
    dynamic_object_field,
    sui::SUI,
    table::Table,
    vec_map::{Self, VecMap},
};

use sui_system::{staking_pool::PoolTokenExchangeRate, sui_system::SuiSystemState};

use fun dynamic_object_field::add as UID.add_dynamic_object_field;

use fun dynamic_object_field::borrow as UID.dynamic_object_field;

use fun dynamic_object_field::borrow_mut as UID.dynamic_object_field_mut;

#[test_only]
use fun dynamic_object_field::exists_with_type as UID.has_dynamic_object_field_with_type;

use fun exchange_rate_at as SuiSystemState.exchange_rate_at;

use fun rate_entry as Table.rate_entry;

use fun usable_rate_entry as Table.usable_rate_entry;
