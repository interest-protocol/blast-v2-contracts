// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `blast_sui::errors` centralizes package abort codes through zero-cost macros. This narrow
// suppression preserves caller-local abort locations and stable package error codes.
#[allow(lint(abort_without_constant))]
/// One ledger of native SUI custody delegated across the vault's admitted staking pools.
///
/// A ledger holds one liquid balance and one position per admitted pool. A position holds up
/// to `max_pending_stakes` pending `StakedSui` receipts — each worth exactly its principal
/// until conversion, ordered by strictly increasing activation epoch because same-epoch
/// requests join — and at most one active `FungibleStakedSui` of that pool. `active_sui` is the
/// floor value of the remaining active tokens at the pool's last applied exchange rate.
/// Native redemption credits the actual payout to liquid SUI and revalues any remaining tokens
/// separately. The vault supplies the rates to both ledgers.
module blast_sui::custody;

// === Public Types ===

/// A pool's last applied exchange rate. A refresh without a usable current entry searches
/// for a later historical rate. `epoch` can trail both the search progress and the transaction.
public struct PoolRate has copy, drop, store {
    epoch: u64,
    checked_through_epoch: u64,
    departed: bool,
    sui: u64,
    pool_tokens: u64,
}

/// One internal native-asset ledger: liquid SUI and a position per admitted pool.
public struct Custody has store {
    liquid_sui: Balance<SUI>,
    positions: VecMap<ID, Position>,
}

/// One ledger's native stake in one pool, with pending and active layers.
public struct Position has store {
    pending_stakes: vector<StakedSui>,
    active_stake: Option<FungibleStakedSui>,
    active_sui: u64,
}

// === Package Functions ===

/// Constructs a pool's applied exchange-rate entry.
public(package) fun new_rate(epoch: u64, sui: u64, pool_tokens: u64): PoolRate {
    PoolRate { epoch, checked_through_epoch: epoch, departed: false, sui, pool_tokens }
}

/// Last epoch checked for newer rewards, including missing entries.
public(package) fun checked_through_epoch(self: &PoolRate): u64 {
    self.checked_through_epoch
}

/// Preserve a confirmed departure if the validator reuses its address.
public(package) fun is_departed(self: &PoolRate): bool {
    self.departed
}

/// Only a live pool with a current rate can take stake or convert pending receipts.
/// A departed pool can have a final entry in its departure epoch.
public(package) fun is_live_at(self: &PoolRate, epoch: u64): bool {
    !self.departed && self.epoch == epoch
}

/// Whether converting one receipt at this rate loses at most `max_conversion_loss_mist`.
public(package) fun limits_conversion_loss(self: &PoolRate): bool {
    math::conversion_loss_bound_up(self.sui, self.pool_tokens)
        <= constants::max_conversion_loss_mist!()
}

/// Recording progress never changes the epoch of the rate itself.
public(package) fun record_refresh(self: &mut PoolRate, through: u64, departed: bool) {
    self.checked_through_epoch = through;
    self.departed = departed;
}

/// Returns the epoch this rate was read at.
public(package) fun epoch(self: &PoolRate): u64 {
    self.epoch
}

/// Returns the rate's SUI component.
public(package) fun sui(self: &PoolRate): u64 {
    self.sui
}

/// Returns the rate's pool-token component.
public(package) fun pool_tokens(self: &PoolRate): u64 {
    self.pool_tokens
}

/// Creates an empty custody ledger.
public(package) fun new(): Custody {
    Custody { liquid_sui: balance::zero(), positions: vec_map::empty() }
}

/// Opens an empty position for a newly admitted pool.
public(package) fun add_position(self: &mut Custody, pool_id: ID) {
    self
        .positions
        .insert(
            pool_id,
            Position { pending_stakes: vector[], active_stake: option::none(), active_sui: 0 },
        );
}

