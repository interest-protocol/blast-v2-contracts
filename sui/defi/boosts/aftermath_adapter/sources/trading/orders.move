// SPDX-License-Identifier: BUSL-1.1
// Copyright (c) 2026 Jose Manuel Vasconcelos Cerqueira

// `errors` intentionally centralizes package-wide abort codes through zero-cost macros.
// W04005 sees the expanded literal; this suppression preserves stable codes and local checks.
#[allow(lint(abort_without_constant))]
/// Order placement for one operation: the sealed terms, the whole-lot sizing,
/// the price limit of each order, each venue session, and the proof of every
/// fill against the checkpoint.
module blast_boosts_aftermath::orders;

// === Public Types ===

// `unwind_base_decoded` takes the position already decoded from IFixed; the
// pinned `ifixed` port aborts under test, so the pure check is exercised
// from fixtures through it.

/// The sealed terms every order of one operation is placed and proved under.
/// Package-internal; Move has no private structs.
public struct OrderTerms has copy, drop {
    is_ask: bool,
    reduce_only: bool,
    /// A mint or redemption, whose minimum size the core keeps servable at any live cap.
    serves_holder: bool,
    /// The whole-lot base one order may carry, sized by the core at the sealed pair.
    max_order_base: u64,
    lot_size: u64,
    base_price: u64,
    collateral_price: u64,
    /// The execution bound the core fixed for the operation's orders; a
    /// rebalance order carries its own instead.
    bound: ExecutionBound,
}

/// A whole-lot fill checked against the cap and execution bound, still awaiting
/// its checkpoint proof. No abilities: every receipt must be consumed by
/// `proven_fill` before the operation can finish.
public struct FillReceipt {
    filled: u64,
    filled_quote: u256,
}

// === Package Functions ===

// --- Seed ---

/// Sizes the seed from a fresh flat observation and opens it in capped orders.
public(package) fun seed_position<Product, Collateral>(
    issuance: &Issuance<Product>,
    account: &mut Account<Collateral>,
    admin_cap: &AuthorityCap<ACCOUNT, ADMIN>,
    binding: &Binding,
    registry: &Registry,
    mut clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    seed_reserve: u64,
    clock: &Clock,
    ctx: &TxContext,
): ClearingHouse<Collateral> {
    binding.update_funding_when_due(&mut clearing_house, base_oracle, clock);

    let (flat_observation, _) = binding
        .capture(
            account,
            registry,
            &clearing_house,
            base_oracle,
            collateral_oracle,
            clock,
        )
        .into_observation();
    let (target_base, max_order_base, seed) = issuance.seed_terms(flat_observation, seed_reserve);

    issuance.open_seed_position(
        account,
        admin_cap,
        clearing_house,
        base_oracle,
        collateral_oracle,
        order_sizes(target_base, max_order_base),
        seed.lot_size(),
        seed.base_price(),
        seed.collateral_price(),
        clock,
        ctx,
    )
}

// --- Active ---

/// The terms a mint opens under: direction from policy, the plan's sealed
/// prices, and the live cap with the holder minimum as its floor.
public(package) fun mint_terms<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    position: ActivePosition
): OrderTerms {
    vault.active_terms(false, true, position)
}

/// The reduce-only terms a redemption closes under, otherwise as `mint_terms`.
public(package) fun redemption_terms<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    position: ActivePosition
): OrderTerms {
    vault.active_terms(true, true, position)
}

/// The terms of maintenance that increases the vault's side, under the live cap alone.
public(package) fun increasing_terms<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    position: ActivePosition
): OrderTerms {
    vault.active_terms(false, false, position)
}

/// The terms of reduce-only maintenance against the vault's side, otherwise as `increasing_terms`.
public(package) fun reducing_terms<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    position: ActivePosition
): OrderTerms {
    vault.active_terms(true, false, position)
}

