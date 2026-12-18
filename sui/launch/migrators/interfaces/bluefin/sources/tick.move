/// Bluefin Spot v17 link interface. Never execute these stubs.
module bluefin_spot::tick;

public struct TickInfo has copy, drop, store { dummy: bool }

public struct TickManager has store { dummy: bool }

public fun get_tick_from_manager(
    _arg0: &bluefin_spot::tick::TickManager,
    _arg1: integer_mate::i32::I32,
): &bluefin_spot::tick::TickInfo { abort 0 }

public fun sqrt_price(
    _arg0: &bluefin_spot::tick::TickInfo,
): u128 { abort 0 }