/// Withdraws a pool's whole position into liquid SUI, whatever each receipt's activation
/// epoch, and destroys it.
///
/// Native redemption aborts when the pool cannot pay the last MIST of rewards, and Move cannot
/// catch that. After checking the rate through this epoch, write off a position worth at most the
/// rounding margin. A larger one at a live pool leaves that much unredeemed and writes it off, so
/// removal never waits for those rewards. A departed pool can be drained in parts instead. If the
/// search is incomplete, redeem even a small position at its native value.
public(package) fun retire_position(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    rate: &PoolRate,
    ctx: &mut TxContext,
) {
    self.realize_every_pending(system_state, pool_id, ctx);
    let margin = constants::native_redemption_rounding_margin!();
    if (rate.checked_through_epoch() != ctx.epoch()) {
        self.redeem_all_active(system_state, pool_id, ctx);
    } else if (self.positions[pool_id].active_sui > margin) {
        let keep_sui = if (rate.is_departed()) 0 else margin;
        self.redeem_keeping(system_state, pool_id, std::u64::max_value!(), keep_sui, *rate, ctx);
    };

    let (_, position) = self.positions.remove(pool_id);
    let Position { pending_stakes, active_stake, active_sui: _ } = position;
    pending_stakes.destroy_empty();
    active_stake.destroy!(|dust| transfer::public_transfer(dust, @0x0));
}

/// Settles pending receipts and takes a bounded amount of active stake. A position already
/// within the retirement margin must never need a final native reward claim.
public(package) fun recover_departed(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    max_pool_tokens: u64,
    rate: PoolRate,
    ctx: &mut TxContext,
): bool {
    self.realize_every_pending(system_state, pool_id, ctx);
    let margin = constants::native_redemption_rounding_margin!();
    if (self.positions[pool_id].active_sui > margin) {
        self.redeem_departed_part(system_state, pool_id, max_pool_tokens, rate, ctx);
    };

    self.positions[pool_id].active_sui <= margin
}

/// Moves every pending receipt and up to `pool_tokens` active tokens of a departed pool into
/// liquid SUI, keeping the position.
///
/// A receipt always pays its principal, because the framework caps its reward at what the pool
/// holds. Redeeming active tokens aborts only when they claim more rewards than the pool still
/// has, so the caller can pick a smaller amount and repeat. A partial amount takes at least half
/// of a position worth more than `min_active_stake_mist`.
public(package) fun withdraw_departed(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    pool_tokens: u64,
    rate: PoolRate,
    ctx: &mut TxContext,
) {
    self.realize_every_pending(system_state, pool_id, ctx);
    if (pool_tokens > 0) {
        self.redeem_departed_part(system_state, pool_id, pool_tokens, rate, ctx);
    };
}

/// Adds liquid SUI without changing any position.
public(package) fun deposit(self: &mut Custody, sui: Balance<SUI>) {
    self.liquid_sui.join(sui);
}

/// Conservative backing: liquid plus every position's pending principal and active valuation.
public(package) fun assets(self: &Custody): u64 {
    let mut total = self.liquid_sui.value();
    self.positions.length().do!(|index| {
        let (_, position) = self.positions.get_entry_by_idx(index);
        total = total + position.value();
    });

    total
}

/// Returns liquid SUI held at face value.
public(package) fun liquid_sui(self: &Custody): u64 {
    self.liquid_sui.value()
}

/// Returns the oldest pending receipt's activation epoch in a pool, if any receipt exists.
public(package) fun oldest_pending_activation_epoch(self: &Custody, pool_id: &ID): Option<u64> {
    let position = &self.positions[pool_id];
    if (position.pending_stakes.is_empty()) {
        option::none()
    } else {
        option::some(position.pending_stakes[0].activation_epoch())
    }
}

/// Whether any pending receipt could have earned rewards before this rate.
public(package) fun has_pending_before(self: &Custody, pool_id: &ID, epoch: u64): bool {
    self.oldest_pending_activation_epoch(pool_id).is_some_and!(|activation| *activation < epoch)
}

/// Returns a pool's active fungible pool-token units, or zero when it has no active stake.
public(package) fun active_pool_tokens(self: &Custody, pool_id: &ID): u64 {
    self.positions[pool_id].active_tokens()
}

/// Returns the SUI value of stake that earns a reward in this epoch: active tokens at live
/// pools, plus receipts that have activated but are not converted yet.
public(package) fun earning_sui(
    self: &Custody,
    pool_rates: &VecMap<ID, PoolRate>,
    epoch: u64,
): u64 {
    let mut total = 0;
    self.positions.length().do!(|index| {
        let (pool_id, position) = self.positions.get_entry_by_idx(index);
        if (pool_rates[pool_id].is_live_at(epoch)) {
            total = total + position.active_sui;
            position.pending_stakes.do_ref!(|stake| {
                if (stake.activation_epoch() <= epoch) total = total + stake.amount();
            });
        };
    });

    total
}