/// Prices the step at fresh oracles: the close-only order terms under the
/// bound the time since shutdown began admits, the whole-lot base still open,
/// and the checkpoint the step starts from, which must carry no resting orders.
public(package) fun unwind_terms<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    capture: &CapturedSnapshot,
    now_at_ms: u64,
): (OrderTerms, u64, Checkpoint) {
    let before = capture.checkpoint();
    let (side, max_order_base, base_price, collateral_price, bound) = vault
        .state()
        .unwind_constraints(
            capture.base_price_observation(),
            capture.collateral_price_observation(),
            before.lot_size(),
            now_at_ms,
        );

    let terms = OrderTerms {
        is_ask: !opens_with_ask(side),
        reduce_only: true,
        serves_holder: false,
        max_order_base,
        lot_size: before.lot_size(),
        base_price,
        collateral_price,
        bound,
    };

    before.assert_no_orders();
    let base = before.signed_base();
    let closable = unwind_base_decoded(base.abs(), !base.is_neg(), before.lot_size(), side);

    (terms, closable, before)
}

/// Exact, nonzero whole-lot exposure on the product side, with no resting orders.
/// Raw checkpoint validation needs no oracle price or opening margin.
public(package) fun base_to_close(self: &Checkpoint, side: PositionSide): u64 {
    self.assert_no_orders();
    let base = self.signed_base();

    let whole = unwind_base_decoded(base.abs(), !base.is_neg(), self.lot_size(), side);
    // Protected entry must prove the size lock against the entire position.
    assert!(
        (whole as u256) * constants::base_atom_to_ifixed_scale!() == base.abs(),
        blast_boosts_aftermath::errors::invalid_unwind_exposure!(),
    );

    whole
}

/// Refuses the two account states no close can finish from: an order on the book
/// and exposure on the other side. A flat or off-grid position passes; what is
/// left below one lot needs a compatible grid or venue settlement.
public(package) fun assert_closable(self: &Checkpoint, side: PositionSide) {
    self.assert_no_orders();

    let base = self.signed_base();
    assert!(
        base == 0 || base.is_neg() != (side == policy::long()),
        blast_boosts_aftermath::errors::invalid_unwind_exposure!(),
    );
}

/// Reads the ordinary taker fee for increase sizing. Only emergency reductions
/// can use priority gas; those size and prove progress from actual post-fill equity.
public(package) fun live_venue_fee_bps<Collateral>(
    clearing_house: &ClearingHouse<Collateral>
): u64 {
    venue_fee_bound(ifixed_math::nonnegative_rate(clearing_house.market_params().taker_fee()))
}

/// Places every order of one active mint or redemption, proving each fill
/// against the sealed oracle and the checkpoint before the next.
///
/// Returns the market once every fill is proven.
public(package) fun fill_orders<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    registry: &Registry,
    mut clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    binding: &Binding,
    mut checkpoint: Checkpoint,
    terms: OrderTerms,
    mut remaining: u64,
    clock: &Clock,
    ctx: &TxContext,
): ClearingHouse<Collateral> {
    let mut index = 0;
    while (remaining > 0) {
        let requested = terms.next_order_size(remaining, index);
        let (next_market, receipt) = vault.place_order(
            account,
            clearing_house,
            base_oracle,
            collateral_oracle,
            &terms,
            requested,
            terms.bound,
            clock,
            ctx,
        );
        clearing_house = next_market;

        let after_checkpoint = binding.capture_checkpoint(
            account,
            registry,
            &clearing_house,
            base_oracle,
            collateral_oracle,
        );
        let (filled, _) = receipt.proven_fill(&terms, &checkpoint, &after_checkpoint);

        checkpoint = after_checkpoint;
        remaining = remaining - filled;
        index = index + 1;
    };

    clearing_house
}

/// Stops as soon as the proven fills qualify for completion so a later
/// empty order cannot undo progress. The core also bounds the order count.
///
/// Returns the market and the checkpoint the last fill left.
public(package) fun rebalance_orders<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    registry: &Registry,
    mut clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    binding: &Binding,
    terms: &OrderTerms,
    plan: &mut RebalancePlan<Product>,
    mut checkpoint: Checkpoint,
    clock: &Clock,
    ctx: &TxContext,
): (ClearingHouse<Collateral>, Checkpoint) {
    let mut index = 0;
    while (index < state::max_rebalance_orders()) {
        let order = vault.state().next_rebalance_order(plan);
        if (order.order_base() == 0) break;

        let (next_market, receipt) = vault.place_order(
            account,
            clearing_house,
            base_oracle,
            collateral_oracle,
            terms,
            order.order_base(),
            order.bound(),
            clock,
            ctx,
        );
        clearing_house = next_market;

        let (after, after_checkpoint) = binding
            .capture(
                account,
                registry,
                &clearing_house,
                base_oracle,
                collateral_oracle,
                clock,
            )
            .into_rebalance_observation(plan);
        let (filled, _) = receipt.proven_fill(terms, &checkpoint, &after_checkpoint);
        vault.state().accept_rebalance_fill(plan, order, after, filled, clock.timestamp_ms());

        checkpoint = after_checkpoint;
        if (vault.state().can_complete_rebalance(plan)) break;
        index = index + 1;
    };

    (clearing_house, checkpoint)
}

