/// Bluefin Spot v17 link interface. Never execute these stubs.
module bluefin_spot::position;

public struct Position has store, key { id: UID }

public fun liquidity(
    _arg0: &bluefin_spot::position::Position,
): u128 { abort 0 }

public fun lower_tick(
    _arg0: &bluefin_spot::position::Position,
): integer_mate::i32::I32 { abort 0 }

public fun pool_id(
    _arg0: &bluefin_spot::position::Position,
): sui::object::ID { abort 0 }

public fun upper_tick(
    _arg0: &bluefin_spot::position::Position,
): integer_mate::i32::I32 { abort 0 }