/// Whether any position holds active stake.
public(package) fun has_active_stake(self: &Custody): bool {
    let mut has_active = false;
    self.positions.length().do!(|index| {
        let (_, position) = self.positions.get_entry_by_idx(index);
        has_active = has_active || position.active_stake.is_some();
    });

    has_active
}

/// Returns the canonical event snapshot of one pool's position.
public(package) fun position_custody(self: &Custody, pool_id: &ID): events::PositionCustody {
    let position = &self.positions[pool_id];

    events::position_custody(position.pending_sui(), position.active_tokens(), position.active_sui)
}

/// Delegates up to `amount` of liquid SUI above `retain_liquid` to the picked pool and returns
/// how much it delegated.
///
/// Delegates nothing, without aborting, when the stakeable amount is below the native minimum,
/// the pool has no rate for this epoch, a conversion there could lose too much, or its pending
/// slots are full. Only `amount` can move, so a pick never redirects SUI that was already idle.
public(package) fun stake_pick(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    rate: PoolRate,
    amount: u64,
    retain_liquid: u64,
    ctx: &mut TxContext,
): u64 {
    let stakeable = amount.min(self.liquid_sui.value().saturating_sub(retain_liquid));
    if (
        stakeable < constants::native_min_stake_mist!()
            || !self.positions[pool_id].accepts_stake(rate, ctx)
    ) return 0;

    self.stake_position(system_state, pool_id, stakeable, ctx);

    stakeable
}

/// Delegates liquid SUI above `retain_liquid` across the pools that can take it now.
///
/// Eligible pools have a rate for this epoch that limits the conversion loss, and a free pending
/// slot. When an even split gives each at least the native minimum, each takes its share and the
/// last in list order also takes the remainder. Otherwise, all of it goes to the eligible pool
/// with the smallest position, the earliest on a tie. Below the native minimum, or with no
/// eligible pool, it stays liquid — still counted at face value — rather than aborting the calling operation.
public(package) fun stake_idle(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_rates: &VecMap<ID, PoolRate>,
    retain_liquid: u64,
    ctx: &mut TxContext,
) {
    let minimum = constants::native_min_stake_mist!();
    let stakeable = self.liquid_sui.value().saturating_sub(retain_liquid);
    if (stakeable < minimum) return;

    let eligible = self.pools_accepting_stake(pool_rates, ctx);
    if (eligible.is_empty()) return;

    let count = eligible.length();
    let even_share = stakeable / count;
    if (even_share < minimum) {
        let smallest = self.smallest_position(&eligible);
        return self.stake_position(system_state, &smallest, stakeable, ctx)
    };

    count.do!(|index| {
        let share = if (index == count - 1) stakeable - even_share * (count - 1) else even_share;
        self.stake_position(system_state, &eligible[index], share, ctx);
    });
}

/// Resolves blast receipts after repricing. Budget each conversion against
/// the current surplus plus unspent protocol capital. Draw only the actual
/// shortfall, leaving any unused reserve outside the share price. A pool whose
/// conversions could lose more than `max_conversion_loss_mist` never converts.
public(package) fun activate_pending(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    rate: PoolRate,
    supply: u64,
    reserve: &mut Balance<SUI>,
    ctx: &mut TxContext,
) {
    let epoch = ctx.epoch();
    let loss_bound = math::conversion_loss_bound_up(rate.sui(), rate.pool_tokens());
    loop {
        let activation = self.oldest_pending_activation_epoch(pool_id);
        if (activation.is_none() || *activation.borrow() > epoch) break;

        // The conversion reserve must never repair an earlier redemption loss.
        let assets = self.assets();
        if (
            rate.limits_conversion_loss()
                && assets >= supply
                && assets - supply + reserve.value() >= loss_bound
        ) {
            self.activate_oldest_pending(system_state, pool_id, rate, ctx);
            // The receipt converts at its activation rate. If the rate has fallen since, the loss can
            // pass the bound, and the draw stops at the reserve instead of aborting the refresh.
            let draw = supply.saturating_sub(self.assets()).min(reserve.value());
            if (draw > 0) self.deposit(reserve.split(draw));
        } else if (*activation.borrow() < epoch) {
            // Recover principal and rewards without converting after a full epoch.
            self.realize_oldest_pending(system_state, pool_id, ctx);
        } else break;
    }
}