/// Turns unrealized profit into releasable cash until the venue can pay this
/// redemption, or its round budget ends. Each round closes and reopens the same
/// base, so the kept exposure is unchanged; the core sizes it from the live
/// claim and charges its cost to this payout alone. A redemption the venue can
/// already pay places no order here.
///
/// Returns the market and the base closed and reopened in total.
public(package) fun realize_for_redemption<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    registry: &Registry,
    mut clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    binding: &Binding,
    plan: &RedemptionPlan<Product>,
    clock: &Clock,
    ctx: &TxContext,
): (ClearingHouse<Collateral>, u64) {
    let position = plan.redemption_position();
    let mut realized = 0;
    let mut rounds = 0;
    while (rounds < state::max_redemption_realizations()) {
        let (observation, checkpoint) = binding
            .capture(
                account,
                registry,
                &clearing_house,
                base_oracle,
                collateral_oracle,
                clock,
            )
            .into_observation();
        let cash = binding.capture_cash_liquidity(
            account,
            registry,
            &clearing_house,
            base_oracle,
            collateral_oracle,
            clock,
        );
        let base = vault
            .state()
            .redemption_realization_base(
                plan,
                observation,
                cash.releasable(),
                cash.shortfall(),
                cash.unrealized_profit(),
                clock.timestamp_ms(),
            );
        if (base == 0) break;

        clearing_house = vault.realize_profit_orders(
            account,
            registry,
            clearing_house,
            base_oracle,
            collateral_oracle,
            checkpoint,
            vault.redemption_terms(position),
            vault.mint_terms(position),
            base,
            clock,
            ctx,
        );
        realized = realized + base;
        rounds = rounds + 1;
    };

    (clearing_house, realized)
}

/// Exactly two capped orders: close the sealed amount, then reopen that same
/// amount. Either incomplete fill aborts the entire transaction. Each boundary
/// retains the ordinary fill, checkpoint, price and actual-notional proofs.
public(package) fun realize_profit_orders<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    registry: &Registry,
    clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    before: Checkpoint,
    closing: OrderTerms,
    reopening: OrderTerms,
    base: u64,
    clock: &Clock,
    ctx: &TxContext,
): ClearingHouse<Collateral> {
    let (clearing_house, reduced) = vault.fill_exact_order(
        account,
        registry,
        clearing_house,
        base_oracle,
        collateral_oracle,
        &before,
        closing,
        base,
        clock,
        ctx,
    );
    let (clearing_house, _) = vault.fill_exact_order(
        account,
        registry,
        clearing_house,
        base_oracle,
        collateral_oracle,
        &reduced,
        reopening,
        base,
        clock,
        ctx,
    );

    clearing_house
}

/// Places one bounded close-only IOC and proves its fill and order-free checkpoint.
///
/// Returns the market, the checkpoint the last fill left, the orders placed,
/// and the quote they filled in total.
public(package) fun close_orders<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    registry: &Registry,
    clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    binding: &Binding,
    terms: &OrderTerms,
    checkpoint: Checkpoint,
    remaining: u64,
    clock: &Clock,
    ctx: &TxContext,
): (ClearingHouse<Collateral>, Checkpoint, u64, u256) {
    // One IOC per transaction. An empty next book cannot unwind a proven fill.
    let requested = terms.next_order_size(remaining.min(terms.max_order_base), 0);
    let (market, receipt) = vault.place_order(
        account, clearing_house, base_oracle, collateral_oracle, terms, requested,
        terms.bound, clock, ctx,
    );
    let after = binding.capture_checkpoint(
        account, registry, &market, base_oracle, collateral_oracle,
    );
    let (_, quote) = receipt.proven_fill(terms, &checkpoint, &after);

    (market, after, 1, quote)
}

