/// Bluefin Spot v17 link interface. Never execute these stubs.
module bluefin_spot::pool;

public struct Pool<phantom A, phantom B> has store, key { id: UID }

public fun get_fee_rate<A, B>(_arg0: &Pool<A, B>): u64 { abort 0 }

public fun add_liquidity<A, B>(
    _arg0: &sui::clock::Clock,
    _arg1: &bluefin_spot::config::GlobalConfig,
    _arg2: &mut Pool<A, B>,
    _arg3: &mut bluefin_spot::position::Position,
    _arg4: sui::balance::Balance<A>,
    _arg5: sui::balance::Balance<B>,
    _arg6: u128,
): (u64, u64, sui::balance::Balance<A>, sui::balance::Balance<B>) { abort 0 }

public fun add_liquidity_with_fixed_amount<A, B>(
    _arg0: &sui::clock::Clock,
    _arg1: &bluefin_spot::config::GlobalConfig,
    _arg2: &mut bluefin_spot::pool::Pool<A, B>,
    _arg3: &mut bluefin_spot::position::Position,
    _arg4: sui::balance::Balance<A>,
    _arg5: sui::balance::Balance<B>,
    _arg6: u64,
    _arg7: bool,
): (u64, u64, sui::balance::Balance<A>, sui::balance::Balance<B>) { abort 0 }

public fun collect_fee<A, B>(
    _arg0: &sui::clock::Clock,
    _arg1: &bluefin_spot::config::GlobalConfig,
    _arg2: &mut bluefin_spot::pool::Pool<A, B>,
    _arg3: &mut bluefin_spot::position::Position,
): (u64, u64, sui::balance::Balance<A>, sui::balance::Balance<B>) { abort 0 }

public fun collect_reward<A, B, R>(
    _arg0: &sui::clock::Clock,
    _arg1: &bluefin_spot::config::GlobalConfig,
    _arg2: &mut bluefin_spot::pool::Pool<A, B>,
    _arg3: &mut bluefin_spot::position::Position,
): sui::balance::Balance<R> { abort 0 }

public fun create_pool_and_get_object<A, B, F>(
    _arg0: &sui::clock::Clock,
    _arg1: &mut bluefin_spot::config::GlobalConfig,
    _arg2: vector<u8>,
    _arg3: vector<u8>,
    _arg4: vector<u8>,
    _arg5: u8,
    _arg6: vector<u8>,
    _arg7: vector<u8>,
    _arg8: u8,
    _arg9: vector<u8>,
    _arg10: u32,
    _arg11: u64,
    _arg12: u128,
    _arg13: sui::balance::Balance<F>,
    _arg14: &mut sui::tx_context::TxContext,
): bluefin_spot::pool::Pool<A, B> { abort 0 }

public fun current_sqrt_price<A, B>(
    _arg0: &bluefin_spot::pool::Pool<A, B>,
): u128 { abort 0 }

public fun get_tick_manager<A, B>(
    _arg0: &bluefin_spot::pool::Pool<A, B>,
): &bluefin_spot::tick::TickManager { abort 0 }

public fun set_manager<A, B>(
    _arg0: &bluefin_spot::config::GlobalConfig,
    _arg1: &mut bluefin_spot::pool::Pool<A, B>,
    _arg2: address,
    _arg3: &sui::tx_context::TxContext,
) { abort 0 }

public fun current_tick_index<A, B>(
    _arg0: &bluefin_spot::pool::Pool<A, B>,
): integer_mate::i32::I32 { abort 0 }

public fun get_liquidity_by_amount(
    _arg0: integer_mate::i32::I32,
    _arg1: integer_mate::i32::I32,
    _arg2: integer_mate::i32::I32,
    _arg3: u128,
    _arg4: u64,
    _arg5: bool,
): (u128, u64, u64) { abort 0 }

public fun open_position<A, B>(
    _arg0: &bluefin_spot::config::GlobalConfig,
    _arg1: &mut bluefin_spot::pool::Pool<A, B>,
    _arg2: u32,
    _arg3: u32,
    _arg4: &mut sui::tx_context::TxContext,
): bluefin_spot::position::Position { abort 0 }

public fun share_pool_object<A, B>(
    _arg0: bluefin_spot::pool::Pool<A, B>,
) { abort 0 }

public fun swap<A, B>(
    _arg0: &sui::clock::Clock,
    _arg1: &bluefin_spot::config::GlobalConfig,
    _arg2: &mut bluefin_spot::pool::Pool<A, B>,
    _arg3: sui::balance::Balance<A>,
    _arg4: sui::balance::Balance<B>,
    _arg5: bool,
    _arg6: bool,
    _arg7: u64,
    _arg8: u64,
    _arg9: u128,
): (sui::balance::Balance<A>, sui::balance::Balance<B>) { abort 0 }