/// Converts only a pool's oldest pending receipt into its active position.
///
/// The oldest receipt must have reached activation. Revalue immediately after joining.
/// Each conversion can cost up to ceil(rate_sui / rate_pool_tokens) MIST.
/// Both callers must budget the loss against available backing before conversion.
public(package) fun activate_oldest_pending(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    rate: PoolRate,
    ctx: &mut TxContext,
) {
    let position = &mut self.positions[pool_id];
    let converted = system_state.convert_to_fungible_staked_sui(
        position.pending_stakes.remove(0),
        ctx,
    );
    position.join_active(converted);
    position.revalue_active(rate);
}

/// Withdraws a pool's oldest pending receipt to liquid SUI, realizing its rewards.
///
/// This recovery path avoids conversion to pool tokens when conversion rounding would
/// consume its buffer. Callers guard on a present receipt.
public(package) fun realize_oldest_pending(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    ctx: &mut TxContext,
) {
    let pending = self.positions[pool_id].pending_stakes.remove(0);
    self.liquid_sui.join(system_state.request_withdraw_stake_non_entry(pending, ctx));
}

/// Withdraws all of a pool's pending receipts into liquid SUI, whatever their activation epoch.
///
/// A receipt always pays its principal, because the framework caps its reward at what the pool holds.
public(package) fun realize_every_pending(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    ctx: &mut TxContext,
) {
    while (!self.positions[pool_id].pending_stakes.is_empty()) {
        self.realize_oldest_pending(system_state, pool_id, ctx);
    };
}

/// Joins externally activated pool tokens and revalues the pool's combined position.
public(package) fun join_active_at_rate(
    self: &mut Custody,
    pool_id: &ID,
    stake: FungibleStakedSui,
    rate: PoolRate,
) {
    self.positions[pool_id].join_active(stake);
    self.revalue(pool_id, rate);
}

/// Revalues a pool's active position at its exchange rate.
public(package) fun revalue(self: &mut Custody, pool_id: &ID, rate: PoolRate) {
    self.positions[pool_id].revalue_active(rate);
}

/// Moves exactly `amount` MIST out of custody in the vault's order, never the caller's.
///
/// Use liquid first, then pending stake by principal, largest first, then active stake by
/// `active_sui`, largest first and current pools before stale ones, the earliest on a tie.
/// Departed positions come last, in the same order.
///
/// Active stake is visited twice. The first visit leaves `min_active_stake_mist` in each position,
/// because a full redemption aborts when the pool is a few MIST short of its last rewards. Only an
/// exit that still falls short takes those remainders. An exit therefore loses at most two native
/// margins per position.
///
/// Departed stake counts in the price, so it must also be able to pay. Its native redemption can
/// abort, so it is reached only when everything else falls short: an exit that the live backing
/// covers never touches it, and one that needs it would otherwise abort anyway.
///
/// The native rounding margin carries headroom above the proven three-MIST bound, so bounded
/// rounding drift in a live system upgrade cannot starve an exact redemption. Sufficiency still
/// assumes pool exchange rates never decrease (the framework accrues rewards only and never
/// slashes principal). If a rate ever decreased, `active_sui` could overstate the position and
/// this function would abort with `insufficient_native_redemption` instead of underpaying
/// remaining holders. A smaller exit can still succeed. A departed pool can be drained in
/// parts. A persistent change to the framework's pricing assumptions would need a new valuation.
public(package) fun withdraw_exact(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    amount: u64,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &mut TxContext,
): Balance<SUI> {
    self.withdraw_from_listed(system_state, amount, pool_rates, ctx);
    self.withdraw_from_departed(system_state, amount, pool_rates, ctx);

    self.take_liquid(amount)
}

/// Moves `gross_sui` less `fee_sui` out of custody, in the order `withdraw_exact` documents. When
/// native rounding takes more than the fee on the way, that loss is deducted instead.
///
/// The loss from listed pools lowers the payout before a departed pool is touched, so an exit that
/// the live backing covers leaves departed stake alone.
public(package) fun withdraw_after_loss(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    gross_sui: u64,
    fee_sui: u64,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &mut TxContext,
): Balance<SUI> {
    let before = self.assets();
    let quoted_sui = gross_sui - fee_sui;

    self.withdraw_from_listed(system_state, quoted_sui, pool_rates, ctx);
    let funded_sui = quoted_sui.min(gross_sui.saturating_sub(before.saturating_sub(self.assets())));
    self.withdraw_from_departed(system_state, funded_sui, pool_rates, ctx);
    // Departed stake can pay more than it was booked at, but only `funded_sui` is liquid.
    let net_sui = funded_sui.min(gross_sui.saturating_sub(before.saturating_sub(self.assets())));

    self.take_liquid(net_sui)
}