// === Private Functions ===

// --- Seed ---

/// Opens the seed position one policy-sized, price-limited order at a time.
///
/// Every session must fill its whole order within the ordinary execution bound
/// of the sealed oracle price, post nothing, and touch no liquidation; each
/// actual fill is capped separately so admitted slippage cannot carry one
/// order past the live cap.
fun open_seed_position<Product, Collateral>(
    issuance: &Issuance<Product>,
    account: &mut Account<Collateral>,
    admin_cap: &AuthorityCap<ACCOUNT, ADMIN>,
    mut clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    mut orders: vector<u64>,
    lot_size: u64,
    reference_base_price: u64,
    collateral_price: u64,
    clock: &Clock,
    ctx: &TxContext,
): ClearingHouse<Collateral> {
    let is_long = issuance.seed_side() == policy::long();
    let aftermath_order_side = opens_with_ask(issuance.seed_side());
    let bound = issuance.seed_execution_bound();
    // A valid opening tick alone does not guarantee a representable exit.
    // Check the opposite direction against the same live market before trading.
    let _ = bound.limit_price(
        reference_base_price,
        !aftermath_order_side,
        clearing_house.market_params().tick_size(),
    );

    while (!orders.is_empty()) {
        let order_base = orders.pop_back();
        let limit_price = bound.limit_price(
            reference_base_price,
            aftermath_order_side,
            clearing_house.market_params().tick_size(),
        );
        let (next_clearing_house, summary) = admin_cap.execute_order_with_cap(
            account,
            clearing_house,
            base_oracle,
            collateral_oracle,
            aftermath_order_side,
            order_base,
            limit_price,
            false,
            clock,
            ctx,
        );
        clearing_house = next_clearing_house;

        assert_seed_fill(
            is_long,
            order_base,
            lot_size,
            summary.base_filled_bid(),
            summary.base_filled_ask(),
            summary.posted_orders(),
            summary.liquidated_size(),
            summary.liquidation_bad_debt(),
        );
        let executed = execution_price(summary.execution_price(aftermath_order_side), is_long);
        bound.assert_order_execution(reference_base_price, executed, aftermath_order_side);
        let (_, filled_quote) = summary.filled_base_and_quote(aftermath_order_side);
        issuance.assert_seed_order_notional_allowed(
            observation::new_order_fill(
                actual_fill_notional(filled_quote, collateral_price),
                order_base,
                aftermath_order_side,
                lot_size,
                reference_base_price,
                collateral_price,
                bound,
            )
        );

        events::order_filled<Product>(
            object::id(account),
            aftermath_order_side,
            false,
            order_base,
            order_base,
            filled_quote,
            reference_base_price,
            limit_price,
            executed,
        );
    };

    clearing_house
}

/// A seed session must fill its whole order: the shared fill checks, then exactness.
fun assert_seed_fill(
    is_bid: bool,
    order_base: u64,
    lot_size: u64,
    filled_bid: u256,
    filled_ask: u256,
    posted_orders: u64,
    liquidated_size: u64,
    bad_debt: u256,
) {
    let filled = active_fill(
        is_bid,
        order_base,
        lot_size,
        filled_bid,
        filled_ask,
        posted_orders,
        liquidated_size,
        bad_debt
    );
    assert!(filled == order_base, blast_boosts_aftermath::errors::initialization_fill_mismatch!());
}

fun initialization_order_count(target_base: u64, max_order_base: u64): u64 {
    assert!(
        max_order_base > 0,
        blast_boosts_aftermath::errors::invalid_initialization_order_size!()
    );

    let count = target_base.div_ceil(max_order_base);
    assert!(
        count <= constants::max_initialization_orders!(),
        blast_boosts_aftermath::errors::initialization_order_count_exceeded!(),
    );

    count
}

/// Splits the seed target into whole-lot orders, each at most the per-order cap.
fun order_sizes(target_base: u64, max_order_base: u64): vector<u64> {
    assert!(
        target_base > 0 && max_order_base > 0,
        blast_boosts_aftermath::errors::invalid_initialization_order_size!(),
    );

    let order_count = initialization_order_count(target_base, max_order_base);

    let mut remaining = target_base;
    let mut orders = vector[];
    while (orders.length() < order_count) {
        let order_base = remaining.min(max_order_base);
        orders.push_back(order_base);
        remaining = remaining - order_base;
    };

    orders
}

// --- Terms ---

/// Direction from policy, the live cap, and the plan's sealed prices; a
/// reduction faces the side that increases.
fun active_terms<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    reduce_only: bool,
    serves_holder: bool,
    position: ActivePosition
): OrderTerms {
    let side = vault.state().side();
    let is_ask = if (reduce_only) { !opens_with_ask(side) } else { opens_with_ask(side) };

    OrderTerms {
        is_ask,
        reduce_only,
        serves_holder,
        max_order_base: if (serves_holder) { vault.state().max_holder_order_base(&position) } else {
            vault.state().max_order_base(&position, reduce_only)
        },
        lot_size: position.lot_size(),
        base_price: position.base_price(),
        collateral_price: position.collateral_price(),
        bound: vault.state().execution_bound(),
    }
}

/// Rounds the taker fee up to whole basis points. Negative rebates are ignored
/// conservatively; callers provide no fee input.
fun venue_fee_bound(taker_fee: u256): u64 {
    assert!(
        taker_fee <= constants::ifixed_one!(),
        blast_boosts_aftermath::errors::venue_fee_unusable!()
    );

    taker_fee.div_ceil(constants::ifixed_per_basis_point!()) as u64
}

/// Whether opening this side is an ask on the Aftermath port: shorts sell to open, longs buy.
fun opens_with_ask(position_side: PositionSide): bool {
    position_side == policy::short()
}

/// Bounds each next whole-lot request without re-rounding the sealed aggregate.
fun active_order_size(remaining: u64, max_order_base: u64, lot_size: u64, index: u64): u64 {
    assert!(
        index < constants::max_active_orders!(),
        blast_boosts_aftermath::errors::active_order_count_exceeded!()
    );
    assert!(
        max_order_base > 0 && remaining > 0 && lot_size > 0 && remaining % lot_size == 0,
        blast_boosts_aftermath::errors::fill_mismatch!(),
    );

    assert!(
        (remaining as u128) <= (max_order_base as u128)
            * ((constants::max_active_orders!() - index) as u128),
        blast_boosts_aftermath::errors::active_order_count_exceeded!(),
    );

    remaining.min(max_order_base)
}

/// The next whole-lot request: what remains, capped per order.
fun next_order_size(self: &OrderTerms, remaining: u64, index: u64): u64 {
    active_order_size(remaining, self.max_order_base, self.lot_size, index)
}

/// Only place whole lots. The exact raw residual stays in the checkpoint
/// until the grid permits another close or the venue settles it directly.
fun unwind_base_decoded(magnitude: u256, is_long: bool, lot_size: u64, side: PositionSide): u64 {
    assert!(
        lot_size > 0 && magnitude > 0
            && magnitude <= (std::u64::max_value!() as u256) * constants::base_atom_to_ifixed_scale!()
            && magnitude >= (lot_size as u256) * constants::base_atom_to_ifixed_scale!()
            && is_long == (side == policy::long()),
        blast_boosts_aftermath::errors::invalid_unwind_exposure!(),
    );

    ((magnitude / constants::base_atom_to_ifixed_scale!()) as u64) / lot_size * lot_size
}

// --- Fills ---

fun fill_exact_order<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    registry: &Registry,
    clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    before: &Checkpoint,
    terms: OrderTerms,
    base: u64,
    clock: &Clock,
    ctx: &TxContext,
): (ClearingHouse<Collateral>, Checkpoint) {
    assert!(base <= terms.max_order_base, blast_boosts_aftermath::errors::fill_mismatch!());

    let (clearing_house, receipt) = vault.place_order(
        account,
        clearing_house,
        base_oracle,
        collateral_oracle,
        &terms,
        base,
        terms.bound,
        clock,
        ctx,
    );
    assert!(receipt.filled == base, blast_boosts_aftermath::errors::fill_mismatch!());

    let after = vault
        .venue()
        .binding()
        .capture_checkpoint(
            account,
            registry,
            &clearing_house,
            base_oracle,
            collateral_oracle,
        );
    let (_, _) = receipt.proven_fill(&terms, before, &after);

    (clearing_house, after)
}