/// Protective unwind: redeem active stake only at live pools with current rates.
///
/// Leaves `min_active_stake_mist` in each position. A full redemption could abort for want of the
/// pool's last rewards, and this runs inside every refresh.
///
/// Withdrawing a receipt during its activation epoch forfeits that epoch's reward without
/// adding backing, because pending stake already counts at principal. So this realizes only
/// receipts that activated before this epoch and leaves the rest for a later refresh.
public(package) fun unwind_current(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &mut TxContext,
) {
    self.positions.keys().do!(|pool_id| {
        if (pool_rates[&pool_id].is_live_at(ctx.epoch())) {
            while (self.has_pending_before(&pool_id, ctx.epoch())) {
                self.realize_oldest_pending(system_state, &pool_id, ctx);
            };
            self.redeem_keeping(
                system_state,
                &pool_id,
                std::u64::max_value!(),
                constants::min_active_stake_mist!(),
                pool_rates[&pool_id],
                ctx,
            );
        };
    });
}

/// Splits funded SUI, or aborts when native redemption returned too little.
public(package) fun take_liquid(self: &mut Custody, amount: u64): Balance<SUI> {
    assert!(
        self.liquid_sui.value() >= amount,
        blast_sui::errors::insufficient_native_redemption!(),
    );

    self.liquid_sui.split(amount)
}

/// Moves exact liquid SUI between two internal ledgers.
public(package) fun transfer_liquid(self: &mut Custody, to: &mut Custody, amount: u64) {
    to.liquid_sui.join(self.liquid_sui.split(amount));
}

/// Moves `pool_tokens` active tokens of one pool into `to` and revalues both positions.
public(package) fun transfer_active_tokens(
    self: &mut Custody,
    to: &mut Custody,
    pool_id: &ID,
    pool_tokens: u64,
    rate: PoolRate,
    ctx: &mut TxContext,
) {
    let position = &mut self.positions[pool_id];
    let moved = if (pool_tokens >= position.active_tokens()) {
        position.active_stake.extract()
    } else {
        position.active_stake.borrow_mut().split(pool_tokens, ctx)
    };
    position.revalue_active(rate);

    let destination = &mut to.positions[pool_id];
    destination.join_active(moved);
    destination.revalue_active(rate);
}

// === Private Functions ===

/// Delegates exactly `amount` of liquid SUI to a pool that can take it.
fun stake_position(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    amount: u64,
    ctx: &mut TxContext,
) {
    let validator = system_state.validator_address_by_pool_id(pool_id);
    let staked = system_state.request_add_stake_non_entry(
        self.liquid_sui.split(amount).into_coin(ctx),
        validator,
        ctx,
    );
    assert!(staked.pool_id() == *pool_id, blast_sui::errors::wrong_delegation_pool!());

    let position = &mut self.positions[pool_id];
    if (position.joins_newest(ctx)) {
        let newest = position.pending_stakes.length() - 1;
        position.pending_stakes[newest].join(staked);
    } else {
        position.pending_stakes.push_back(staked);
    };
}

/// The pools that can take a request now, in list order.
fun pools_accepting_stake(
    self: &Custody,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &TxContext,
): vector<ID> {
    self.positions.keys().filter!(|pool_id| {
        self.positions[pool_id].accepts_stake(pool_rates[pool_id], ctx)
    })
}

/// The pool in `pools` with the least staked value, the earliest on a tie.
fun smallest_position(self: &Custody, pools: &vector<ID>): ID {
    let mut smallest = pools[0];
    pools.do_ref!(|pool_id| {
        if (self.positions[pool_id].value() < self.positions[&smallest].value()) {
            smallest = *pool_id;
        };
    });

    smallest
}