/// Places one whole-lot immediate-or-cancel limit order and verifies the
/// venue's report of it.
///
/// The price is fixed before the order reaches the book: the core's `bound`
/// prices the limit from the sealed oracle, inside the bound and on the
/// market's tick, so no fill can cross it whatever a composer rests on the
/// book, and a thin book fills less rather than worse. The request is at most
/// the core-sized per-order base; the actual fill is checked against the cap
/// afterwards, so admitted slippage cannot carry one order past it, and its
/// average price is proved against the same bound as the outer guard. Every
/// operation loop places its orders through this step, and every accepted fill
/// leaves one `OrderFilled` event.
fun place_order<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    account: &mut Account<Collateral>,
    clearing_house: ClearingHouse<Collateral>,
    base_oracle: &PriceFeedStorage,
    collateral_oracle: &PriceFeedStorage,
    terms: &OrderTerms,
    requested: u64,
    bound: ExecutionBound,
    clock: &Clock,
    ctx: &TxContext,
): (ClearingHouse<Collateral>, FillReceipt) {
    let OrderTerms { is_ask, reduce_only, lot_size, base_price, .. } = *terms;
    let limit_price = bound.limit_price(
        base_price,
        is_ask,
        clearing_house.market_params().tick_size()
    );

    let (clearing_house, summary) = vault
        .venue()
        .execute_order(
            account,
            clearing_house,
            base_oracle,
            collateral_oracle,
            is_ask,
            requested,
            limit_price,
            reduce_only,
            clock,
            ctx,
        );

    let filled = active_fill(
        !is_ask,
        requested,
        lot_size,
        summary.base_filled_bid(),
        summary.base_filled_ask(),
        summary.posted_orders(),
        summary.liquidated_size(),
        summary.liquidation_bad_debt(),
    );
    let (_, filled_quote) = summary.filled_base_and_quote(is_ask);
    let executed = execution_price(summary.execution_price(is_ask), !is_ask);
    vault.assert_fill_allowed(terms, bound, filled, filled_quote, executed);

    events::order_filled<Product>(
        object::id(account),
        is_ask,
        reduce_only,
        requested,
        filled,
        filled_quote,
        base_price,
        limit_price,
        executed,
    );

    (clearing_house, FillReceipt { filled, filled_quote })
}

/// Checks one reported fill against the live cap and the bound it was priced
/// under. An ask filled above the bound is charged no more than the cap's own
/// sizing reserved, so price improvement cannot revert a cap-sized sell.
fun assert_fill_allowed<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    terms: &OrderTerms,
    bound: ExecutionBound,
    filled: u64,
    filled_quote: u256,
    executed: u64,
) {
    let fill = observation::new_order_fill(
        actual_fill_notional(filled_quote, terms.collateral_price),
        filled,
        terms.is_ask,
        terms.lot_size,
        terms.base_price,
        terms.collateral_price,
        bound,
    );
    if (terms.serves_holder) {
        vault.state().assert_holder_order_notional_allowed(fill);
    } else {
        vault.state().assert_order_notional_allowed(fill, terms.reduce_only);
    };
    bound.assert_order_execution(terms.base_price, executed, terms.is_ask);
}

/// Consumes the receipt and proves the checkpoint moved as this fill
/// did: an opening trade proves base and quote, a reduction proves base.
/// Returns the checked base atoms and raw quote for the caller's accounting.
fun proven_fill(
    self: FillReceipt,
    terms: &OrderTerms,
    before: &Checkpoint,
    after: &Checkpoint
): (u64, u256) {
    let FillReceipt { filled, filled_quote } = self;
    let filled_base = (filled as u256) * constants::base_atom_to_ifixed_scale!();
    let base = filled_after(terms.is_ask, before.signed_base(), filled_base);

    if (terms.reduce_only) {
        before.assert_reduction_checkpoint(after, base)
    } else {
        let quote = filled_after(terms.is_ask, before.signed_quote_notional(), filled_quote);
        before.assert_trade_checkpoint(after, base, quote)
    };

    (filled, filled_quote)
}

/// A signed position value after a fill. The venue keeps base and quote
/// notional under one sign (`position::add_base_to_position`), so a bid adds
/// the fill to both and an ask subtracts it from both.
fun filled_after(is_ask: bool, previous: u256, filled: u256): u256 {
    if (is_ask) { ifixed::sub(previous, filled) } else { ifixed::add(previous, filled) }
}