/// Funds `amount` from the stake of listed pools that have not departed.
fun withdraw_from_listed(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    amount: u64,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &mut TxContext,
) {
    let listed = self.positions.keys().filter!(|id| !pool_rates[id].departed);
    let (current, stale) = listed.partition!(|id| pool_rates[id].epoch == ctx.epoch());

    let keep_sui = constants::min_active_stake_mist!();
    self.withdraw_pending_largest_first(system_state, amount, listed, ctx);
    self.redeem_active_largest_first(system_state, amount, current, keep_sui, pool_rates, ctx);
    self.redeem_active_largest_first(system_state, amount, stale, keep_sui, pool_rates, ctx);
    self.redeem_active_largest_first(system_state, amount, listed, 0, pool_rates, ctx);
}

/// Funds what is still missing of `amount` from departed stake.
fun withdraw_from_departed(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    amount: u64,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &mut TxContext,
) {
    let departed = self.positions.keys().filter!(|id| pool_rates[id].departed);

    let keep_sui = constants::min_active_stake_mist!();
    self.withdraw_pending_largest_first(system_state, amount, departed, ctx);
    self.redeem_active_largest_first(system_state, amount, departed, keep_sui, pool_rates, ctx);
    self.redeem_active_largest_first(system_state, amount, departed, 0, pool_rates, ctx);
}

/// Funds `amount` from pending principal at `pools`, visiting each position once, largest first.
fun withdraw_pending_largest_first(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    amount: u64,
    mut pools: vector<ID>,
    ctx: &mut TxContext,
) {
    while (self.liquid_sui.value() < amount && !pools.is_empty()) {
        let pool_id = take_largest!(&mut pools, |pool_id| self.positions[pool_id].pending_sui());
        let needed = amount - self.liquid_sui.value();
        self.withdraw_pending(system_state, &pool_id, needed, ctx);
    };
}

/// Funds `amount` from active stake at `pools`, visiting each position once, largest first, and
/// leaving stake worth `keep_sui` in it.
fun redeem_active_largest_first(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    amount: u64,
    mut pools: vector<ID>,
    keep_sui: u64,
    pool_rates: &VecMap<ID, PoolRate>,
    ctx: &mut TxContext,
) {
    while (self.liquid_sui.value() < amount && !pools.is_empty()) {
        let pool_id = take_largest!(&mut pools, |pool_id| self.positions[pool_id].active_sui);
        let position = &self.positions[&pool_id];
        let pool_tokens = math::pool_tokens_for_sui_up(
            amount - self.liquid_sui.value() + constants::native_redemption_rounding_margin!(),
            position.active_tokens(),
            position.active_sui,
        );
        self.redeem_keeping(
            system_state,
            &pool_id,
            pool_tokens,
            keep_sui,
            pool_rates[&pool_id],
            ctx,
        );
    };
}

/// Redeems up to `pool_tokens` of a pool's active tokens, leaving tokens worth at most `keep_sui`.
/// A position already worth no more than that stays whole.
fun redeem_keeping(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    pool_tokens: u64,
    keep_sui: u64,
    rate: PoolRate,
    ctx: &mut TxContext,
) {
    let position = &self.positions[pool_id];
    let (held, active_sui) = (position.active_tokens(), position.active_sui);
    if (active_sui <= keep_sui) return;

    let available = held - keep_sui.mul_div(held, active_sui);
    self.redeem_active(system_state, pool_id, pool_tokens.min(available), rate, ctx);
}

/// Redeems up to `pool_tokens` of a pool's active tokens and re-floors any remaining position.
fun redeem_active(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    pool_tokens: u64,
    rate: PoolRate,
    ctx: &mut TxContext,
) {
    let position = &mut self.positions[pool_id];
    if (pool_tokens >= position.active_tokens()) {
        return self.redeem_all_active(system_state, pool_id, ctx)
    };

    let redeemed = position.active_stake.borrow_mut().split(pool_tokens, ctx);
    let sui_out = system_state.redeem_fungible_staked_sui(redeemed, ctx);

    position.revalue_active(rate);
    self.liquid_sui.join(sui_out);
}

/// Redeems up to `pool_tokens` active tokens for a permissionless recovery, at least half of them.
///
/// Every native redemption can lose a few MIST to rounding, and the floor bounds how often a caller
/// can repeat that. It does not apply to stake worth at most `min_active_stake_mist`, which is all
/// that small steps can lose there. The pool may have no rewards left for half of such a remainder.
fun redeem_departed_part(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    pool_tokens: u64,
    rate: PoolRate,
    ctx: &mut TxContext,
) {
    let position = &self.positions[pool_id];
    let held = position.active_tokens();
    assert!(
        pool_tokens >= held - held / 2 || position.active_sui <= constants::min_active_stake_mist!(),
        blast_sui::errors::partial_withdrawal_too_small!(),
    );

    self.redeem_active(system_state, pool_id, pool_tokens, rate, ctx);
}

/// Redeems a pool's whole active position, if it has one, which leaves nothing to revalue.
fun redeem_all_active(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    ctx: &TxContext,
) {
    let position = &mut self.positions[pool_id];
    if (position.active_stake.is_none()) return;

    let sui_out = system_state.redeem_fungible_staked_sui(position.active_stake.extract(), ctx);

    position.active_sui = 0;
    self.liquid_sui.join(sui_out);
}

/// Withdraws enough of a pool's pending principal to fund `needed`, newest receipt first so
/// the oldest, soonest-earning receipts stay delegated, preserving a receipt when both native
/// halves can remain at or above the one-SUI minimum.
fun withdraw_pending(
    self: &mut Custody,
    system_state: &mut SuiSystemState,
    pool_id: &ID,
    needed: u64,
    ctx: &mut TxContext,
) {
    let minimum = constants::native_min_stake_mist!();
    let position = &mut self.positions[pool_id];
    let mut remaining = needed;

    while (remaining > 0 && !position.pending_stakes.is_empty()) {
        let newest = position.pending_stakes.length() - 1;
        let receipt_sui = position.pending_stakes[newest].amount();
        let split_amount = remaining.max(minimum);
        let withdrawn = if (split_amount <= receipt_sui.saturating_sub(minimum)) {
            position.pending_stakes[newest].split(split_amount, ctx)
        } else {
            position.pending_stakes.pop_back()
        };
        let sui_out = system_state.request_withdraw_stake_non_entry(withdrawn, ctx);
        remaining = remaining.saturating_sub(sui_out.value());
        self.liquid_sui.join(sui_out);
    }
}

/// Removes and returns the pool with the largest `$value`, the earliest on a tie.
macro fun take_largest($pools: &mut vector<ID>, $value: |&ID| -> u64): ID {
    let pools = $pools;
    let mut largest_index = 0;
    let mut largest_value = 0;
    pools.length().do!(|index| {
        let value = $value(&pools[index]);
        if (value > largest_value) {
            largest_index = index;
            largest_value = value;
        };
    });

    pools.remove(largest_index)
}

/// The summed principal of a position's pending receipts.
fun pending_sui(self: &Position): u64 {
    let mut total = 0;
    self.pending_stakes.do_ref!(|stake| total = total + stake.amount());

    total
}

/// A position's conservative staked value: pending principal plus the active valuation.
fun value(self: &Position): u64 {
    self.pending_sui() + self.active_sui
}

fun active_tokens(self: &Position): u64 {
    if (self.active_stake.is_some()) self.active_stake.borrow().value() else 0
}

/// Whether a request made now joins the newest receipt, which activates next epoch.
fun joins_newest(self: &Position, ctx: &TxContext): bool {
    let count = self.pending_stakes.length();

    count > 0 && self.pending_stakes[count - 1].activation_epoch() == ctx.epoch() + 1
}

/// Whether the pool's current rate can later convert a request made now, and the request joins the
/// newest receipt or fits in a free slot.
fun accepts_stake(self: &Position, rate: PoolRate, ctx: &TxContext): bool {
    rate.is_live_at(ctx.epoch())
        && rate.limits_conversion_loss()
        && (self.joins_newest(ctx) || self.pending_stakes.length() < constants::max_pending_stakes!())
}

fun join_active(self: &mut Position, converted: FungibleStakedSui) {
    if (self.active_stake.is_some()) {
        self.active_stake.borrow_mut().join(converted);
    } else {
        self.active_stake.fill(converted);
    };
}

fun revalue_active(self: &mut Position, rate: PoolRate) {
    self.active_sui = math::sui_at_rate_down(self.active_tokens(), rate.sui, rate.pool_tokens);
}

// === Imports ===

use blast_sui::{constants, events, math};

use sui::{balance::{Self, Balance}, sui::SUI, vec_map::{Self, VecMap}};

use sui_system::{staking_pool::{FungibleStakedSui, StakedSui}, sui_system::SuiSystemState};