/// Accepts a positive whole-lot fill toward a bounded atomic aggregate.
fun active_fill(
    is_bid: bool,
    requested_base: u64,
    lot_size: u64,
    filled_bid: u256,
    filled_ask: u256,
    posted_orders: u64,
    liquidated_size: u64,
    bad_debt: u256,
): u64 {
    assert!(posted_orders == 0, blast_boosts_aftermath::errors::orders_posted!());
    assert!(liquidated_size == 0 && bad_debt == 0, blast_boosts_aftermath::errors::liquidation!());

    let (filled, opposite) = if (is_bid) { (filled_bid, filled_ask) } else {
        (filled_ask, filled_bid)
    };
    assert!(
        opposite == 0 && filled > 0 && filled <= (requested_base as u256) * constants::base_atom_to_ifixed_scale!()
            && lot_size > 0 && filled % ((lot_size as u256) * constants::base_atom_to_ifixed_scale!()) == 0,
        blast_boosts_aftermath::errors::fill_mismatch!(),
    );

    (filled / constants::base_atom_to_ifixed_scale!()) as u64
}

/// Converts one session's actual filled quote into atomic collateral notional.
///
/// The fill is checked separately for every order so allowed execution
/// slippage cannot make an individual order exceed the live core cap.
fun actual_fill_notional(filled_quote: u256, collateral_price: u64): u64 {
    assert!(collateral_price > 0, blast_boosts_aftermath::errors::normalization_overflow!());

    let denominator = (collateral_price as u256)
        .checked_mul(constants::collateral_to_base_scale!())
        .destroy_or!(abort blast_boosts_aftermath::errors::normalization_overflow!());
    let notional = filled_quote.div_ceil(denominator);
    assert!(
        notional <= std::u64::max_value!() as u256,
        blast_boosts_aftermath::errors::normalization_overflow!()
    );

    notional as u64
}

fun execution_price(raw_price: u256, round_up: bool): u64 {
    normalize_execution_price(raw_price, round_up, raw_price.is_neg())
}

fun normalize_execution_price(raw_price: u256, round_up: bool, is_negative: bool): u64 {
    assert!(!is_negative, blast_boosts_aftermath::errors::normalization_overflow!());

    let (price, representable) = if (round_up) {
        ifixed_math::fixed_to_u64_up(raw_price, constants::base_decimals!() as u64)
    } else {
        ifixed_math::fixed_to_u64_down(raw_price, constants::base_decimals!() as u64)
    };
    assert!(representable, blast_boosts_aftermath::errors::normalization_overflow!());

    price
}

// === Test-Only Functions ===

#[test_only]
/// Runs the production consuming proof on explicit session facts and checkpoints.
public fun prove_fill_for_testing(
    is_ask: bool,
    reduce_only: bool,
    bound: ExecutionBound,
    filled: u64,
    filled_quote: u256,
    before: &Checkpoint,
    after: &Checkpoint,
): (u64, u256) {
    let terms = OrderTerms {
        is_ask,
        reduce_only,
        serves_holder: false,
        max_order_base: filled,
        lot_size: 1,
        base_price: 1,
        collateral_price: 1,
        bound,
    };
    let receipt = FillReceipt { filled, filled_quote };
    receipt.proven_fill(&terms, before, after)
}

#[test_only]
/// Runs the production cap and price gates on one explicit session report.
public fun assert_fill_allowed_for_testing<Product, Collateral>(
    vault: &Vault<Product, Collateral>,
    terms: OrderTerms,
    filled: u64,
    filled_quote: u256,
    executed: u64,
) {
    vault.assert_fill_allowed(&terms, terms.bound, filled, filled_quote, executed);
}

#[test_only]
public fun assert_seed_fill_for_testing(
    is_bid: bool,
    order_base: u64,
    lot_size: u64,
    filled_bid: u256,
    filled_ask: u256,
    posted_orders: u64,
    liquidated_size: u64,
    bad_debt: u256,
) {
    assert_seed_fill(
        is_bid,
        order_base,
        lot_size,
        filled_bid,
        filled_ask,
        posted_orders,
        liquidated_size,
        bad_debt
    );
}

#[test_only]
public fun max_initialization_orders_for_testing(): u64 {
    constants::max_initialization_orders!()
}

#[test_only]
public fun order_count_for_testing(
    target_base: u64,
    max_order_base: u64,
): u64 {
    initialization_order_count(target_base, max_order_base)
}

#[test_only]
public fun venue_fee_bound_for_testing(taker_fee: u256): u64 {
    venue_fee_bound(taker_fee)
}

#[test_only]
public fun opens_with_ask_for_testing(position_side: PositionSide): bool {
    opens_with_ask(position_side)
}

#[test_only]
public fun order_sizes_for_testing(target_base: u64, max_order_base: u64): vector<u64> {
    order_sizes(target_base, max_order_base)
}

#[test_only]
public fun active_order_size_for_testing(
    remaining: u64,
    max_order_base: u64,
    lot_size: u64,
    index: u64
): u64 {
    active_order_size(remaining, max_order_base, lot_size, index)
}

#[test_only]
public fun active_fill_for_testing(
    is_bid: bool,
    requested_base: u64,
    lot_size: u64,
    filled_bid: u256,
    filled_ask: u256,
    posted_orders: u64,
    liquidated_size: u64,
    bad_debt: u256,
): u64 {
    active_fill(
        is_bid,
        requested_base,
        lot_size,
        filled_bid,
        filled_ask,
        posted_orders,
        liquidated_size,
        bad_debt
    )
}

#[test_only]
public fun actual_fill_notional_for_testing(
    filled_quote: u256,
    collateral_price: u64,
): u64 {
    actual_fill_notional(filled_quote, collateral_price)
}

#[test_only]
public fun execution_price_for_testing(
    raw_price: u256,
    round_up: bool,
    is_negative: bool,
): u64 {
    normalize_execution_price(raw_price, round_up, is_negative)
}

#[test_only]
public fun unwind_base_for_testing(
    magnitude: u256,
    is_long: bool,
    lot_size: u64,
    side: PositionSide
): u64 {
    unwind_base_decoded(magnitude, is_long, lot_size, side)
}

#[test_only]
/// `(is_ask, reduce_only, max_order_base, lot_size, base_price, collateral_price, slippage_bps)`.
public fun order_terms_fields(self: &OrderTerms): (bool, bool, u64, u64, u64, u64, u64) {
    (
        self.is_ask,
        self.reduce_only,
        self.max_order_base,
        self.lot_size,
        self.base_price,
        self.collateral_price,
        self.bound.slippage_bps(),
    )
}

// === Imports ===

use fun fill_exact_order as Vault.fill_exact_order;


use fun redemption_terms as Vault.redemption_terms;

use fun mint_terms as Vault.mint_terms;

use fun realize_profit_orders as Vault.realize_profit_orders;

use authority_cap::authority::{ADMIN, AuthorityCap};

use blast_boosts_aftermath::{
    checkpoint::Checkpoint,
    constants,
    events,
    ifixed_math,
    snapshot::{Self, CapturedSnapshot},
    vault::Vault,
    venue_account::{Self, Binding},
};

// A capture starts from the binding it authenticates; `snapshot` sits above
// `venue_account`, so the aliases stay local.
use fun snapshot::capture as Binding.capture;

use fun snapshot::capture_cash_liquidity as Binding.capture_cash_liquidity;

use fun snapshot::capture_checkpoint as Binding.capture_checkpoint;

use blast_boosts_core::{
    observation,
    policy::{Self, ExecutionBound, PositionSide},
    state::{Self, ActivePosition, Issuance, RebalancePlan, RedemptionPlan},
};

use ifixed::ifixed;

// An IFixed value is a u256 carrier; only its sign and magnitude read as methods.
use fun ifixed::abs as u256.abs;

use fun ifixed::is_neg as u256.is_neg;

use oracle_aggregator::price_feed_storage::PriceFeedStorage;

use perpetuals::{account::Account, authority::ACCOUNT, clearing_house::ClearingHouse, registry::Registry};

use sui::clock::Clock;

use fun active_terms as Vault.active_terms;

use fun assert_fill_allowed as Vault.assert_fill_allowed;

use fun open_seed_position as Issuance.open_seed_position;

use fun place_order as Vault.place_order;

use fun venue_account::execute_order_with_cap as AuthorityCap.execute_order_with_cap;
